// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Remediation: findings that were there last time and are not there now.
 *
 * "No current findings" alone does not tell the user whether the exposure was **dealt
 * with** or merely **not looked for**, and those are the two outcomes a security tool must
 * never conflate. Two numbers answer it — what the last scan cleared up (Home) and every
 * clearing event ever (Insights) — and one guard keeps them honest.
 *
 * The guard is the interesting part. Turning a detector off makes every finding it produced
 * vanish from the next scan, and a naive diff reports that as remediation: the app
 * congratulating the user for data that is still sitting on the device. So a comparison only
 * happens when both scans carry the same [ScanRecord.coverageKey], and records written
 * before the field exists carry an empty one, which means *unknown* rather than *nothing
 * changed*.
 *
 * The second thing worth more than the rest of this file: `newFindingsCount` now compares
 * against the location's PREVIOUS scan instead of every signature ever seen there. The
 * lifetime union remembered a signature forever, so a secret that was cleaned up and came
 * back was silently not "new" and the delta stayed flat — see
 * [aFindingThatComesBackIsNewAgainAndCanBeRemediatedTwice], which is also what makes
 * all-time remediation a count of EVENTS rather than a set size.
 */
class RemediationTest {

    private fun finding(type: String, line: Int, masked: String = "•••") = Finding(
        type = type, validator = type.lowercase(), confidence = Confidence.HIGH,
        confidenceScore = 90, line = line, masked = masked, matchText = "",
        rationale = "", verdict = "uncertain",
    )

    private fun file(path: String, fs: List<Finding>) = FileFindings(
        path = path, name = path.substringAfterLast('/'), findingCount = fs.size,
        high = fs.size, medium = 0, low = 0,
        incomplete = false, error = "", findings = fs,
    )

    /** A scan of `/tree/a` holding one finding per [types] entry, all in one file. */
    private fun scan(vararg types: String) = mapOf(
        "/tree/a/x.txt" to file("/tree/a/x.txt", types.mapIndexed { i, t -> finding(t, i + 1) }),
    )

    private val fullCoverage = InsightsMath.coverageKey(listOf("SSN", "EMAIL", "VISA"))
    private val narrowedCoverage = InsightsMath.coverageKey(listOf("SSN", "EMAIL"))

    private fun List<ScanRecord>.record(
        seq: Int,
        findings: Map<String, FileFindings>,
        folderPath: String = "/tree/a",
        coverageKey: String = "",
    ): List<ScanRecord> = InsightsMath.appended(
        this, id = "rec-$seq", dateMillis = 1_000L + seq,
        folderPath = folderPath, folderName = folderPath.substringAfterLast('/'),
        totalFiles = findings.size, findingsByPath = findings, coverageKey = coverageKey,
    )

    // --- the headline case ------------------------------------------------------

    @Test
    fun cleaningUpAFolderIsCountedAsRemediation() {
        // The user's own description: four findings, clean them up, re-scan. The rescan must
        // show no current findings AND four remediated.
        var recs = emptyList<ScanRecord>()
            .record(1, scan("SSN", "EMAIL", "VISA", "SSN"), coverageKey = fullCoverage)
        assertEquals(4, recs.last().totalFindings)
        assertEquals(4, recs.last().newFindingsCount)
        assertEquals("nothing to remediate on a first scan", 0, recs.last().remediatedCount)

        recs = recs.record(2, emptyMap(), coverageKey = fullCoverage)
        assertEquals("no current findings", 0, InsightsMath.activeFindings(recs))
        assertEquals("four cleared up", 4, recs.last().remediatedCount)
        assertEquals(RemediationCounts(thisScan = 4, allTime = 4), InsightsMath.remediation(recs))
    }

    @Test
    fun aPartialCleanupCountsOnlyWhatWentAway() {
        var recs = emptyList<ScanRecord>()
            .record(1, scan("SSN", "EMAIL", "VISA"), coverageKey = fullCoverage)
        recs = recs.record(2, scan("SSN"), coverageKey = fullCoverage)
        // "SSN" keeps line 1 in the fixture, so it is the same signature and survives.
        assertEquals(2, recs.last().remediatedCount)
        assertEquals(1, InsightsMath.activeFindings(recs))
        assertEquals("and nothing new appeared", 0, recs.last().newFindingsCount)
    }

    @Test
    fun anUnchangedRescanRemediatesNothing() {
        // The control. Re-scanning without touching anything must not manufacture progress.
        var recs = emptyList<ScanRecord>().record(1, scan("SSN", "EMAIL"), coverageKey = fullCoverage)
        recs = recs.record(2, scan("SSN", "EMAIL"), coverageKey = fullCoverage)
        assertEquals(0, recs.last().remediatedCount)
        assertEquals(0, recs.last().newFindingsCount)
        assertEquals(0, InsightsMath.remediation(recs).allTime)
    }

