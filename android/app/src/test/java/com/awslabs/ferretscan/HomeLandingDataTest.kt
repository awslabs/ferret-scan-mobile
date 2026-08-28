// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for the pure Home-landing derivation (`HomeLandingData`) and the
 * count-based `ThreatLevel.from` + shared `relativeTime`. Mirrors the parity contract
 * with iOS `HomeView`: the Overall card must equal Insights "Active Findings"; Recent
 * Scans is newest-per-location, capped at 3; the empty state shows before any scan.
 */
class HomeLandingDataTest {

    /** A minimal record with explicit counts + timestamp; findings list left empty
     *  (HomeLandingData reads the stored counts, not the signatures). Active-findings
     *  parity tests that DO need signatures build them via [InsightsMath.appended]. */
    private fun rec(
        id: String,
        folderPath: String,
        dateMillis: Long,
        total: Int,
        high: Int = 0,
        medium: Int = 0,
        low: Int = 0,
        folderName: String = folderPath.substringAfterLast('/'),
    ) = ScanRecord(
        id = id, dateMillis = dateMillis, folderPath = folderPath, folderName = folderName,
        totalFiles = 1, totalFindings = total, highCount = high, mediumCount = medium,
        lowCount = low, findings = emptyList(), newFindingsCount = total,
    )

    // --- empty / first-run ---

    @Test
    fun emptyHistoryHasNoContent() {
        val records = emptyList<ScanRecord>()
        assertTrue("empty history drives the not-scanned-yet state", !HomeLandingData.hasHistory(records))
        assertNull(HomeLandingData.latest(records))
        assertEquals(0, HomeLandingData.activeFindings(records, EVERYTHING))
        assertEquals(0, HomeLandingData.activeBands(records, EVERYTHING).total)
        assertTrue(HomeLandingData.recentLocations(records).isEmpty())
    }

    /**
     * Home reads persisted records, which are stored UNFILTERED, so every displayed count is
     * narrowed by the active level. EVERYTHING keeps these tests about the aggregation itself;
     * the narrowing is owned by [levelNarrowsWhatHomeDisplays] below.
     */
    private val EVERYTHING = FindingSensitivity.EVERYTHING

    // --- latest ---

    @Test
    fun latestIsTheMostRecentByDateNotInsertionOrder() {
        // Insert out of date order: the middle one is newest.
        val records = listOf(
            rec("a", "/tree/a", dateMillis = 100, total = 1),
            rec("b", "/tree/b", dateMillis = 300, total = 5),
            rec("c", "/tree/c", dateMillis = 200, total = 3),
        )
        assertEquals("b", HomeLandingData.latest(records)?.id)
    }

    // --- recent locations (dedup by folderPath, newest-first, cap 3) ---

    @Test
    fun recentLocationsDedupesByFolderKeepingNewestPerLocation() {
        val records = listOf(
            rec("a1", "/tree/a", dateMillis = 100, total = 1),
            rec("a2", "/tree/a", dateMillis = 400, total = 9),  // newer scan of same folder
            rec("b1", "/tree/b", dateMillis = 200, total = 2),
        )
        val recent = HomeLandingData.recentLocations(records)
        assertEquals("one row per distinct folder", 2, recent.size)
        // /tree/a is newest overall → first; and it's the NEWER of its two scans.
        assertEquals("a2", recent[0].id)
        assertEquals(9, recent[0].totalFindings)
        assertEquals("b1", recent[1].id)
    }

    @Test
    fun recentLocationsCapsAtThreeDistinctFolders() {
        val records = (1..6).map { rec("r$it", "/tree/$it", dateMillis = it * 100L, total = it) }
        val recent = HomeLandingData.recentLocations(records)
        assertEquals(HomeLandingData.RECENT_LIMIT, recent.size)
        // Newest-first: folders 6,5,4.
        assertEquals(listOf("/tree/6", "/tree/5", "/tree/4"), recent.map { it.folderPath })
    }

    // --- active findings parity with Insights ---

