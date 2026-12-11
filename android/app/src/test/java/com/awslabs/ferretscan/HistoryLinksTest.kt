// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pins the way back from history to a file: what a record keeps about its photos, how
 * Scan Detail groups and narrows its locations, how a device-scan path maps to the same
 * file scanned on its own, and the widget's route tokens.
 */
class HistoryLinksTest {

    private fun sf(path: String, c: Confidence, line: Int = 1) = SignedFinding(
        FindingSignature(filePath = path, validator = "SSN", type = "SSN", line = line, masked = "•••"), c)

    private fun record(findings: List<SignedFinding>, refs: Map<String, PhotoRef> = emptyMap()) = ScanRecord(
        id = "r1", dateMillis = 1, folderPath = PhotoScanner.INSIGHTS_FOLDER_PATH, folderName = "Photos",
        totalFiles = 2, totalFindings = findings.size, highCount = 0, mediumCount = 0, lowCount = 0,
        findings = findings, newFindingsCount = 0, photoRefs = refs,
    )

    // MARK: photo refs in the record

    @Test
    fun photoRefsRoundTripThroughTheHistoryFile() {
        val refs = mapOf(
            "photo:aaaa" to PhotoRef("content://media/external/images/media/41", "IMG_2041.jpg"),
            "photo:bbbb" to PhotoRef("content://media/picker/0/1/media/7", null),
        )
        val back = InsightsJson.decode(InsightsJson.encode(listOf(record(emptyList(), refs)))).single()
        assertEquals(refs, back.photoRefs)
    }

    @Test
    fun aRecordFromBeforePhotoRefsStillLoads() {
        val old = """[{"id":"r0","dateMillis":5,"folderPath":"photos://scan","folderName":"Photos",
            "totalFiles":1,"totalFindings":0,"highCount":0,"mediumCount":0,"lowCount":0,
            "newFindingsCount":0,"findings":[]}]"""
        val r = InsightsJson.decode(old).single()
        assertEquals("r0", r.id)
        assertTrue(r.photoRefs.isEmpty())
    }

    @Test
    fun aRefWithoutAContentUriIsDroppedNotGuessed() {
        val json = """[{"id":"r0","dateMillis":5,"folderPath":"photos://scan","folderName":"Photos",
            "totalFiles":1,"totalFindings":0,"highCount":0,"mediumCount":0,"lowCount":0,
            "newFindingsCount":0,"findings":[],
            "photoRefs":{"photo:a":{"uri":"file:///sdcard/x.jpg"},"photo:b":{"name":"y.jpg"},
                         "photo:c":{"uri":"content://media/external/images/media/3","name":""}}}]"""
        val refs = InsightsJson.decode(json).single().photoRefs
        assertEquals(setOf("photo:c"), refs.keys)
        assertNull(refs.getValue("photo:c").name)
    }

    @Test
    fun aSavedPhotoNameReplacesTheNumberInScanDetail() {
        val names = FindingSource.insightsNames(
            listOf("photo:aaaa", "photo:bbbb"),
            mapOf("photo:aaaa" to "IMG_2041.jpg", "photo:bbbb" to null),
        )
        assertEquals("IMG_2041.jpg", names["photo:aaaa"])
        assertEquals("Photo 2", names["photo:bbbb"])
    }

    // MARK: Scan Detail locations

    @Test
    fun locationsAreNarrowedToTheReportedBandsSoTheyAddUpToTheTotal() {
        val findings = listOf(sf("/a", Confidence.HIGH), sf("/a", Confidence.LOW, 2), sf("/b", Confidence.LOW))
        val g = HistoryLocations.group(findings, FindingSensitivity.HIGH_ONLY)
        assertEquals(setOf("/a"), g.keys)
        assertEquals(1, g.getValue("/a").size)
    }

    @Test
    fun tappingABandShowsOnlyThatBand() {
        val findings = listOf(sf("/a", Confidence.HIGH), sf("/a", Confidence.MEDIUM, 2), sf("/b", Confidence.MEDIUM))
        val g = HistoryLocations.group(findings, FindingSensitivity.EVERYTHING, Confidence.MEDIUM)
        assertEquals(listOf("/a", "/b"), g.keys.toList())
        assertTrue(g.values.flatten().all { it.confidence == Confidence.MEDIUM })
    }

    // MARK: device-scan layout