    @Test
    fun aFindingThatComesBackIsNewAgainAndCanBeRemediatedTwice() {
        // THE case the old lifetime-union dedup could not express, and the reason all-time
        // remediation counts events rather than measuring a set.
        var recs = emptyList<ScanRecord>().record(1, scan("SSN"), coverageKey = fullCoverage)
        recs = recs.record(2, emptyMap(), coverageKey = fullCoverage)              // cleaned
        recs = recs.record(3, scan("SSN"), coverageKey = fullCoverage)             // it's back
        assertEquals("a returning secret must be reported as new again", 1, recs.last().newFindingsCount)
        recs = recs.record(4, emptyMap(), coverageKey = fullCoverage)              // cleaned again

        assertEquals(RemediationCounts(thisScan = 1, allTime = 2), InsightsMath.remediation(recs))
        // Stated explicitly because it is the crux: no set difference over the whole history
        // can produce 2 here — the same signature was cleared twice.
        assertEquals("one distinct signature", 1, InsightsMath.totalUniqueFindings(recs))
    }

    @Test
    fun aFileRemovedFromTheFolderCountsAsRemediation() {
        // Deliberate reading, not an accident: from this location's point of view the
        // exposure is gone. Whether the file was deleted or moved elsewhere, the folder no
        // longer holds it — and a scan of wherever it went will report it there.
        var recs = emptyList<ScanRecord>().record(
            1,
            mapOf(
                "/tree/a/x.txt" to file("/tree/a/x.txt", listOf(finding("SSN", 1))),
                "/tree/a/y.txt" to file("/tree/a/y.txt", listOf(finding("EMAIL", 1))),
            ),
            coverageKey = fullCoverage,
        )
        recs = recs.record(
            2,
            mapOf("/tree/a/x.txt" to file("/tree/a/x.txt", listOf(finding("SSN", 1)))),
            coverageKey = fullCoverage,
        )
        assertEquals(1, recs.last().remediatedCount)
    }

    // --- the coverage guard ----------------------------------------------------

    @Test
    fun turningADetectorOffIsNotProgress() {
        // Without the guard this is the app congratulating the user for data still on the
        // device — the single most dishonest thing this feature could do.
        var recs = emptyList<ScanRecord>()
            .record(1, scan("SSN", "EMAIL", "VISA"), coverageKey = fullCoverage)
        recs = recs.record(2, scan("SSN", "EMAIL"), coverageKey = narrowedCoverage)
        assertEquals("a different detector set is not a comparison", 0, recs.last().remediatedCount)
        assertEquals(0, InsightsMath.remediation(recs).allTime)
    }

    @Test
    fun anUnknownCoverageOnEitherSideBlocksTheComparison() {
        // Empty means "we don't know what that scan could find", which is not the same as
        // "it could find everything". Both directions must refuse.
        var recs = emptyList<ScanRecord>().record(1, scan("SSN"), coverageKey = "")
        recs = recs.record(2, emptyMap(), coverageKey = fullCoverage)
        assertEquals("unknown baseline", 0, recs.last().remediatedCount)

        var other = emptyList<ScanRecord>().record(1, scan("SSN"), coverageKey = fullCoverage)
        other = other.record(2, emptyMap(), coverageKey = "")
        assertEquals("unknown current scan", 0, other.last().remediatedCount)
    }

    @Test
    fun restoringTheDetectorSetResumesComparison() {
        // The guard must not be sticky: narrowing then restoring coverage compares against
        // the narrowed scan, which is the honest baseline for "what changed since then".
        var recs = emptyList<ScanRecord>().record(1, scan("SSN", "EMAIL"), coverageKey = narrowedCoverage)
        recs = recs.record(2, scan("SSN"), coverageKey = narrowedCoverage)
        assertEquals(1, recs.last().remediatedCount)
    }

    @Test
    fun theCoverageKeyIsOrderIndependentAndEmptyMeansUnknown() {
        assertEquals(
            "re-selecting the same detectors in another order is the same coverage",
            InsightsMath.coverageKey(listOf("SSN", "EMAIL", "VISA")),
            InsightsMath.coverageKey(listOf("VISA", "SSN", "EMAIL")),
        )
        assertNotEquals(
            InsightsMath.coverageKey(listOf("SSN", "EMAIL")),
            InsightsMath.coverageKey(listOf("SSN", "EMAIL", "VISA")),
        )
        // Empty in, empty out. Hashing "" would produce a real value that compared EQUAL to
        // another unknown scan's, which is exactly the false comparison the guard prevents.
        assertEquals("", InsightsMath.coverageKey(emptyList()))
    }