    @Test
    fun overallActiveFindingsEqualsInsightsActiveFindings() {
        // Two locations; the second is rescanned cleaner. Active = latest-per-location.
        val f1 = mapOf("/tree/a/x" to file("/tree/a/x", listOf(
            fnd("SSN", Confidence.HIGH, 1), fnd("EMAIL", Confidence.MEDIUM, 2))))
        val f2 = mapOf("/tree/b/y" to file("/tree/b/y", listOf(
            fnd("CARD", Confidence.HIGH, 1))))
        val f2b = mapOf("/tree/b/y" to file("/tree/b/y", emptyList()))  // b came back clean

        var records = InsightsMath.appended(emptyList(), "1", 100, "/tree/a", "a", 1, f1)
        records = InsightsMath.appended(records, "2", 200, "/tree/b", "b", 1, f2)
        records = InsightsMath.appended(records, "3", 300, "/tree/b", "b", 1, f2b)

        // a's 2 findings + b's latest (0) = 2.
        assertEquals(2, HomeLandingData.activeFindings(records, EVERYTHING))
        assertEquals("landing Overall == Insights Active Findings",
            InsightsMath.activeFindings(records, EVERYTHING),
            HomeLandingData.activeFindings(records, EVERYTHING))
        // Bands sum to the same active total.
        val bands = HomeLandingData.activeBands(records, EVERYTHING)
        assertEquals(2, bands.total)
        assertEquals(1, bands.high)     // a's SSN
        assertEquals(1, bands.medium)   // a's EMAIL
    }

    @Test
    fun theLatestScanCardDescribesTheWholeSessionNotOneOfItsLocations() {
        // Observed on a real device scan: three locations recorded milliseconds apart, and the
        // card showed "Pictures · All Clear" immediately after the scan had found 74 findings in
        // Downloads — because Pictures happened to be written last and "latest" meant "newest
        // single record".
        val session = "s1"
        val hit = mapOf("/d/x" to file("/d/x", listOf(fnd("SSN", Confidence.HIGH, 1))))
        var recs = InsightsMath.appended(
            emptyList(), "1", 100, "/d", "Downloads", 1, hit, sessionId = session,
        )
        recs = InsightsMath.appended(
            recs, "2", 101, "/dcim", "Camera", 0, emptyMap(), sessionId = session,
        )
        recs = InsightsMath.appended(
            recs, "3", 102, "/pics", "Pictures", 0, emptyMap(), sessionId = session,
        )

        val summary = requireNotNull(HomeLandingData.latestSessionSummary(records = recs, sensitivity = EVERYTHING))
        assertEquals("the session spans three places", 3, summary.locationCount)
        assertEquals("This device", summary.name)
        assertEquals("and its findings are the session's, not one location's", 1, summary.bands.total)
        assertEquals(1, summary.bands.high)
    }

    @Test
    fun aSingleLocationScanStillShowsItsOwnName() {
        // The control: the aggregation must not rename an ordinary one-folder scan.
        val hit = mapOf("/d/x" to file("/d/x", listOf(fnd("SSN", Confidence.HIGH, 1))))
        val recs = InsightsMath.appended(
            emptyList(), "1", 100, "/d", "Downloads", 1, hit, sessionId = "s1",
        )
        val summary = requireNotNull(HomeLandingData.latestSessionSummary(recs, EVERYTHING))
        assertEquals("Downloads", summary.name)
        assertEquals(1, summary.locationCount)
    }

    @Test
    fun aRecordWrittenBeforeSessionsIsItsOwnSession() {
        // Pre-field history has an empty session id. Grouping by it would lump EVERY old record
        // into one giant "session", so an empty id has to mean "a session of one" — which is
        // exactly what those records were.
        var recs = InsightsMath.appended(emptyList(), "1", 100, "/a", "A", 1, emptyMap())
        recs = InsightsMath.appended(recs, "2", 200, "/b", "B", 1, emptyMap())
        val session = InsightsMath.latestSession(recs)
        assertEquals(1, session.size)
        assertEquals("2", session.single().id)
    }

    @Test
    fun anEarlierSessionIsNotMixedIntoTheLatest() {
        val hit = mapOf("/d/x" to file("/d/x", listOf(fnd("SSN", Confidence.HIGH, 1))))
        var recs = InsightsMath.appended(emptyList(), "old", 100, "/d", "Downloads", 1, hit, sessionId = "s0")
        recs = InsightsMath.appended(recs, "new1", 200, "/dcim", "Camera", 1, emptyMap(), sessionId = "s1")
        recs = InsightsMath.appended(recs, "new2", 201, "/pics", "Pictures", 1, emptyMap(), sessionId = "s1")
        val session = InsightsMath.latestSession(recs)
        assertEquals(2, session.size)
        assertTrue(session.all { it.sessionId == "s1" })
    }

