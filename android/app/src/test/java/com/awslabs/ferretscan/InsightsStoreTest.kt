// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for the pure insights math + JSON layer (the subtle dedup/trend logic
 * ported from iOS InsightsStore). File-backed persistence is thin and covered by
 * the round-trip test here; the ViewModel wiring is instrumented.
 */
class InsightsStoreTest {

    private fun finding(type: String, conf: Confidence, line: Int, masked: String = "•••") = Finding(
        type = type, validator = type.lowercase(), confidence = conf, confidenceScore = 90,
        line = line, masked = masked, matchText = "", rationale = "", verdict = "uncertain",
    )

    private fun fileFindings(path: String, name: String, fs: List<Finding>) = FileFindings(
        path = path, name = name, findingCount = fs.size,
        high = fs.count { it.confidence == Confidence.HIGH },
        medium = fs.count { it.confidence == Confidence.MEDIUM },
        low = fs.count { it.confidence == Confidence.LOW },
        incomplete = false, error = "", findings = fs,
    )

    /** Append helper with sequential synthetic id/date so tests stay deterministic. */
    private fun List<ScanRecord>.record(
        seq: Int,
        folderPath: String = "/tree/a",
        folderName: String = "a",
        findings: Map<String, FileFindings>,
    ): List<ScanRecord> = InsightsMath.appended(
        this, id = "rec-$seq", dateMillis = 1_000L + seq,
        folderPath = folderPath, folderName = folderName,
        totalFiles = findings.size, findingsByPath = findings,
    )