    // --- attribution -----------------------------------------------------------

    @Test
    fun remediationIsPerLocation() {
        // Cleaning folder A must not be credited to a scan of folder B, and scanning B must
        // not look like A's findings vanished.
        var recs = emptyList<ScanRecord>()
            .record(1, scan("SSN", "EMAIL"), folderPath = "/tree/a", coverageKey = fullCoverage)
        recs = recs.record(2, scan("VISA"), folderPath = "/tree/b", coverageKey = fullCoverage)
        assertEquals("B has no prior scan of its own", 0, recs.last().remediatedCount)
        recs = recs.record(3, emptyMap(), folderPath = "/tree/a", coverageKey = fullCoverage)
        assertEquals(2, recs.last().remediatedCount)
        assertEquals("B's finding is untouched", 1, InsightsMath.activeFindings(recs))
    }

    @Test
    fun theBaselineIsChosenByDateNotByListPosition() {
        // Records normally arrive in date order but nothing enforces it, and a restored file
        // or a clock change must not make an older scan the baseline for a newer one.
        val first = InsightsMath.appended(
            emptyList(), "a", dateMillis = 5_000L, folderPath = "/tree/a", folderName = "a",
            totalFiles = 1, findingsByPath = scan("SSN", "EMAIL"), coverageKey = fullCoverage,
        )
        // Appended second but dated EARLIER: it must not be treated as the newer scan's
        // baseline, and it has no baseline of its own.
        val outOfOrder = InsightsMath.appended(
            first, "b", dateMillis = 1_000L, folderPath = "/tree/a", folderName = "a",
            totalFiles = 0, findingsByPath = emptyMap(), coverageKey = fullCoverage,
        )
        assertEquals("an earlier scan has no earlier baseline", 0, outOfOrder.last().remediatedCount)
        // …and `thisScan` reports the newest by date, not the last appended.
        assertEquals(0, InsightsMath.remediation(outOfOrder).thisScan)
    }

    @Test
    fun thisScanReadsTheMostRecentRecord() {
        var recs = emptyList<ScanRecord>().record(1, scan("SSN", "EMAIL"), coverageKey = fullCoverage)
        recs = recs.record(2, emptyMap(), coverageKey = fullCoverage)                 // 2 cleared
        recs = recs.record(3, scan("VISA"), folderPath = "/tree/b", coverageKey = fullCoverage)
        assertEquals("the newest scan cleared nothing", 0, InsightsMath.remediation(recs).thisScan)
        assertEquals("but the total remembers", 2, InsightsMath.remediation(recs).allTime)
    }

    // --- persistence -----------------------------------------------------------

    @Test
    fun theNewFieldsSurviveARoundTrip() {
        var recs = emptyList<ScanRecord>().record(1, scan("SSN", "EMAIL"), coverageKey = fullCoverage)
        recs = recs.record(2, scan("SSN"), coverageKey = fullCoverage)
        val decoded = requireNotNull(InsightsJson.decodeOrNull(InsightsJson.encode(recs)))
        assertEquals(1, decoded.last().remediatedCount)
        assertEquals(fullCoverage, decoded.last().coverageKey)
        assertEquals(
            "and the totals are identical after a round trip",
            InsightsMath.remediation(recs), InsightsMath.remediation(decoded),
        )
    }

    @Test
    fun historyWrittenBeforeThisFeatureDecodesAsUnknownNotAsZeroProgress() {
        // A record with neither field is a scan whose remediation is genuinely UNKNOWN. It
        // must contribute nothing to the total AND refuse to act as a baseline, or the first
        // scan after upgrading would report every finding in it as freshly cleared.
        val legacy = """
            [{"id":"old","dateMillis":1000,"folderPath":"/tree/a","folderName":"a",
              "totalFiles":1,"totalFindings":2,"highCount":2,"mediumCount":0,"lowCount":0,
              "newFindingsCount":2,"findings":[
                {"filePath":"/tree/a/x.txt","validator":"ssn","type":"SSN","line":1,
                 "masked":"•••","occurrence":0,"confidence":"HIGH"},
                {"filePath":"/tree/a/x.txt","validator":"email","type":"EMAIL","line":2,
                 "masked":"•••","occurrence":0,"confidence":"HIGH"}]}]
        """.trimIndent()
        val decoded = requireNotNull(InsightsJson.decodeOrNull(legacy))
        assertEquals(1, decoded.size)
        assertEquals(0, decoded.single().remediatedCount)
        assertEquals("", decoded.single().coverageKey)

        val next = decoded.record(2, emptyMap(), coverageKey = fullCoverage)
        assertEquals(
            "the first scan after upgrading must not claim the old findings were cleared",
            0, next.last().remediatedCount,
        )
        // The exposure still correctly falls — that half never depended on this feature.
        assertEquals(0, InsightsMath.activeFindings(next))
    }