    @Test
    fun levelNarrowsWhatHomeDisplays() {
        // The bug this closes, measured on a real scan: Home showed "128 findings · H 65 M 9
        // L 54" while the Dashboard showed 74 for the SAME scan, the difference being exactly
        // the 54 low-confidence findings the Balanced default withholds. Records are stored
        // unfiltered on purpose — widening the level later must not need a rescan — so the
        // narrowing has to happen where they are DISPLAYED.
        val findings = mapOf(
            "/tree/a/x" to file("/tree/a/x", listOf(
                fnd("SSN", Confidence.HIGH, 1),
                fnd("EMAIL", Confidence.MEDIUM, 2),
                fnd("PHONE", Confidence.LOW, 3),
            )),
        )
        val records = InsightsMath.appended(emptyList(), "1", 100, "/tree/a", "a", 1, findings)
        val record = records.single()

        // The record itself keeps all three — that is the point of recording raw.
        assertEquals(3, record.totalFindings)

        assertEquals(3, HomeLandingData.bandsOf(record, FindingSensitivity.EVERYTHING).total)
        assertEquals(2, HomeLandingData.bandsOf(record, FindingSensitivity.BALANCED).total)
        assertEquals(1, HomeLandingData.bandsOf(record, FindingSensitivity.HIGH_ONLY).total)
        // The withheld band reads as zero rather than being merged into another.
        assertEquals(0, HomeLandingData.bandsOf(record, FindingSensitivity.BALANCED).low)
        assertEquals(0, HomeLandingData.bandsOf(record, FindingSensitivity.HIGH_ONLY).medium)

        // …and the Overall card, the Insights tile and the widget all agree with it.
        listOf(
            FindingSensitivity.EVERYTHING to 3,
            FindingSensitivity.BALANCED to 2,
            FindingSensitivity.HIGH_ONLY to 1,
        ).forEach { (level, expected) ->
            assertEquals("Overall at $level", expected,
                HomeLandingData.activeBands(records, level).total)
            assertEquals("Insights Active Findings at $level", expected,
                InsightsMath.activeFindings(records, level))
            assertEquals("widget at $level", expected,
                InsightsMath.widgetSnapshot(records, sensitivity = level).totalFindings)
        }
    }

    @Test
    fun theWidgetsTypeBreakdownIsNarrowedTheSameWay() {
        // The totals and the breakdown must not disagree: a widget saying "1 finding" over a
        // list naming three types is the same contradiction one layer down.
        val findings = mapOf(
            "/tree/a/x" to file("/tree/a/x", listOf(
                fnd("SSN", Confidence.HIGH, 1),
                fnd("EMAIL", Confidence.MEDIUM, 2),
                fnd("PHONE", Confidence.LOW, 3),
            )),
        )
        val records = InsightsMath.appended(emptyList(), "1", 100, "/tree/a", "a", 1, findings)
        val types = InsightsMath.widgetSnapshot(
            records, sensitivity = FindingSensitivity.HIGH_ONLY,
        ).topTypes
        assertEquals(1, types.size)
        assertEquals("SSN", types.single().type)
    }

    @Test
    fun activeBandsUseLatestScanPerLocationNotAllHistory() {
        // One folder scanned twice: first has a high finding, rescan is clean.
        val withHigh = mapOf("/tree/a/x" to file("/tree/a/x", listOf(fnd("SSN", Confidence.HIGH, 1))))
        val clean = mapOf("/tree/a/x" to file("/tree/a/x", emptyList()))
        var records = InsightsMath.appended(emptyList(), "1", 100, "/tree/a", "a", 1, withHigh)
        records = InsightsMath.appended(records, "2", 200, "/tree/a", "a", 1, clean)
        val bands = HomeLandingData.activeBands(records, EVERYTHING)
        assertEquals("the latest (clean) scan wins, so no active high", 0, bands.high)
        assertEquals(0, bands.total)
    }

    // --- ThreatLevel.from(counts) ---

    @Test
    fun threatLevelFromCountsMatchesPriority() {
        assertEquals(ThreatLevel.NOT_SCANNED, ThreatLevel.from(false, 5, 5, 5))
        assertEquals(ThreatLevel.CRITICAL, ThreatLevel.from(true, 1, 0, 0))
        assertEquals(ThreatLevel.CRITICAL, ThreatLevel.from(true, 1, 9, 9))  // any high wins
        assertEquals(ThreatLevel.WARNING, ThreatLevel.from(true, 0, 1, 9))
        assertEquals(ThreatLevel.LOW, ThreatLevel.from(true, 0, 0, 1))
        assertEquals(ThreatLevel.CLEAN, ThreatLevel.from(true, 0, 0, 0))
    }

