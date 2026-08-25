// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Pins the AI overlay's effect on [ScanUiState]'s displayed findings + counts. The
 * overlay is a PURE display transform over findingsByPath keyed by AIVerdict — the
 * safety-critical guarantees are: a HIGH_RISK verdict RAISES the effective band (and
 * the H/M/L counts follow), no verdict ever LOWERS a band, and dropping a verdict
 * reverts exactly to the engine band. Because findingsByPath is never mutated, a
 * stale verdict can only ever raise, never hide risk.
 */
class AiOverlayStateTest {

    private fun finding(conf: Confidence, line: Int) = Finding(
        type = "SSN", validator = "ssn", confidence = conf, confidenceScore = 80,
        line = line, masked = "•••", matchText = "123-45-6789", rationale = "", verdict = "uncertain",
        ordinal = line,   // distinct ordinal → distinct Finding.id
    )

    private fun ff(fs: List<Finding>) = FileFindings(
        path = "/x/f.txt", name = "f.txt", findingCount = fs.size,
        high = fs.count { it.confidence == Confidence.HIGH },
        medium = fs.count { it.confidence == Confidence.MEDIUM },
        low = fs.count { it.confidence == Confidence.LOW },
        incomplete = false, error = "", findings = fs,
    )

    /** The single file every case here uses. Named because the overlay key now needs it. */
    private val PATH = "/x/f.txt"

    // One LOW finding; base state with no AI overlay.
    private val low = finding(Confidence.LOW, 1)
    private fun baseState(verdicts: Map<String, AIVerdict> = emptyMap()) = ScanUiState(
        documents = listOf(FoundDocument("/x/f.txt", "f.txt", ".txt", 10, "10 B")),
        findingsByPath = mapOf("/x/f.txt" to ff(listOf(low))),
        aiVerdicts = verdicts,
        contentScanCompleted = true,
    )

    private fun highRiskVerdict(engine: Confidence) = AIVerdict(
        AIAssessment.HIGH_RISK, "looks live", engine,
        AIVerdict.adjusted(engine, AIAssessment.HIGH_RISK))

    @Test
    fun noVerdictLeavesEngineBandsUntouched() {
        val s = baseState()
        assertEquals(0, s.totalHigh)
        assertEquals(1, s.totalLow)
        assertEquals(Confidence.LOW, s.effectiveConfidence(PATH, low))
    }

    @Test
    fun highRiskVerdictRaisesTheEffectiveBandAndCounts() {
        val s = baseState(mapOf(low.qualifiedId(PATH) to highRiskVerdict(Confidence.LOW)))
        assertEquals("effective band is raised to HIGH", Confidence.HIGH, s.effectiveConfidence(PATH, low))
        // The count derivations read the effective (up-ranked) bands via visibleFindingsByPath.
        assertEquals(1, s.totalHigh)
        assertEquals(0, s.totalLow)
        assertEquals(1, s.filesWithHigh)
        // The finding COUNT is unchanged — AI adjusts severity, not existence.
        assertEquals(1, s.totalFindings)
    }

    @Test
    fun likelyTestVerdictNeverLowersTheBand() {
        // A HIGH engine finding with a "likely test" AI opinion must stay HIGH.
        val high = finding(Confidence.HIGH, 2)
        val s = ScanUiState(
            documents = listOf(FoundDocument("/x/f.txt", "f.txt", ".txt", 10, "10 B")),
            findingsByPath = mapOf("/x/f.txt" to ff(listOf(high))),
            aiVerdicts = mapOf(high.qualifiedId(PATH) to AIVerdict(
                AIAssessment.LIKELY_TEST, "looks like a placeholder", Confidence.HIGH,
                AIVerdict.adjusted(Confidence.HIGH, AIAssessment.LIKELY_TEST))),
            contentScanCompleted = true,
        )
        assertEquals("advisory only — band stays HIGH", Confidence.HIGH, s.effectiveConfidence(PATH, high))
        assertEquals(1, s.totalHigh)
        assertEquals(0, s.totalLow)
    }

    @Test
    fun droppingTheVerdictRevertsToTheEngineBand() {
        // Raised while the verdict is present…
        val raised = baseState(mapOf(low.qualifiedId(PATH) to highRiskVerdict(Confidence.LOW)))
        assertEquals(1, raised.totalHigh)
        // …and reverts exactly when the verdict is dropped (no snapshot needed —
        // findingsByPath was never mutated).
        val reverted = raised.copy(aiVerdicts = emptyMap())
        assertEquals(Confidence.LOW, reverted.effectiveConfidence(PATH, low))
        assertEquals(0, reverted.totalHigh)
        assertEquals(1, reverted.totalLow)
    }

    @Test
    fun aStaleVerdictKeyedToADifferentFindingCanNeverLower() {
        // Even if a verdict somehow keyed onto a finding it wasn't minted for, the
        // pure transform maps assessment→band raise-only, so it can only raise. Here a
        // HIGH engine finding with a stale HIGH_RISK verdict stays HIGH (no lowering
        // path exists); a LOW finding with no verdict stays LOW.
        val high = finding(Confidence.HIGH, 3)
        val s = ScanUiState(
            documents = listOf(FoundDocument("/x/f.txt", "f.txt", ".txt", 10, "10 B")),
            findingsByPath = mapOf("/x/f.txt" to ff(listOf(high))),
            aiVerdicts = mapOf(high.qualifiedId(PATH) to highRiskVerdict(Confidence.LOW)),  // "stale" engine=LOW
            contentScanCompleted = true,
        )
        // suggestedConfidence is HIGH regardless of the stale engineConfidence, and the
        // engine band is already HIGH, so the effective band is HIGH — never lowered.
        assertEquals(Confidence.HIGH, s.effectiveConfidence(PATH, high))
        assertEquals(1, s.totalHigh)

        // …and the case this test's NAME promised but its body never covered: a verdict
        // whose suggestedConfidence is LOWER than the finding's band. AIVerdict.adjusted
        // is raise-only relative to the band it was CONSTRUCTED with, so a verdict minted
        // for a LOW finding carries suggestedConfidence = LOW; applying it to a HIGH
        // finding used to lower it. The clamp in effectiveConfidence is what makes the
        // general claim true, not just the HIGH_RISK special case above.
        val lowering = AIVerdict(
            AIAssessment.REAL, "looks real", Confidence.LOW,
            AIVerdict.adjusted(Confidence.LOW, AIAssessment.REAL))
        assertEquals(Confidence.LOW, lowering.suggestedConfidence)
        val misapplied = s.copy(aiVerdicts = mapOf(high.qualifiedId(PATH) to lowering))
        assertEquals(
            "a verdict must never lower a band, however it reached the finding",
            Confidence.HIGH, misapplied.effectiveConfidence(PATH, high))
        assertEquals(1, misapplied.totalHigh)
    }
}