    @Test
    fun firstScanCountsAllFindingsAsNew() {
        val f = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1), finding("SSN", Confidence.HIGH, 2),
        )))
        val records = emptyList<ScanRecord>().record(1, findings = f)
        assertEquals(1, records.size)
        assertEquals(2, records.last().totalFindings)
        assertEquals("all findings are new on the first scan", 2, records.last().newFindingsCount)
        assertEquals(1, records.last().highCount)
        assertEquals(1, records.last().mediumCount)
    }

    @Test
    fun rescanOfSameFolderSurfacesOnlyNewFindings() {
        val first = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        // Same EMAIL (same signature) + one NEW SSN on a new line.
        val second = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
            finding("SSN", Confidence.HIGH, 9),
        )))
        var records = emptyList<ScanRecord>().record(1, findings = first)
        records = records.record(2, findings = second)
        assertEquals("only the SSN is genuinely new", 1, records.last().newFindingsCount)
        // Cumulative unique across both scans = EMAIL + SSN = 2.
        assertEquals(2, InsightsMath.totalUniqueFindings(records))
    }

    @Test
    fun identicalRescanSurfacesZeroNew() {
        val f = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        var records = emptyList<ScanRecord>().record(1, findings = f)
        records = records.record(2, findings = f)
        assertEquals(0, records.last().newFindingsCount)
        assertEquals(1, InsightsMath.totalUniqueFindings(records))
    }

    @Test
    fun sameSignatureInDifferentFolderIsNew() {
        val f = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        // Different folder, different filePath → distinct signature → new.
        val g = mapOf("/tree/b/y.txt" to fileFindings("/tree/b/y.txt", "y.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        var records = emptyList<ScanRecord>().record(1, folderPath = "/tree/a", folderName = "a", findings = f)
        records = records.record(2, folderPath = "/tree/b", folderName = "b", findings = g)
        assertEquals(1, records.last().newFindingsCount)
        assertEquals(2, InsightsMath.foldersScanned(records))
        assertEquals(2, InsightsMath.totalUniqueFindings(records))
    }

    @Test
    fun statsAcrossScans() {
        val f1 = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        val f2 = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1), finding("SSN", Confidence.HIGH, 2),
        )))
        var records = emptyList<ScanRecord>().record(1, findings = f1)
        records = records.record(2, findings = f2)
        assertEquals(2, InsightsMath.totalScans(records))
        assertEquals(1, InsightsMath.lastScanNewFindings(records))
        // All-Time Breakdown by Type: EMAIL x1, SSN x1 (unique across scans).
        val byType = InsightsMath.uniqueFindings(records, BreakdownDimension.TYPE).toMap()
        assertEquals(1, byType["EMAIL"])
        assertEquals(1, byType["SSN"])
    }

    @Test
    fun trendLineIsActiveFindingsRisesAndFalls() {
        // Scan A dirty (2 findings) → active 2; rescan A cleaner (1 finding) → active 1.
        val dirty = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1), finding("SSN", Confidence.HIGH, 2),
        )))
        val cleaner = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        var records = emptyList<ScanRecord>().record(1, findings = dirty)
        records = records.record(2, findings = cleaner)
        val trend = InsightsMath.trendData(records)
        // Active line falls 2 → 1 (the honest signal), unlike a cumulative line.
        assertEquals(listOf(2, 1), trend.map { it.active })
        // New-per-scan: 2 first seen, then 0 (nothing new the second scan).
        assertEquals(listOf(2, 0), trend.map { it.newCount })
        // Live active total = latest scan of the one location = 1.
        assertEquals(1, InsightsMath.activeFindings(records))
    }

    @Test
    fun activeFindingsSumsLatestPerLocation() {
        val a = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        val b = mapOf("/tree/b/y.txt" to fileFindings("/tree/b/y.txt", "y.txt", listOf(
            finding("SSN", Confidence.HIGH, 1), finding("PHONE", Confidence.LOW, 2),
        )))
        var records = emptyList<ScanRecord>().record(1, folderPath = "/tree/a", folderName = "a", findings = a)
        records = records.record(2, folderPath = "/tree/b", folderName = "b", findings = b)
        // Active = latest of a (1) + latest of b (2) = 3.
        assertEquals(3, InsightsMath.activeFindings(records))
    }

    @Test
    fun breakdownByRiskOrdersHighToLow() {
        val f = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("SSN", Confidence.HIGH, 1), finding("CREDIT_CARD", Confidence.HIGH, 2),
            finding("EMAIL", Confidence.MEDIUM, 3), finding("PHONE", Confidence.LOW, 4),
        )))
        val records = emptyList<ScanRecord>().record(1, findings = f)
        val byRisk = InsightsMath.uniqueFindings(records, BreakdownDimension.RISK)
        assertEquals(listOf("High" to 2, "Medium" to 1, "Low" to 1), byRisk)
    }

    @Test
    fun breakdownByLocationDedupsPerFolder() {
        val a = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        val b = mapOf("/tree/b/y.txt" to fileFindings("/tree/b/y.txt", "y.txt", listOf(
            finding("SSN", Confidence.HIGH, 1), finding("PHONE", Confidence.LOW, 2),
        )))
        var records = emptyList<ScanRecord>().record(1, folderPath = "/tree/a", folderName = "Alpha", findings = a)
        records = records.record(2, folderPath = "/tree/b", folderName = "Beta", findings = b)
        val byLoc = InsightsMath.uniqueFindings(records, BreakdownDimension.LOCATION).toMap()
        assertEquals(1, byLoc["Alpha"])
        assertEquals(2, byLoc["Beta"])
    }

    @Test
    fun confidenceWobbleIsNotCountedAsNew() {
        // Same finding, different confidence band on rescan → NOT new (identity
        // excludes confidence).
        val hi = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("SSN", Confidence.HIGH, 1),
        )))
        val lo = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("SSN", Confidence.LOW, 1),
        )))
        var records = emptyList<ScanRecord>().record(1, findings = hi)
        records = records.record(2, findings = lo)
        assertEquals(0, records.last().newFindingsCount)
        assertEquals(1, InsightsMath.totalUniqueFindings(records))
    }

    @Test
    fun groupedHistoryFlatCapsAndSingleSection() {
        var records = emptyList<ScanRecord>()
        for (i in 0 until InsightsMath.FLAT_HISTORY_CAP + 10) {
            val f = mapOf("/tree/$i/x.txt" to fileFindings("/tree/$i/x.txt", "x.txt", listOf(
                finding("EMAIL", Confidence.MEDIUM, 1),
            )))
            records = records.record(i, folderPath = "/tree/$i", folderName = "f$i", findings = f)
        }
        val groups = InsightsMath.groupedHistory(records, HistoryGrouping.FLAT, 0, 10_000L)
        assertEquals(1, groups.size)
        assertEquals(InsightsMath.FLAT_HISTORY_CAP, groups.first().records.size)
        // Newest first.
        assertTrue(groups.first().records[0].dateMillis >= groups.first().records[1].dateMillis)
    }

    @Test
    fun groupedHistoryByWeekBuckets() {
        // Two scans this week, one ~2 weeks ago (offset 0 = UTC; day = 86_400_000ms).
        val now = 100L * 86_400_000L
        fun at(day: Long) = InsightsMath.appended(
            emptyList(), "r$day", day * 86_400_000L, "/t/$day", "f$day", 1,
            mapOf("/t/$day/x" to fileFindings("/t/$day/x", "x", listOf(finding("EMAIL", Confidence.LOW, 1)))),
        ).first()
        val records = listOf(at(100), at(99), at(85))
        val groups = InsightsMath.groupedHistory(records, HistoryGrouping.WEEK, 0, now)
        assertEquals("This week", groups.first().title)
        assertEquals(2, groups.first().records.size)
        assertTrue(groups.any { it.records.size == 1 })  // the older one in its own bucket
    }

    @Test
    fun capsAtMaxRecordsOldestFirst() {
        var records = emptyList<ScanRecord>()
        for (i in 0 until InsightsMath.MAX_RECORDS + 5) {
            val f = mapOf("/tree/$i/x.txt" to fileFindings("/tree/$i/x.txt", "x.txt", listOf(
                finding("EMAIL", Confidence.MEDIUM, 1),
            )))
            records = records.record(i, folderPath = "/tree/$i", folderName = "f$i", findings = f)
        }
        assertEquals(InsightsMath.MAX_RECORDS, records.size)
        // Oldest five dropped.
        assertEquals("rec-5", records.first().id)
        assertEquals("rec-${InsightsMath.MAX_RECORDS + 4}", records.last().id)
    }

    @Test
    fun decodePreConfidenceRecordDefaultsToLow() {
        // A record written before `confidence` was stored (no confidence field on
        // its findings) must decode with confidence LOW, not fail the whole load.
        val legacy = """[{"id":"old","dateMillis":5,"folderPath":"/t","folderName":"t",
            "totalFiles":1,"totalFindings":1,"highCount":0,"mediumCount":0,"lowCount":1,
            "newFindingsCount":1,"findings":[{"filePath":"/t/x","validator":"ssn",
            "type":"SSN","line":1,"masked":"•••"}]}]""".trimIndent()
        val decoded = InsightsJson.decode(legacy)
        assertEquals(1, decoded.size)
        assertEquals(Confidence.LOW, decoded.first().findings.first().confidence)
    }

    @Test
    fun decodeSkipsOneBadRecordKeepsRest() {
        // Non-destructive load: a malformed record is dropped, the good one survives.
        val f = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        val good = InsightsJson.encode(emptyList<ScanRecord>().record(1, findings = f))
        // Splice a garbage object into the array.
        val spliced = good.replaceFirst("[", "[{\"totally\":\"broken\"},")
        val decoded = InsightsJson.decode(spliced)
        // The broken object decodes to a record with empty fields rather than
        // aborting the load; the real record is preserved.
        assertTrue(decoded.any { it.id == "rec-1" })
    }

    @Test
    fun jsonRoundTripPreservesRecords() {
        val f = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1, masked = "•••@•••"),
            finding("SSN", Confidence.HIGH, 2, masked = "•••-••-••••"),
        )))
        val records = emptyList<ScanRecord>().record(7, findings = f)
        val decoded = InsightsJson.decode(InsightsJson.encode(records))
        assertEquals(records, decoded)
    }

    @Test
    fun decodeOfGarbageIsEmpty() {
        assertTrue(InsightsJson.decode("not json").isEmpty())
        assertTrue(InsightsJson.decode("").isEmpty())
    }

    @Test
    fun recordIdsAreStableAcrossEncode() {
        val f = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
        )))
        val records = emptyList<ScanRecord>().record(1, findings = f)
        val decoded = InsightsJson.decode(InsightsJson.encode(records))
        assertEquals(records.first().id, decoded.first().id)
        // sanity: two different seqs produce different ids in these fixtures
        val other = emptyList<ScanRecord>().record(2, findings = f)
        assertNotEquals(records.first().id, other.first().id)
    }

    // MARK: - Trend-chart Y-axis ticks

    @Test
    fun axisTicksStartAtZeroAndCoverTheMax() {
        for (max in 1..97) {
            val ticks = InsightsMath.axisTicks(max)
            assertEquals("first tick is 0 (max=$max)", 0, ticks.first())
            assertTrue("top tick covers the data (max=$max)", ticks.last() >= max)
        }
    }

    @Test
    fun axisTicksAreEvenlySpacedAndAscending() {
        for (max in 1..97) {
            val ticks = InsightsMath.axisTicks(max)
            assertTrue("need at least two ticks (max=$max)", ticks.size >= 2)
            val step = ticks[1] - ticks[0]
            assertTrue("step is positive (max=$max)", step > 0)
            for (i in 1 until ticks.size) {
                assertEquals("uniform step (max=$max)", step, ticks[i] - ticks[i - 1])
            }
        }
    }

    @Test
    fun axisTicksRoundToNiceCeilings() {
        // The top gridline rounds a raw max up to a clean 1/2/5×10ⁿ multiple.
        assertEquals(4, InsightsMath.axisTicks(4).last())    // step 1 → 4 (exact)
        assertEquals(8, InsightsMath.axisTicks(7).last())    // step 2 → 8
        assertEquals(15, InsightsMath.axisTicks(13).last())  // step 5 → 15
        assertEquals(60, InsightsMath.axisTicks(42).last())  // step 20 → 60
    }

    @Test
    fun axisTicksNeverEmptyForDegenerateMax() {
        // A flat/zero trend still needs a drawable axis; the helper floors max at 1.
        val ticks = InsightsMath.axisTicks(0)
        assertEquals(0, ticks.first())
        assertTrue(ticks.last() >= 1)
        assertTrue(ticks.size >= 2)
    }

    // MARK: - Home-screen widget snapshot

    @Test
    fun widgetSnapshotEmptyWhenNothingScanned() {
        val s = InsightsMath.widgetSnapshot(emptyList())
        assertEquals(0, s.totalFindings)
        assertEquals(0, s.locationCount)
        assertEquals(false, s.hasScanned)
        assertEquals(null, s.lastScanMillis)
        assertTrue(s.topTypes.isEmpty())
    }

    @Test
    fun widgetSnapshotAggregatesActiveExposureAcrossLocations() {
        val a = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1), finding("SSN", Confidence.HIGH, 2),
        )))
        val b = mapOf("/tree/b/y.txt" to fileFindings("/tree/b/y.txt", "y.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 3),
        )))
        var records = emptyList<ScanRecord>().record(1, folderPath = "/tree/a", folderName = "a", findings = a)
        records = records.record(2, folderPath = "/tree/b", folderName = "b", findings = b)
        val s = InsightsMath.widgetSnapshot(records)
        // Widget total == active findings (latest scan per location), so the widget,
        // Home Overall card, and Insights tile always agree.
        assertEquals(InsightsMath.activeFindings(records), s.totalFindings)
        assertEquals(3, s.totalFindings)          // 2 in a + 1 in b
        assertEquals(1, s.high)
        assertEquals(2, s.medium)
        assertEquals(2, s.locationCount)
        assertEquals(true, s.hasScanned)
        assertEquals(records.last().dateMillis, s.lastScanMillis)
    }

    @Test
    fun widgetSnapshotUsesTheLatestScanPerLocationNotAllHistory() {
        // Rescanning a location REPLACES its contribution (active exposure falls).
        val dirty = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1), finding("SSN", Confidence.HIGH, 2),
        )))
        val cleaned = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", emptyList()))
        var records = emptyList<ScanRecord>().record(1, folderPath = "/tree/a", folderName = "a", findings = dirty)
        records = records.record(2, folderPath = "/tree/a", folderName = "a", findings = cleaned)
        val s = InsightsMath.widgetSnapshot(records)
        assertEquals("latest (clean) scan wins → zero active", 0, s.totalFindings)
        assertEquals(0, s.high)
        assertEquals(1, s.locationCount)
        assertEquals(true, s.hasScanned)          // history isn't empty
        assertTrue(s.topTypes.isEmpty())
    }

    @Test
    fun widgetSnapshotTopTypesAreCountedAndOrderedHighestFirst() {
        val f = mapOf("/tree/a/x.txt" to fileFindings("/tree/a/x.txt", "x.txt", listOf(
            finding("EMAIL", Confidence.MEDIUM, 1),
            finding("EMAIL", Confidence.MEDIUM, 2),
            finding("EMAIL", Confidence.MEDIUM, 3),
            finding("SSN", Confidence.HIGH, 4),
            finding("SSN", Confidence.HIGH, 5),
            finding("CREDIT_CARD", Confidence.HIGH, 6),
        )))
        val records = emptyList<ScanRecord>().record(1, findings = f)
        val top = InsightsMath.widgetSnapshot(records, topLimit = 2).topTypes
        assertEquals(2, top.size)                 // capped at the limit
        assertEquals("EMAIL", top[0].type)        // 3 occurrences → first
        assertEquals(3, top[0].count)
        assertEquals("SSN", top[1].type)          // 2 occurrences → second
        assertEquals(2, top[1].count)
    }

    // --- Same-shape collapse (the All-Time-below-Active bug) ---

    @Test
    fun sameShapeValuesOnOneLineEachGetTheirOwnSignature() {
        // THE BUG: `masked` erases a value's characters, so three DIFFERENT SSNs on one
        // line all render as "•••-••-••••". Keyed only on (file, validator, type, line,
        // masked) they collapsed into ONE signature — so a scan of 3 findings persisted
        // 1, and All-Time Total (distinct signatures) fell BELOW Active Findings (raw
        // totals). Reproduced against a real 6-file scan: 128 findings → 87 signatures,
        // displayed as 131 active vs 90 all-time.
        val three = listOf(
            finding("SSN", Confidence.HIGH, line = 5, masked = "•••-••-••••"),
            finding("SSN", Confidence.HIGH, line = 5, masked = "•••-••-••••"),
            finding("SSN", Confidence.HIGH, line = 5, masked = "•••-••-••••"),
        )
        val recs = emptyList<ScanRecord>()
            .record(1, findings = mapOf("/tree/a/roster.tsv" to fileFindings("/tree/a/roster.tsv", "roster.tsv", three)))
        val rec = recs.last()

        assertEquals("the raw per-scan total is every finding", 3, rec.totalFindings)
        assertEquals("each occurrence is now its own signature", 3, rec.findings.size)
        assertEquals(
            "the two counts must reconcile — that is what made the tiles contradict",
            rec.totalFindings, rec.findings.size,
        )
        // The occurrence indices are 0,1,2 — the only thing distinguishing them.
        assertEquals(listOf(0, 1, 2), rec.findings.map { it.signature.occurrence }.sorted())
    }

    @Test
    fun allTimeTotalIsNeverLessThanActiveFindings() {
        // The invariant that would have caught this class of bug on sight: an all-time
        // count cannot be smaller than the count of what is currently active, since
        // active findings are a subset of everything ever seen.
        var recs = emptyList<ScanRecord>()
        val dupes = listOf(
            finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••"),
            finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••"),
            finding("CREDIT_CARD", Confidence.MEDIUM, line = 1, masked = "••••-••••-••••-••••"),
            finding("CREDIT_CARD", Confidence.MEDIUM, line = 1, masked = "••••-••••-••••-••••"),
        )
        recs = recs.record(1, folderPath = "/tree/a", folderName = "a",
            findings = mapOf("/tree/a/f.txt" to fileFindings("/tree/a/f.txt", "f.txt", dupes)))
        recs = recs.record(2, folderPath = "/tree/b", folderName = "b",
            findings = mapOf("/tree/b/g.txt" to fileFindings("/tree/b/g.txt", "g.txt", dupes)))

        val active = InsightsMath.activeFindings(recs)
        val allTime = InsightsMath.totalUniqueFindings(recs)
        assertEquals("two locations x 4 findings", 8, active)
        assertTrue(
            "all-time ($allTime) must be >= active ($active)",
            allTime >= active,
        )
    }

    @Test
    fun aNewValueOnAnAlreadyFlaggedLineCountsAsNew() {
        // The second symptom of the same root cause, found independently on iOS
        // (InsightsDeltaTests.swift pinned it there as an open defect): a genuinely new
        // SSN appended to a line that already held one produced a delta of ZERO,
        // because the set difference ran over collapsed signatures. The reminder and
        // the trend's "new per scan" bar both stayed flat while exposure actually grew.
        val two = listOf(
            finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••"),
            finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••"),
        )
        val three = two + finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••")
        var recs = emptyList<ScanRecord>()
            .record(1, findings = mapOf("/tree/a/r.tsv" to fileFindings("/tree/a/r.tsv", "r.tsv", two)))
        recs = recs.record(2, findings = mapOf("/tree/a/r.tsv" to fileFindings("/tree/a/r.tsv", "r.tsv", three)))

        assertEquals("raw total rose 2 -> 3", 3, recs.last().totalFindings)
        assertEquals(
            "the third value on the same line must register as ONE new finding",
            1, recs.last().newFindingsCount,
        )
    }

    @Test
    fun rescanningUnchangedContentReportsNothingNew() {
        // The other half of the contract, and why the occurrence index is scoped to the
        // same-shape GROUP rather than reusing Finding.ordinal (a whole-FILE index):
        // deleting one finding shifts every later ordinal, so a set difference would
        // report untouched findings as new. Grouped occurrences are stable under edits
        // elsewhere in the file.
        val fs = listOf(
            finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••"),
            finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••"),
            finding("EMAIL", Confidence.LOW, line = 9, masked = "•••@•••"),
        )
        var recs = emptyList<ScanRecord>()
            .record(1, findings = mapOf("/tree/a/f.txt" to fileFindings("/tree/a/f.txt", "f.txt", fs)))
        recs = recs.record(2, findings = mapOf("/tree/a/f.txt" to fileFindings("/tree/a/f.txt", "f.txt", fs)))
        assertEquals("an identical re-scan introduces nothing new", 0, recs.last().newFindingsCount)

        // Drop the FIRST line-1 SSN. The surviving line-9 EMAIL is untouched, so it must
        // not be reported as new even though its file-wide position shifted.
        val fewer = listOf(fs[1], fs[2])
        recs = recs.record(3, findings = mapOf("/tree/a/f.txt" to fileFindings("/tree/a/f.txt", "f.txt", fewer)))
        assertEquals(
            "removing an earlier finding must not make later ones look new",
            0, recs.last().newFindingsCount,
        )
    }

    @Test
    fun preOccurrenceRecordsDecodeWithoutInventingNewFindings() {
        // MIGRATION. History written before `occurrence` has no such field; it must
        // decode as 0 — precisely the identity it was persisted with — so old findings
        // are neither lost nor re-counted as new. Without this, the first scan after
        // upgrading would report every existing finding as brand new.
        val legacy = """
            [{"id":"old-1","dateMillis":1000,"folderPath":"/tree/a","folderName":"a",
              "totalFiles":1,"totalFindings":2,"highCount":2,"mediumCount":0,"lowCount":0,
              "newFindingsCount":2,
              "findings":[
                {"filePath":"/tree/a/f.txt","validator":"ssn","type":"SSN","line":1,
                 "masked":"•••-••-••••","confidence":"HIGH"}
              ]}]
        """.trimIndent()
        val decoded = InsightsJson.decode(legacy)
        assertEquals(1, decoded.size)
        assertEquals("the missing field defaults to occurrence 0",
            0, decoded.first().findings.first().signature.occurrence)

        // Re-scanning that same single finding must NOT look new: the fresh signature
        // is occurrence 0, matching what the legacy record decoded to.
        val same = listOf(finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••"))
        val next = decoded.record(2, folderPath = "/tree/a", folderName = "a",
            findings = mapOf("/tree/a/f.txt" to fileFindings("/tree/a/f.txt", "f.txt", same)))
        assertEquals(
            "a legacy finding re-scanned unchanged must not be reported as new",
            0, next.last().newFindingsCount,
        )
    }

    @Test
    fun occurrenceSurvivesTheJsonRoundTrip() {
        val fs = listOf(
            finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••"),
            finding("SSN", Confidence.HIGH, line = 1, masked = "•••-••-••••"),
        )
        val recs = emptyList<ScanRecord>()
            .record(1, findings = mapOf("/tree/a/f.txt" to fileFindings("/tree/a/f.txt", "f.txt", fs)))
        val round = InsightsJson.decode(InsightsJson.encode(recs))
        assertEquals(
            "both occurrences must survive encode+decode",
            listOf(0, 1), round.first().findings.map { it.signature.occurrence }.sorted(),
        )
    }
}
