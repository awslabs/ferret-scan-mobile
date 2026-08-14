// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Kotlin port of the iOS `TelemetryBucketTests` — same probes, same expected
 * strings — so both platforms are pinned to ONE bucketing contract and a drift on
 * either side fails here. Counts are collapsed into coarse ranges before they could
 * ever be sent, sensitive-data counts are treated more conservatively than activity
 * counts, and no exact large count escapes.
 */
class TelemetryBucketTest {

    // --- behavioral tier (files, photos) — fine at the bottom ---

    @Test
    fun behavioralIsExactForSmallCounts() {
        // 0–5 report exactly (common values, useful single-file vs batch signal).
        for (n in 0..5) assertEquals(n.toString(), Telemetry.Bucket.behavioral(n))
    }

    @Test
    fun behavioralRangesAbove() {
        assertEquals("6-10", Telemetry.Bucket.behavioral(6))
        assertEquals("6-10", Telemetry.Bucket.behavioral(10))
        assertEquals("11-25", Telemetry.Bucket.behavioral(11))
        assertEquals("26-50", Telemetry.Bucket.behavioral(50))
        assertEquals("51-100", Telemetry.Bucket.behavioral(100))
        assertEquals("101-500", Telemetry.Bucket.behavioral(500))
        assertEquals("501-1000", Telemetry.Bucket.behavioral(501))
        assertEquals("1001-5000", Telemetry.Bucket.behavioral(5_000))
        assertEquals("5001-25000", Telemetry.Bucket.behavioral(25_000))
        assertEquals("25001-100000", Telemetry.Bucket.behavioral(100_000))
        assertEquals("100000+", Telemetry.Bucket.behavioral(100_001))
        assertEquals("100000+", Telemetry.Bucket.behavioral(5_000_000))
    }

    @Test
    fun largeFolderRangesStayDistinguishable() {
        // A power user with tens of thousands of files must NOT collapse into the same
        // bucket as a 600-file scan (large-folder performance signal).
        assertNotEquals(Telemetry.Bucket.behavioral(600), Telemetry.Bucket.behavioral(50_000))
    }

    @Test
    fun behavioralNegativeClampsToZero() {
        assertEquals("0", Telemetry.Bucket.behavioral(-3))
    }

    // --- sensitive tier (findings, high-risk) — conservative ---

    @Test
    fun sensitiveTierBoundaries() {
        assertEquals("0", Telemetry.Bucket.sensitive(0))
        assertEquals("1", Telemetry.Bucket.sensitive(1))
        assertEquals("2", Telemetry.Bucket.sensitive(2))
        assertEquals("3-5", Telemetry.Bucket.sensitive(3))
        assertEquals("3-5", Telemetry.Bucket.sensitive(5))
        assertEquals("6-10", Telemetry.Bucket.sensitive(6))
        assertEquals("11-25", Telemetry.Bucket.sensitive(25))
        assertEquals("26-100", Telemetry.Bucket.sensitive(100))
        assertEquals("100+", Telemetry.Bucket.sensitive(101))
        assertEquals("100+", Telemetry.Bucket.sensitive(99_999))
    }

    @Test
    fun sensitiveIsNeverFinerThanBehavioral() {
        // The whole point of two tiers: for the same count, the sensitive tier must
        // never reveal MORE than the behavioral one. Checked over the range where
        // behavioral reports exact values (0–5): 3 is exact behaviorally but "3-5"
        // sensitively, so a findings count is always at least as coarse as a file count.
        for (n in 3..5) {
            assertEquals(n.toString(), Telemetry.Bucket.behavioral(n))
            assertEquals("3-5", Telemetry.Bucket.sensitive(n))
        }
    }

    // --- routing: the right key uses the right tier ---

    @Test
    fun findingsAndHighUseTheSensitiveTier() {
        // 47 findings must report as the sensitive range, never behavioral "26-50".
        val (fk, fv) = Telemetry.Param.Count(Telemetry.CountKey.FINDINGS, 47).keyValue
        assertEquals("findings", fk)
        assertEquals("26-100", fv)
        val (hk, hv) = Telemetry.Param.Count(Telemetry.CountKey.HIGH, 4).keyValue
        assertEquals("high", hk)
        assertEquals("3-5", hv)
    }