    // --- the wiring ------------------------------------------------------------

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }

    @Test
    fun theCoverageKeyIsBuiltFromTheEffectiveEnabledSetNotTheEngineShorthand() {
        // activeChecks() returns an EMPTY list to mean "run everything" — the engine's
        // convention — and an empty coverage key means "unknown". Using it here would mark
        // the commonest configuration of all as un-comparable and switch remediation
        // tracking off for almost every user.
        val vm = source("ScanViewModel.kt")
        val fn = vm.substringAfter("private fun coverageKeyForScan()").substringBefore("\n\n")
        assertTrue(
            "must spell out the enabled set",
            fn.contains("_checks.value.checks.filter { settings.value.isEnabled(it) }"),
        )
        assertFalse("must not use the engine shorthand", fn.contains("activeChecks()"))
        // Every record path must stamp it, or its records silently opt out of comparison.
        // Counted against the record calls rather than a fixed number, so adding a record path
        // (the device scan's photo pass was the third) cannot pass without its stamp.
        val records = Regex("""insights\.recordScan\(""").findAll(vm).count()
        val stamped = Regex("""coverageKey = coverageKeyForScan\(\)""").findAll(vm).count() +
            // recordDeviceScan computes the key once for its per-location loop.
            Regex("""coverageKey = coverage,""").findAll(vm).count()
        assertEquals("every record path must stamp a coverage key", records, stamped)
    }

    @Test
    fun aCleanPhotoScanIsRecordedSoExposureCanFall() {
        // PhotoScanner only returns photos that HAD findings, so an empty map is the clean
        // outcome — unlike the folder path, where a clean file still produces its own
        // zero-findings entry. Skipping it left the previous, worse photo record as the only
        // one for that location, so Home and the widget showed the old findings forever.
        val vm = source("ScanViewModel.kt")
        val fn = vm.substringAfter("fun recordPhotoScan(").substringBefore("\n    }")
        assertFalse(
            "an empty findings map must no longer skip the record",
            fn.contains("if (findingsByPath.isEmpty()) return"),
        )
        assertTrue(
            "the real precondition is that a photo was actually read",
            fn.contains("if (totalScanned <= 0) return"),
        )
        val screen = source("PhotoScanScreen.kt")
        assertFalse(
            "and the screen must not gate the call either",
            screen.contains("if (outcome.results.isNotEmpty())"),
        )
    }

    @Test
    fun homeShowsThisScanAndInsightsShowsAllTime() {
        // The delineation, asserted on both sides so they cannot quietly converge on the
        // same number: Home answers "what just happened", Insights carries the cumulative
        // history.
        val home = source("HomeLandingScreen.kt")
        assertTrue(home.contains("InsightsMath.remediation(records).thisScan"))
        assertFalse("Home must not show the all-time figure", home.contains("remediation(records).allTime"))
        // Zero is not rendered: "0 cleared up" after a scan that had nothing to clear is
        // noise, and this line exists to acknowledge work the user actually did.
        assertTrue(home.contains("if (remediatedThisScan > 0)"))

        val insights = source("InsightsScreen.kt")
        assertTrue(insights.contains("InsightsMath.remediation(records).allTime"))
        assertFalse(insights.contains("remediation(records).thisScan"))
        // The caption must disclose the guard, or a user who disables detectors and sees no
        // progress has no way to know why.
        assertTrue(insights.contains("same detectors were switched on for both scans"))
    }

    @Test
    fun theLifetimeUnionDedupIsGone() {
        // The helper that made a returning finding permanently un-new. Its removal is the
        // behaviour change; leaving it in place would invite a future caller to reintroduce
        // the bug against the same records.
        assertFalse(source("InsightsStore.kt").contains("knownSignatures"))
    }

    @Test
    fun theStableHashIsSharedRatherThanDuplicated() {
        // A photo's content identity and a coverage key both persist this hash, so two
        // copies could drift — and a changed photo id silently re-scans every image.
        val models = source("ScanModels.kt")
        assertTrue(models.contains("internal fun stableHash("))
        assertTrue(
            "PhotoScanner must delegate rather than keep its own copy",
            Regex("""fun fnv1a\(s: String\): String = stableHash\(s\)""")
                .containsMatchIn(source("PhotoScanner.kt")),
        )
        // And it must still produce the iOS reference values — pinned in PhotoScannerTest.
        assertEquals("cbf29ce484222325", stableHash(""))
        assertEquals("a430d84680aabd0b", stableHash("hello"))
    }
}
