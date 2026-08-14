// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pins the safety-critical, model-agnostic logic of the on-device AI second opinion
 * (SPEC §2.13). These are the invariants that MUST NEVER regress: the AI may only
 * RAISE a finding's band (never lower/hide), an incoherent judgment is neutralized,
 * untrusted values are sanitized before prompting, and identical content yields an
 * identical (cacheable) verdict.
 */
class AIVerifierTest {

    // MARK: - Raise-only (the load-bearing fail-safe asymmetry)

    @Test
    fun highRiskUpRanksToHigh() {
        assertEquals(Confidence.HIGH, AIVerdict.adjusted(Confidence.LOW, AIAssessment.HIGH_RISK))
        assertEquals(Confidence.HIGH, AIVerdict.adjusted(Confidence.MEDIUM, AIAssessment.HIGH_RISK))
        assertEquals(Confidence.HIGH, AIVerdict.adjusted(Confidence.HIGH, AIAssessment.HIGH_RISK))
    }

    @Test
    fun likelyTestNeverLowersTheBand() {
        // The whole point: a "looks like test data" opinion is advisory only — it must
        // NOT demote a real, engine-validated finding (that would HIDE risk).
        for (engine in Confidence.entries) {
            assertEquals("likelyTest must keep the engine band ($engine)",
                engine, AIVerdict.adjusted(engine, AIAssessment.LIKELY_TEST))
        }
    }

    @Test
    fun realAndUnsureKeepTheEngineBand() {
        for (engine in Confidence.entries) {
            assertEquals(engine, AIVerdict.adjusted(engine, AIAssessment.REAL))
            assertEquals(engine, AIVerdict.adjusted(engine, AIAssessment.UNSURE))
        }
    }

    @Test
    fun noAssessmentEverProducesADownRank() {
        // Exhaustive: for every (engine band, assessment), the suggested band is never
        // LOWER severity (higher sortRank) than the engine's.
        for (engine in Confidence.entries) {
            for (a in AIAssessment.entries) {
                val suggested = AIVerdict.adjusted(engine, a)
                assertTrue("$a on $engine must not lower the band (raise-only)",
                    suggested.sortRank <= engine.sortRank)
            }
        }
    }

    @Test
    fun verdictUpRankFlagIsCorrect() {
        val up = AIVerdict(AIAssessment.HIGH_RISK, "r", Confidence.LOW,
            AIVerdict.adjusted(Confidence.LOW, AIAssessment.HIGH_RISK))
        assertTrue(up.didUpRank)
        assertTrue(up.didAdjust)
        val keep = AIVerdict(AIAssessment.LIKELY_TEST, "r", Confidence.HIGH,
            AIVerdict.adjusted(Confidence.HIGH, AIAssessment.LIKELY_TEST))
        assertFalse(keep.didUpRank)
        assertFalse(keep.didAdjust)
    }

    // MARK: - Coherence guard (a confused model can't move the band)

    @Test
    fun incoherentUpRankIsNeutralizedToUnsure() {
        // "highRisk" judgment but a reason calling it test data → drop to unsure.
        assertEquals(AIAssessment.UNSURE,
            VerifierSafety.coherentAssessment(AIAssessment.HIGH_RISK,
                "this is an example placeholder value from the docs"))
    }

    @Test
    fun incoherentLikelyTestIsNeutralized() {
        // "likelyTest" but a reason calling it genuine → unsure (defensive: were
        // down-ranking ever re-enabled, this stops a confused hide).
        assertEquals(AIAssessment.UNSURE,
            VerifierSafety.coherentAssessment(AIAssessment.LIKELY_TEST,
                "this is a genuine, authentic live credential"))
    }

    @Test
    fun coherentJudgmentsAreLeftAlone() {
        assertEquals(AIAssessment.HIGH_RISK,
            VerifierSafety.coherentAssessment(AIAssessment.HIGH_RISK, "appears to be a live production key"))
        assertEquals(AIAssessment.LIKELY_TEST,
            VerifierSafety.coherentAssessment(AIAssessment.LIKELY_TEST, "classic 4111 test card placeholder"))
        // Empty reason → no basis to override.
        assertEquals(AIAssessment.HIGH_RISK,
            VerifierSafety.coherentAssessment(AIAssessment.HIGH_RISK, ""))
    }

    // MARK: - Injection fence (sanitize)

    @Test
    fun sanitizeStripsNewlinesAndControlCharsToSpaces() {
        val dirty = "alpha\nbeta\tgamma\r\ndelta"
        val clean = VerifierSafety.sanitize(dirty)
        assertFalse("no newlines survive", clean.contains('\n'))
        assertFalse("no tabs survive", clean.contains('\t'))
        assertFalse("no CR survives", clean.contains('\r'))
        // Control chars become spaces so adjacent tokens stay separated (not glued
        // into a run-on token), and runs of whitespace collapse to a single space.
        assertEquals("alpha beta gamma delta", clean)
    }