    @Test
    fun filesAndPhotosUseTheBehavioralTier() {
        val (fk, fv) = Telemetry.Param.Count(Telemetry.CountKey.FILES, 3).keyValue
        assertEquals("files", fk)
        assertEquals("3", fv)              // exact — behavioral tier
        val (pk, pv) = Telemetry.Param.Count(Telemetry.CountKey.PHOTOS, 40).keyValue
        assertEquals("photos", pk)
        assertEquals("26-50", pv)
    }

    @Test
    fun everySensitiveKeyIsRoutedToTheSensitiveTier() {
        // The tier is a property of the KEY, so a call site cannot pick the wrong one.
        // Guard the classification itself: anything describing the user's sensitive-data
        // footprint must be on the conservative tier.
        val sensitive = listOf(
            Telemetry.CountKey.FINDINGS, Telemetry.CountKey.HIGH, Telemetry.CountKey.MEDIUM,
            Telemetry.CountKey.LOW, Telemetry.CountKey.AI_UP_RANKED,
            Telemetry.CountKey.AI_DOWN_RANKED, Telemetry.CountKey.AI_UNCHANGED,
            Telemetry.CountKey.DISTINCT_VALIDATOR_TYPES,
        )
        sensitive.forEach {
            assertEquals("${it.wire} must use the sensitive tier", Telemetry.Tier.SENSITIVE, it.tier)
        }
        // And only the two low-sensitivity activity counts are behavioral.
        assertEquals(Telemetry.Tier.BEHAVIORAL, Telemetry.CountKey.FILES.tier)
        assertEquals(Telemetry.Tier.BEHAVIORAL, Telemetry.CountKey.PHOTOS.tier)
        // Exhaustiveness: every key is accounted for above, so a NEW key must be
        // classified deliberately rather than defaulting to the finer tier.
        assertEquals(
            "a new CountKey was added — classify its tier and add it here",
            sensitive.size + 2, Telemetry.CountKey.entries.size,
        )
    }

    // --- the core privacy guarantee: no exact large count ever escapes ---

    @Test
    fun largeCountsAreNeverExact() {
        for (n in listOf(1_000, 12_345, 987_654)) {
            for (key in Telemetry.CountKey.entries) {
                val v = Telemetry.Param.Count(key, n).keyValue.second
                assertNotEquals(
                    "count $n for ${key.wire} leaked as an exact value; large counts must be bucketed",
                    n.toString(), v,
                )
                assertTrue(
                    "count $n for ${key.wire} => $v; expected a range or catch-all",
                    v.contains("-") || v.endsWith("+"),
                )
            }
        }
    }

    @Test
    fun veryLargeCountsFallInTheCatchAll() {
        assertEquals(
            "100000+",
            Telemetry.Param.Count(Telemetry.CountKey.FILES, 5_000_000).keyValue.second,
        )
        assertEquals(
            "100+",
            Telemetry.Param.Count(Telemetry.CountKey.FINDINGS, 5_000_000).keyValue.second,
        )
    }

    @Test
    fun flagsAreBooleanStrings() {
        assertEquals(
            "true",
            Telemetry.Param.Flag(Telemetry.FlagKey.HAD_FINDINGS, true).keyValue.second,
        )
        assertEquals("false", Telemetry.Param.Flag(Telemetry.FlagKey.PDF, false).keyValue.second)
    }

    /**
     * Total-coverage guarantee: EVERY integer a count could take — negative, zero,
     * small, huge, Int.MAX_VALUE — maps to a non-empty bucket, and anything above the
     * top range lands in the `+` catch-all. No value can fall through.
     */
    @Test
    fun everyCountKeyAlwaysBuckets() {
        val probes = listOf(
            Int.MIN_VALUE, -1, 0, 1, 5, 99, 100, 500, 100_000, 100_001, 1_000_000, Int.MAX_VALUE,
        )
        for (key in Telemetry.CountKey.entries) {
            for (n in probes) {
                val v = Telemetry.Param.Count(key, n).keyValue.second
                assertTrue("${key.wire}($n) produced no bucket", v.isNotEmpty())
            }
            val top = Telemetry.Param.Count(key, Int.MAX_VALUE).keyValue.second
            assertTrue(
                "${key.wire}(Int.MAX_VALUE) = $top; the top bucket must be an unbounded catch-all",
                top.endsWith("+"),
            )
        }
    }

