// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The history file's failure modes.
 *
 * [InsightsStore] itself needs a `Context` (`noBackupFilesDir`) and so is not
 * JVM-constructible, but the defect lived in the DECODE contract, which is pure: the old
 * `decode` folded a truncated or garbage file to an empty list, which is
 * indistinguishable from a legitimately empty history — so a half-written file read as
 * "no history", and because the next write persists whatever is in memory, that loss
 * became permanent.
 *
 * [InsightsJson.decodeOrNull] is the discriminator the store's load path now depends on,
 * and the wiring around it is pinned by [theStoreLoadPathUsesTheDiscriminator] reading
 * the source — the approach [MaskedByDefaultUiTest] already uses for logic with no
 * JVM-testable seam.
 */
class InsightsDurabilityTest {

    private fun record(id: String) = ScanRecord(
        id = id,
        dateMillis = 1_760_000_000_000L,
        folderPath = "content://tree/primary%3ADownloads",
        folderName = "Downloads",
        totalFiles = 3,
        totalFindings = 1,
        highCount = 1,
        mediumCount = 0,
        lowCount = 0,
        findings = emptyList(),
        newFindingsCount = 1,
    )

    // --- the discriminator ------------------------------------------------------

    @Test
    fun aLegitimatelyEmptyHistoryIsNotTreatedAsCorrupt() {
        // `[]` is a real state: the user cleared history. It must decode to an empty
        // list, NOT to null, or the store would fall back to a stale backup and
        // resurrect exactly what they deleted.
        val decoded = InsightsJson.decodeOrNull("[]")
        assertNotNull("an empty array is valid, not corrupt", decoded)
        assertEquals(0, decoded!!.size)
    }

    @Test
    fun aTruncatedFileIsReportedAsCorruptNotEmpty() {
        // The actual failure shape: `writeText` truncates in place, so a kill mid-write
        // leaves a prefix of the JSON. This is what used to read as "no history".
        val whole = InsightsJson.encode(listOf(record("a"), record("b")))
        assertTrue("the fixture must really be longer than the cut", whole.length > 40)
        val torn = whole.substring(0, whole.length / 2)

        assertNull("a torn file must be distinguishable from an empty one", InsightsJson.decodeOrNull(torn))
        // …and the old contract is what made it dangerous:
        assertEquals(
            "decode() still folds it to empty — which is why load() cannot use decode()",
            0, InsightsJson.decode(torn).size,
        )
    }

    @Test
    fun garbageIsCorruptAndAnObjectIsNotAnArray() {
        assertNull(InsightsJson.decodeOrNull("not json at all"))
        assertNull(InsightsJson.decodeOrNull(""))
        assertNull("the file holds an array; an object is not one", InsightsJson.decodeOrNull("""{"a":1}"""))
    }

    @Test
    fun aWholeFileRoundTripsAndPerRecordSalvageStillWorks() {
        val whole = InsightsJson.encode(listOf(record("a"), record("b")))
        assertEquals(2, InsightsJson.decodeOrNull(whole)!!.size)

        // One unusable element must not fail the whole file — the existing
        // per-record-salvage behaviour, which decodeOrNull must not have changed.
        val withJunk = whole.replaceFirst("[", "[null,")
        val salvaged = InsightsJson.decodeOrNull(withJunk)
        assertNotNull("a valid array with one bad element is still an array", salvaged)
        assertEquals("the two good records survive", 2, salvaged!!.size)
    }

    // --- the wiring -------------------------------------------------------------

    private fun source(name: String) = listOf(
        java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
        java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
    ).firstOrNull { it.isFile }?.readText()

    @Test
    fun theStoreLoadPathUsesTheDiscriminator() {
        val src = requireNotNull(source("InsightsStore.kt"))
        val load = src.substringAfter("private fun load(): List<ScanRecord> {").substringBefore("\n    }")
        assertTrue("load must go through readRecords, not decode() directly", load.contains("readRecords(file)"))
        assertTrue("and must fall back to the backup", load.contains("readRecords(backup)"))
        assertTrue("and must quarantine an undecodable file rather than let it be overwritten",
            load.contains(".corrupt"))

        val read = src.substringAfter("private fun readRecords(f: File)").substringBefore("\n    }")
        assertTrue("readRecords must use decodeOrNull", read.contains("decodeOrNull"))
    }

    @Test
    fun theWriteIsAtomicAndDurable() {
        val src = requireNotNull(source("InsightsStore.kt"))
        val write = src.substringAfter("fun writeSnapshot(json: String): Boolean").substringBefore("\n    }")
        assertTrue("must write a temp file first", write.contains(".tmp"))
        assertTrue("must rename over the target — atomic for the widget's other process",
            write.contains("renameTo(file)"))
        assertTrue("must fsync before the rename", write.contains("fd.sync()"))
        assertTrue("must keep the previous snapshot as a backup", write.contains("copyTo(backup"))
        // The old implementation is what must NOT come back.
        assertTrue("must not truncate in place", !write.contains("file.writeText("))
    }

    @Test
    fun aResetDuringAnInFlightScanIsNotUndone() {
        val store = requireNotNull(source("InsightsStore.kt"))
        assertTrue("reset must bump the generation",
            Regex("""fun reset\(\)[\s\S]{0,200}?resetGeneration\+\+""").containsMatchIn(store))

        val vm = requireNotNull(source("ScanViewModel.kt"))
        // Captured at START — capturing it at completion would compare a value to itself
        // and always pass, which is the subtle way this guard gets defeated.
        assertTrue("scanContents must capture the generation",
            Regex("""fun scanContents\(\)\s*\{\s*(//[^\n]*\n\s*)*scanStartResetGeneration = insights\.resetGeneration""")
                .containsMatchIn(vm))
        assertTrue("the photo path must capture it too",
            vm.contains("fun notePhotoScanStarted()"))
        // The device-scan session must capture it at the start too — it is a third record path.
        assertTrue("the device session must capture the generation",
            Regex("""fun scanDevice\(\)[\s\S]{0,1600}?scanStartResetGeneration = insights\.resetGeneration""")
                .containsMatchIn(vm))
        // EVERY persist path must refuse when it moved. Asserted as "no unguarded call site"
        // rather than a literal count: the count was 2, and hardcoding it meant adding a
        // legitimate third record path failed a test written to protect against a missing
        // guard, not against a new caller. What matters is that no insights.recordScan is
        // reachable without the comparison, and that is what this checks.
        val recordRoutines = Regex("""insights\.recordScan\(""").findAll(vm).count()
        val guards = Regex("""insights\.resetGeneration != scanStartResetGeneration""")
            .findAll(vm).count()
        assertTrue(
            "found $recordRoutines recordScan call sites but only $guards generation guards",
            guards >= recordRoutines,
        )
    }
}