    @Test
    fun sanitizeCapsLength() {
        val long = "a".repeat(500)
        val clean = VerifierSafety.sanitize(long, max = 200)
        assertTrue("capped to max + ellipsis", clean.length <= 201)
        assertTrue(clean.endsWith("…"))
    }

    @Test
    fun cleanReasonDropsEchoedEngineRationale() {
        // The model sometimes echoes the scanner's own rationale — drop it so we never
        // present engine text as the AI's reasoning.
        assertEquals("", VerifierSafety.cleanReason("matches SSN pattern", "matches SSN pattern"))
        assertEquals("a genuinely different reason",
            VerifierSafety.cleanReason("a genuinely different reason", "matches SSN pattern"))
    }

    // MARK: - Content key (cache correctness)

    @Test
    fun contentKeyIgnoresIdButReflectsContent() {
        val a = FindingInput(id = "1", type = "SSN", rawValue = "123-45-6789",
            engineVerdict = "likely_real", engineRationale = "r", engineConfidence = Confidence.HIGH)
        val bSameContent = a.copy(id = "999")   // different id, same content
        val cDiffValue = a.copy(rawValue = "000-00-0000")
        assertEquals("id is a runtime handle — not part of the key", a.contentKey, bSameContent.contentKey)
        assertNotEquals("different value → different key", a.contentKey, cDiffValue.contentKey)
    }

    @Test
    fun contentKeyReflectsEngineConfidence() {
        // A cached verdict carries the band it was minted against, so the key must
        // change if the engine band changes (else a stale band could be reused).
        val hi = FindingInput(id = "1", type = "SSN", rawValue = "123-45-6789",
            engineVerdict = "v", engineRationale = "r", engineConfidence = Confidence.HIGH)
        val lo = hi.copy(engineConfidence = Confidence.LOW)
        assertNotEquals(hi.contentKey, lo.contentKey)
    }

    // MARK: - JSON verdict parsing (the plain-text-JSON path)

    private fun input(conf: Confidence = Confidence.MEDIUM) = FindingInput(
        id = "1", type = "SSN", rawValue = "123-45-6789",
        engineVerdict = "likely_real", engineRationale = "matches SSN pattern",
        engineConfidence = conf)

    @Test
    fun parsesAHighRiskJsonVerdictAndUpRanks() {
        val v = OnDeviceVerifier.parseVerdict(
            """{"judgment":"highRisk","reason":"appears to be a live production value"}""", input(Confidence.LOW))
        assertEquals(AIAssessment.HIGH_RISK, v!!.assessment)
        assertEquals(Confidence.HIGH, v.suggestedConfidence)   // raised
    }

    @Test
    fun parsedLikelyTestKeepsTheEngineBand() {
        val v = OnDeviceVerifier.parseVerdict(
            """{"judgment":"likelyTest","reason":"classic test placeholder"}""", input(Confidence.HIGH))
        assertEquals(AIAssessment.LIKELY_TEST, v!!.assessment)
        assertEquals("advisory only — band unchanged", Confidence.HIGH, v.suggestedConfidence)
    }

    @Test
    fun toleratesJsonWrappedInText() {
        val v = OnDeviceVerifier.parseVerdict(
            "Sure! Here is my answer: {\"judgment\":\"real\",\"reason\":\"looks genuine\"} — hope that helps",
            input())
        assertEquals(AIAssessment.REAL, v!!.assessment)
    }

    @Test
    fun malformedOrUnknownJudgmentYieldsNull() {
        assertNull(OnDeviceVerifier.parseVerdict("not json at all", input()))
        assertNull(OnDeviceVerifier.parseVerdict("""{"judgment":"garbage","reason":"x"}""", input()))
        assertNull(OnDeviceVerifier.parseVerdict("""{"reason":"no judgment key"}""", input()))
    }

    @Test
    fun parseAppliesTheCoherenceGuard() {
        // highRisk judgment with a "test data" reason → neutralized to unsure → no up-rank.
        val v = OnDeviceVerifier.parseVerdict(
            """{"judgment":"highRisk","reason":"this is a dummy example placeholder"}""", input(Confidence.LOW))
        assertEquals(AIAssessment.UNSURE, v!!.assessment)
        assertEquals("neutralized → engine band kept", Confidence.LOW, v.suggestedConfidence)
    }

    // MARK: - Capability / availability

    @Test
    fun capabilityExplanationsAreNonEmpty() {
        for (c in AICapability.entries) assertTrue(c.explanation.isNotBlank())
        assertTrue(AICapability.AVAILABLE.isAvailable)
        assertFalse(AICapability.DEVICE_NOT_ELIGIBLE.isAvailable)
    }
}