    // --- duration is coarsened, never milliseconds ---

    @Test
    fun durationBucketBoundaries() {
        assertEquals(Telemetry.DurationBucket.SUB_1S, Telemetry.DurationBucket.of(0.4))
        assertEquals(Telemetry.DurationBucket.ONE_TO_FIVE, Telemetry.DurationBucket.of(1.0))
        assertEquals(Telemetry.DurationBucket.FIVE_TO_THIRTY, Telemetry.DurationBucket.of(5.0))
        assertEquals(Telemetry.DurationBucket.THIRTY_TO_TWO_MIN, Telemetry.DurationBucket.of(30.0))
        assertEquals(Telemetry.DurationBucket.OVER_TWO_MIN, Telemetry.DurationBucket.of(120.0))
        assertEquals(Telemetry.DurationBucket.OVER_TWO_MIN, Telemetry.DurationBucket.of(99_999.0))
        // The millis convenience must agree with the seconds form.
        assertEquals(Telemetry.DurationBucket.FIVE_TO_THIRTY, Telemetry.DurationBucket.ofMillis(6_000))
    }

    @Test
    fun durationNeverCarriesAnExactValue() {
        // Every label is a range or a bounded token — never a number that could be
        // read back as a precise timing.
        Telemetry.DurationBucket.entries.forEach {
            assertTrue(
                "duration label ${it.label} must be a range/threshold, not an exact value",
                it.label.contains("-") || it.label.startsWith("<") || it.label.endsWith("+"),
            )
        }
    }

    // --- fraction bucket (detector config posture) ---

    @Test
    fun fractionBucketBoundaries() {
        assertEquals(Telemetry.FractionBucket.NONE, Telemetry.FractionBucket.of(0, 19))
        assertEquals(Telemetry.FractionBucket.MINIMAL, Telemetry.FractionBucket.of(1, 19))
        assertEquals(Telemetry.FractionBucket.FEW, Telemetry.FractionBucket.of(6, 19))
        assertEquals(Telemetry.FractionBucket.HALF, Telemetry.FractionBucket.of(10, 19))
        assertEquals(Telemetry.FractionBucket.MOST, Telemetry.FractionBucket.of(18, 19))
        assertEquals(Telemetry.FractionBucket.ALL, Telemetry.FractionBucket.of(19, 19))
    }

    @Test
    fun fractionBucketHandlesAnUnknownDetectorList() {
        // total == 0 happens when the engine failed to report its validators. It must
        // not divide by zero or claim "all".
        assertEquals(Telemetry.FractionBucket.NONE, Telemetry.FractionBucket.of(0, 0))
        assertEquals(Telemetry.FractionBucket.NONE, Telemetry.FractionBucket.of(5, 0))
    }

    @Test
    fun fractionBucketNeverRevealsTheExactCombination() {
        // The privacy point: the ~19-toggle combination is a quasi-identifier, so many
        // distinct enabled-counts must collapse into few buckets.
        val labels = (0..19).map { Telemetry.FractionBucket.of(it, 19).label }.toSet()
        assertTrue(
            "20 distinct enabled-counts collapsed to ${labels.size} buckets; expected ≤ 6",
            labels.size <= 6,
        )
    }

    // --- top band ---

    @Test
    fun topBandPrefersTheStrongestPresentBand() {
        assertEquals(Telemetry.Band.HIGH, Telemetry.topBand(high = 1, medium = 9, low = 9))
        assertEquals(Telemetry.Band.MEDIUM, Telemetry.topBand(high = 0, medium = 1, low = 9))
        assertEquals(Telemetry.Band.LOW, Telemetry.topBand(high = 0, medium = 0, low = 1))
        // A clean scan is reported as `none` — the absence of findings is itself the
        // useful signal ("most scans find nothing").
        assertEquals(Telemetry.Band.NONE, Telemetry.topBand(high = 0, medium = 0, low = 0))
    }

    // --- file categories: presence only, coarse ---