    @Test
    fun aDeviceScanPathAndASingleFolderPathNameTheSameFile() {
        val root = File("/data/x/no_backup/scan-import")
        val single = "/data/x/no_backup/scan-import/Taxes/w2.pdf"
        val device = SafImporter.deviceTreePath(root, single, "tree-abc")
        assertEquals("/data/x/no_backup/scan-import/tree-abc/Taxes/w2.pdf", device)
        assertEquals(single, SafImporter.singleTreePath(root, device, "tree-abc"))
        // A path outside the mirror is left alone.
        assertEquals("/storage/emulated/0/a.txt", SafImporter.deviceTreePath(root, "/storage/emulated/0/a.txt", "t"))
    }

    // MARK: widget routes

    @Test
    fun theWidgetsRouteTokensAreAllowlistedAndCarryOnlyABand() {
        for (r in listOf(AppShortcuts.ROUTE_LATEST_SCAN, AppShortcuts.ROUTE_LATEST_HIGH, AppShortcuts.ROUTE_LATEST_MEDIUM)) {
            assertEquals(r, AppShortcuts.sanitizeRoute(r))
        }
        assertNull(AppShortcuts.sanitizeRoute("latest_scan:LOW"))
        assertNull(AppShortcuts.sanitizeRoute("insights/some-record-id"))
        assertNull(AppShortcuts.bandOf(AppShortcuts.ROUTE_LATEST_SCAN))
        assertEquals(Confidence.HIGH, AppShortcuts.bandOf(AppShortcuts.ROUTE_LATEST_HIGH))
        assertEquals(Confidence.MEDIUM, AppShortcuts.bandOf(AppShortcuts.ROUTE_LATEST_MEDIUM))
    }

    // MARK: a whole session in Scan Detail

    private fun loc(id: String, session: String, date: Long, vararg f: SignedFinding) = ScanRecord(
        id = id, dateMillis = date, folderPath = "/$id", folderName = id,
        totalFiles = 1, totalFindings = f.size,
        highCount = f.count { it.confidence == Confidence.HIGH },
        mediumCount = f.count { it.confidence == Confidence.MEDIUM },
        lowCount = f.count { it.confidence == Confidence.LOW },
        findings = f.toList(), newFindingsCount = 0, sessionId = session,
    )

    @Test
    fun theLatestScanDetailAddsUpToTheCardThatOpenedIt() {
        // The Home card and the widget read a session's totals; opening only its newest
        // record showed 6 Low under a card reading 14 High.
        val downloads = loc("Downloads", "s1", 1, sf("/d/a.pdf", Confidence.HIGH), sf("/d/b.txt", Confidence.LOW))
        val pictures = loc("Pictures", "s1", 2, sf("/p/c.jpg", Confidence.LOW))
        val older = loc("Old", "s0", 0, sf("/o/x.txt", Confidence.HIGH))
        val all = listOf(pictures, downloads, older)
        val session = HistoryLocations.sessionOf(all, pictures)
        assertEquals(listOf("Pictures", "Downloads"), session.map { it.id })
        val totals = HistoryLocations.totals(session, FindingSensitivity.EVERYTHING)
        assertEquals(HomeLandingData.Bands(1, 0, 2), totals)
        val listed = HistoryLocations.sections(session, FindingSensitivity.EVERYTHING).sumOf { it.count }
        assertEquals(totals.total, listed)
    }

    @Test
    fun sessionSectionsAreWorstFirstAndDropEmptyLocations() {
        val low = loc("Pictures", "s1", 2, sf("/p/c.jpg", Confidence.LOW))
        val high = loc("Downloads", "s1", 1, sf("/d/a.pdf", Confidence.HIGH))
        val empty = loc("Documents", "s1", 3)
        val sections = HistoryLocations.sections(listOf(low, high, empty), FindingSensitivity.EVERYTHING)
        assertEquals(listOf("Downloads", "Pictures"), sections.map { it.record.id })
        val highOnly = HistoryLocations.sections(listOf(low, high, empty), FindingSensitivity.EVERYTHING, Confidence.HIGH)
        assertEquals(listOf("Downloads"), highOnly.map { it.record.id })
    }

    @Test
    fun aRecordWithNoSessionIsItsOwnScan() {
        val a = loc("A", "", 1, sf("/a", Confidence.LOW))
        val b = loc("B", "", 2, sf("/b", Confidence.LOW))
        assertEquals(listOf("A"), HistoryLocations.sessionOf(listOf(a, b), a).map { it.id })
    }
}