    // --- donut segments ---

    @Test
    fun donutSegmentsAreEmptyWhenThereAreNoFindings() {
        assertTrue(HomeLandingData.donutSegments(0, 0, 0).isEmpty())
    }

    @Test
    fun donutSegmentsAreProportionalContiguousAndCloseTheRing() {
        // 2 high + 1 medium + 1 low = quarters: H gets half, M and L a quarter each.
        val segs = HomeLandingData.donutSegments(2, 1, 1)
        assertEquals(3, segs.size)
        assertEquals(Confidence.HIGH, segs[0].band)
        assertEquals(0f, segs[0].start, 1e-6f)
        assertEquals(0.5f, segs[0].sweep, 1e-6f)
        assertEquals(Confidence.MEDIUM, segs[1].band)
        assertEquals(0.5f, segs[1].start, 1e-6f)
        assertEquals(0.25f, segs[1].sweep, 1e-6f)
        assertEquals(Confidence.LOW, segs[2].band)
        assertEquals(0.75f, segs[2].start, 1e-6f)
        // Each segment starts where the previous ended; the last closes at exactly 1.
        assertEquals(1f, segs[2].start + segs[2].sweep, 0f)
    }

    @Test
    fun donutSegmentsOmitZeroBandsAndSingleBandFillsTheRing() {
        val onlyMedium = HomeLandingData.donutSegments(0, 7, 0)
        assertEquals(1, onlyMedium.size)
        assertEquals(Confidence.MEDIUM, onlyMedium[0].band)
        assertEquals(0f, onlyMedium[0].start, 0f)
        assertEquals(1f, onlyMedium[0].sweep, 0f)
        // H + L with no M: L starts right where H ends, no gap for the missing band.
        val skipMiddle = HomeLandingData.donutSegments(1, 0, 3)
        assertEquals(2, skipMiddle.size)
        assertEquals(Confidence.HIGH, skipMiddle[0].band)
        assertEquals(Confidence.LOW, skipMiddle[1].band)
        assertEquals(skipMiddle[0].sweep, skipMiddle[1].start, 1e-6f)
        assertEquals(1f, skipMiddle[1].start + skipMiddle[1].sweep, 0f)
    }

    @Test
    fun donutSegmentsSurviveFloatRoundingOnAwkwardTotals() {
        // 1/3 splits don't sum to exactly 1 in float; the last segment must be
        // stretched so the ring still closes with no sliver gap.
        val thirds = HomeLandingData.donutSegments(1, 1, 1)
        assertEquals(1f, thirds.last().start + thirds.last().sweep, 0f)
        val awkward = HomeLandingData.donutSegments(3, 7, 11)
        assertEquals(1f, awkward.last().start + awkward.last().sweep, 0f)
    }

    // --- relativeTime ---

    @Test
    fun relativeTimeBucketsCoarsely() {
        val now = 10_000_000_000L
        assertEquals("just now", relativeTime(now - 30_000, now))            // 30s
        assertEquals("5m ago", relativeTime(now - 5 * 60_000L, now))
        assertEquals("3h ago", relativeTime(now - 3 * 3_600_000L, now))
        assertEquals("2d ago", relativeTime(now - 2 * 86_400_000L, now))
        // A future timestamp (clock skew) clamps to "just now", never negative.
        assertEquals("just now", relativeTime(now + 60_000, now))
    }

    // --- fixtures for the parity tests ---

    private fun fnd(type: String, conf: Confidence, line: Int) = Finding(
        type = type, validator = type.lowercase(), confidence = conf, confidenceScore = 90,
        line = line, masked = "•••", matchText = "", rationale = "", verdict = "uncertain",
    )

    private fun file(path: String, fs: List<Finding>) = FileFindings(
        path = path, name = path.substringAfterLast('/'), findingCount = fs.size,
        high = fs.count { it.confidence == Confidence.HIGH },
        medium = fs.count { it.confidence == Confidence.MEDIUM },
        low = fs.count { it.confidence == Confidence.LOW },
        incomplete = false, error = "", findings = fs,
    )
}