    @Test
    fun fileCategoryMapsExtensionsWithOrWithoutADot() {
        // The engine reports extensions with a leading dot; other call sites may not.
        assertEquals(Telemetry.FileCategory.PDF, Telemetry.FileCategory.of(".pdf"))
        assertEquals(Telemetry.FileCategory.PDF, Telemetry.FileCategory.of("pdf"))
        assertEquals(Telemetry.FileCategory.SPREADSHEET, Telemetry.FileCategory.of(".CSV"))
        assertEquals(Telemetry.FileCategory.IMAGE, Telemetry.FileCategory.of(".HEIC"))
        assertEquals(Telemetry.FileCategory.CODE, Telemetry.FileCategory.of(".kt"))
        assertEquals(Telemetry.FileCategory.DOCUMENT, Telemetry.FileCategory.of(".docx"))
        assertEquals(Telemetry.FileCategory.ARCHIVE, Telemetry.FileCategory.of(".zip"))
        // Anything unrecognized is OTHER — never the raw extension.
        assertEquals(Telemetry.FileCategory.OTHER, Telemetry.FileCategory.of(".sqlite3"))
        assertEquals(Telemetry.FileCategory.OTHER, Telemetry.FileCategory.of(""))
    }

    @Test
    fun fileCategoryFlagsArePresenceOnlyAndNeverCarryTheExtension() {
        val flags = Telemetry.fileCategoryFlags(
            listOf(".pdf", ".pdf", ".pdf", ".png", ".unknownext"),
        )
        val map = flags.associate { it.keyValue }
        assertEquals("true", map["scannedPdf"])
        assertEquals("true", map["scannedImages"])
        assertEquals("false", map["scannedDocument"])
        assertEquals("false", map["scannedSpreadsheet"])
        assertEquals("false", map["scannedCode"])
        // Presence only: three PDFs must not leak a count of 3 anywhere.
        assertTrue(
            "file-category flags must be booleans only — a count would map footprint→type",
            map.values.all { it == "true" || it == "false" },
        )
        // And no value may contain a raw extension.
        assertTrue(
            "no flag may carry an extension",
            map.keys.none { it.contains("unknownext") } && map.values.none { it.contains("pdf") },
        )
    }

    // --- detection breadth, not identity ---

    @Test
    fun distinctValidatorCountReportsBreadthNotWhichValidators() {
        fun f(validator: String) = Finding(
            type = validator, validator = validator, confidence = Confidence.HIGH,
            confidenceScore = 95, line = 1, masked = "•••", matchText = "",
            rationale = "", verdict = "",
        )
        fun file(vararg validators: String) = FileFindings(
            path = "/x", name = "x", findingCount = validators.size,
            high = validators.size, medium = 0, low = 0,
            incomplete = false, error = "", findings = validators.map { f(it) },
        )
        // Two files, four findings, three distinct validators (SSN repeats).
        val n = Telemetry.distinctValidatorCount(
            listOf(file("SSN", "EMAIL"), file("SSN", "CREDIT_CARD")),
        )
        assertEquals(3, n)
        // It is reported through the sensitive tier, so even the breadth is coarse.
        assertEquals(
            "3-5",
            Telemetry.Param.Count(Telemetry.CountKey.DISTINCT_VALIDATOR_TYPES, n).keyValue.second,
        )
    }

    @Test
    fun distinctValidatorCountIgnoresBlankValidators() {
        val blank = FileFindings(
            path = "/x", name = "x", findingCount = 1, high = 1, medium = 0, low = 0,
            incomplete = false, error = "", findings = listOf(
                Finding(
                    type = "", validator = "", confidence = Confidence.HIGH, confidenceScore = 95,
                    line = 1, masked = "•••", matchText = "", rationale = "", verdict = "",
                ),
            ),
        )
        assertEquals(0, Telemetry.distinctValidatorCount(listOf(blank)))
    }

    // --- AI capability mapping ---

    @Test
    fun everyAiCapabilityHasAnExplicitWireValue() {
        // An explicit map (not `name`) so the user-facing `explanation` can never leak
        // and an enum rename can't silently change the reported vocabulary.
        AICapability.entries.forEach { cap ->
            val label = Telemetry.AICap.of(cap).label
            assertTrue("AICapability.$cap produced an empty wire value", label.isNotEmpty())
            assertNotEquals(
                "the wire value for $cap must not be its user-facing explanation",
                cap.explanation, label,
            )
        }
        assertEquals("available", Telemetry.AICap.of(AICapability.AVAILABLE).label)
        assertEquals(
            "deviceNotEligible",
            Telemetry.AICap.of(AICapability.DEVICE_NOT_ELIGIBLE).label,
        )
    }
}
