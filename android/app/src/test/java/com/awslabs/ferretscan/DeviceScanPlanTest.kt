// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What the Home device-scan button is allowed to say about itself.
 *
 * The card has one prominent button, which is the whole point of the iOS shape it mirrors — and
 * it is also how a security app most easily lies. "Scan My Device" over a scan that reads one
 * folder is the same class of defect as a clean verdict over files that were never opened, and
 * it is harder to notice because nothing on screen contradicts it.
 *
 * So every word the card renders is DERIVED from the sources the scan will actually read. There
 * is no second copy of the claim to drift: widening coverage widens the wording automatically,
 * and the label cannot become the device-wide one until the scan genuinely spans more than one
 * place. These tests are that property, not the strings.
 *
 * Pure by construction — `directPathFor` is injected precisely so `Environment` (a
 * non-functional stub under JVM tests) never loads.
 */
class DeviceScanPlanTest {

    private val allPresent: (QuickScanPreset) -> String? = { "/storage/emulated/0/${it.label}" }
    private val nonePresent: (QuickScanPreset) -> String? = { null }

    private fun plan(
        deepScan: Boolean,
        paths: (QuickScanPreset) -> String? = allPresent,
        remembered: String? = null,
        photos: Boolean = false,
        trees: List<RememberedFolder> = listOfNotNull(remembered?.let { folder(it) }),
    ) = DeviceScanPlanner.plan(
        deepScan, paths, trees, if (photos) PhotoAccess.FULL else PhotoAccess.NONE,
    )

    private fun folder(label: String, path: String? = null) =
        RememberedFolder("content://tree/$label", label, path)

    // --- the label can never outrun the scan ------------------------------------

    @Test
    fun theLabelMatchesHowManyPlacesTheScanReads() {
        // THE property, in both directions: the label must never claim more than `sources` holds,
        // and must not undersell either. With all-files access and three folders present the
        // session reads all three, so the device-wide claim is now earned.
        val all = plan(deepScan = true)
        assertEquals(3, all.sources.size)
        assertEquals("Scan My Device", all.buttonLabel)

        // One place present => named, never called "My Device".
        val one = plan(deepScan = true, paths = { if (it == QuickScanPreset.DOWNLOADS) "/d" else null })
        assertEquals(1, one.sources.size)
        assertEquals("Scan Downloads", one.buttonLabel)
        assertFalse(one.buttonLabel.contains("My Device"))
    }

    @Test
    fun coveringEverythingKnownLeavesNoGapButPhotos() {
        // The scan now spans all three folders, so the only thing left uncovered is the OCR
        // pass — and once that lands the card has nothing to disclose at all.
        val p = plan(deepScan = true)
        assertEquals("Covers Downloads, Camera and Pictures", p.coverageLine)
        assertEquals(listOf("text inside your photos"), p.notCovered)
        assertTrue(plan(deepScan = true, photos = true).isComplete)
    }

    @Test
    fun theDeviceWideLabelAppearsOnlyWhenTheScanReallySpansTheDevice() {
        // Constructed directly rather than through the planner: this asserts the LABEL RULE,
        // which is what the multi-source session will rely on. When the planner stops
        // truncating to one source, the label upgrades itself with no other change.
        val many = DeviceScanPlan(
            sources = listOf(
                DeviceScanSource("Downloads", "/d"),
                DeviceScanSource("Camera", "/c"),
                DeviceScanSource("Pictures", "/p"),
            ),
            notCovered = emptyList(),
        )
        assertEquals("Scan My Device", many.buttonLabel)
        assertEquals("Covers Downloads, Camera and Pictures", many.coverageLine)
        assertNull("nothing withheld means no gap line", many.gapLine)
        assertTrue(many.isComplete)
    }

    @Test
    fun noSourcesOffersSetupRatherThanAScanThatCannotRun() {
        // A prominent button that does nothing is worse than one that admits it needs setting
        // up — and the card routes this label to the folder picker, not to a scan.
        val p = plan(deepScan = false, remembered = null)
        assertFalse(p.hasAnySource)
        assertEquals("Choose what to scan", p.buttonLabel)
        assertNull("there is no coverage to claim", p.coverageLine)
    }

    // --- what it admits it is missing -------------------------------------------

    @Test
    fun everySourceItSkipsIsNamed() {
        val p = plan(deepScan = true)
        // The session now reads all three folders, so the only remaining gap is the OCR pass.
        // Named as "text inside your photos" rather than the whole library: with All-files
        // access the scan already reads those image FILES and extracts their metadata.
        assertTrue(p.notCovered.contains("text inside your photos"))
        assertEquals("Not included: text inside your photos", p.gapLine)
        assertFalse("a plan with gaps is not complete", p.isComplete)
    }

    @Test
    fun theGapCarriesOneActionableHintNotAReasonPerItem() {
        // An earlier spelling repeated the reason per entry and produced "Camera (scan it from
        // the tiles below), Pictures (scan it from the tiles below) and your photo library" —
        // accurate and unreadable. One list, one instruction.
        val p = plan(deepScan = true)
        assertEquals("Allow photo access in Settings to include your photos.", p.gapHint)
        p.notCovered.forEach {
            assertFalse("a gap name must not carry its own reason: $it", it.contains("("))
        }
    }

    @Test
    fun withoutAllFilesAccessTheUnreachableFoldersAreNamedWithWhatWouldChangeIt() {
        // Android 11+ refuses a SAF tree grant on the Downloads root, so without All-files
        // access there is NO door to it. Saying nothing would leave a user believing a device
        // scan covered their downloads; saying "not included" without the remedy leaves them
        // stuck.
        val p = plan(deepScan = false, remembered = "Documents")
        assertEquals(listOf("Documents"), p.sources.map { it.label })
        assertEquals("Scan Documents", p.buttonLabel)
        assertTrue(p.notCovered.containsAll(listOf("Downloads", "Camera", "Pictures")))
        assertEquals(
            "Turn on All-files access in Settings to include Downloads, Camera and Pictures.",
            p.gapHint,
        )
    }

    @Test
    fun aPresentFolderIsScannedAndAnAbsentOneIsNotClaimed() {
        // Mixed reality on a real device: DCIM missing on a fresh emulator, the other two there.
        val p = plan(deepScan = true, paths = { if (it == QuickScanPreset.CAMERA) null else "/x/${it.label}" })
        assertEquals(listOf("Downloads", "Pictures"), p.sources.map { it.label })
        assertEquals("Scan My Device", p.buttonLabel)
        assertTrue(p.notCovered.any { it == "Camera (not on this device)" })
    }

    @Test
    fun anAbsentFolderIsReportedAsAbsentNotAsAMissingPermission() {
        // A fresh emulator has no DCIM. Telling that user to grant something sends them to fix
        // a problem they do not have — the app would be blaming its own permissions for the
        // absence of a folder.
        val p = plan(deepScan = true, paths = { if (it == QuickScanPreset.DOWNLOADS) "/d" else null })
        assertEquals(listOf("Downloads"), p.sources.map { it.label })
        assertTrue(p.notCovered.any { it == "Camera (not on this device)" })
        assertTrue(p.notCovered.any { it == "Pictures (not on this device)" })
        assertFalse(
            "an absent folder must not be blamed on access",
            p.gapHint.orEmpty().contains("All-files"),
        )
    }

    @Test
    fun noFoldersAtAllWithAllFilesAccessStillOffersSetup() {
        // Grant held, nothing on the volume — the button must not claim a scan it cannot run.
        val p = plan(deepScan = true, paths = nonePresent)
        assertFalse(p.hasAnySource)
        assertEquals("Choose what to scan", p.buttonLabel)
    }

    @Test
    fun photosAreOnlyReportedAsAGapWhileTheyAreOne() {
        val without = plan(deepScan = true, photos = false)
        assertTrue(without.notCovered.contains("text inside your photos"))
        // When the photo-permission work lands, passing true removes the claim with no other
        // change — the card has no separate copy of it to update.
        val with = plan(deepScan = true, photos = true)
        assertFalse(with.notCovered.contains("text inside your photos"))
    }

    @Test
    fun theStorageHintWinsOverThePhotoHintBecauseItIsTheOneStepFix() {
        // Only one hint line, so it has to be the most useful one. Turning on All-files access
        // covers three folders at once; the photo route is a tile tap away either way.
        val p = plan(deepScan = false, remembered = "Docs", photos = false)
        assertTrue(p.gapHint!!.contains("All-files access"))
        // …and with storage sorted, the photo hint gets the line.
        assertEquals(
            "Allow photo access in Settings to include your photos.",
            plan(deepScan = true).gapHint,
        )
    }

    // --- the photo library as a source ------------------------------------------

    @Test
    fun photoAccessAloneIsEnoughForAOneTapScan() {
        // THE point of the change: one permission dialog, and a fresh install has something to
        // scan with no folder picking and no trip to the system Settings app.
        val p = plan(deepScan = false, photos = true)
        assertTrue(p.hasAnySource)
        assertEquals(listOf("Photos"), p.sources.map { it.label })
        assertTrue(p.sources.single().isPhotoLibrary)
        assertEquals("Scan Photos", p.buttonLabel)
        assertFalse(p.notCovered.contains("text inside your photos"))
    }

    @Test
    fun photosJoinTheFoldersAndComeLast() {
        // Folders first (fast, and their findings are files the user can act on), photos last
        // (an OCR pass over 200 images is minutes) — iOS's order.
        val p = plan(deepScan = true, photos = true)
        assertEquals(listOf("Downloads", "Camera", "Pictures", "Photos"), p.sources.map { it.label })
        assertEquals("Covers Downloads, Camera, Pictures and Photos", p.coverageLine)
        assertEquals("Scan My Device", p.buttonLabel)

        // A remembered folder plus photos is two places, so it earns the device-wide label.
        val tree = plan(deepScan = false, remembered = "Documents", photos = true)
        assertEquals(listOf("Documents", "Photos"), tree.sources.map { it.label })
        assertEquals("Scan My Device", tree.buttonLabel)
    }

    @Test
    fun aPartialGrantIsNamedAsTheSubsetItIs() {
        // Under "Select photos" MediaStore returns only the picked photos, silently. Calling the
        // source "Photos" would describe a library the scan never saw.
        val p = DeviceScanPlanner.plan(false, allPresent, emptyList(), PhotoAccess.SELECTED)
        assertEquals(listOf("Selected photos"), p.sources.map { it.label })
        assertEquals("Scan Selected photos", p.buttonLabel)
    }

    @Test
    fun thePhotoSourceIsNeverMistakenForAFolder() {
        // scanDevice splits sources into direct-path roots, remembered folders and the photo
        // library by their own fields. A photo source with a path would be walked as a folder;
        // one with a tree URI would be enumerated as a SAF tree.
        val photo = plan(deepScan = true, photos = true).sources.single { it.isPhotoLibrary }
        assertNull(photo.directPath)
        assertNull(photo.treeUri)
        val fn = source("ScanViewModel.kt")
            .substringAfter("fun scanDevice()").substringBefore("\n    }")
        assertTrue(fn.contains("plan.sources.filter { it.treeUri != null }"))
        assertTrue(
            "the scan must re-read photo access, not trust the card",
            fn.contains("photoAccess = PhotoLibraryAccess.current("),
        )
    }

    @Test
    fun thePhotoPassJoinsTheSessionRatherThanReplacingIt() {
        val vm = source("ScanViewModel.kt")
        val pass = vm.substringAfter("private suspend fun runPhotoPass(").substringBefore("\n    }")
        // "All photos" is stored as 0, which recentImages reads as "none".
        assertTrue(pass.contains("if (it <= 0) Int.MAX_VALUE"))
        // An unread photo is unknown, not clean, so it rides the partial-results channel.
        assertTrue(pass.contains("accessErrors = it.accessErrors +"))
        val device = vm.substringAfter("fun scanDevice()").substringBefore("private suspend fun runPhotoPass(")
        assertTrue("one session id for folders and photos",
            device.contains("recordDeviceScan(roots, session)") &&
                device.contains("recordPhotoPass(it, session)"))
        // The photo record lives under the same location the Photos screen uses, so the two
        // supersede each other, and keeps the read-something precondition.
        val record = vm.substringAfter("private fun recordPhotoPass(").substringBefore("\n    }")
        assertTrue(record.contains("folderPath = PhotoScanner.INSIGHTS_FOLDER_PATH"))
        assertTrue(record.contains("if (outcome.scanned <= 0) return"))
        assertTrue(record.contains("insights.resetGeneration != scanStartResetGeneration"))
        // And a folder's record must not swallow the merged photo rows.
        val folder = vm.substringAfter("private fun recordCompletedScan(").substringBefore("\n    }")
        assertTrue(folder.contains("filterKeys { !isPhotoPath(it) }"))
    }

    @Test
    fun photoTextIsDroppedWhenTheAppLeavesTheForeground() {
        // The OCR text is plaintext extracted from the user's photos; it gets the same lifetime
        // as a revealed value. The Photos screen does this in its own ON_STOP.
        val fn = source("ScanViewModel.kt")
            .substringAfter("fun onLeavingForeground()").substringBefore("\n    }")
        assertTrue(fn.contains("photoResults.clear()"))
        assertTrue(fn.contains("photoScanner.clearCache()"))
    }

    @Test
    fun rescanReRunsTheDeviceScanAndTheCardReadsTheRealFolder() {
        // Found on a device. scanContents() re-reads one folder, and a device session has none
        // (or more than one), so Rescan was a button that did nothing.
        val vm = source("ScanViewModel.kt")
        val rescan = vm.substringAfter("fun scanContents()").substringBefore("\n    }")
        assertTrue(rescan.contains("if (deviceSession) {") && rescan.contains("scanDevice()"))
        // And a device session's label ("Photos", "This device") is not a remembered folder:
        // reading it as one made the card say "Covers Photos and Photos".
        assertTrue(vm.contains("val current = sourceTreeUri?.toString()"))
        assertTrue(source("MainActivity.kt").contains("rememberedTrees = vm.deviceTrees()"))
        assertFalse(source("MainActivity.kt").contains("state.folderName.takeIf"))
    }

    @Test
    fun aPhotoPathIsRecognised() {
        assertTrue(isPhotoPath(PhotoScanner.photoIdentity("some text")))
        assertFalse(isPhotoPath("/storage/emulated/0/Download/photo.jpg"))
        assertFalse(isPhotoPath(PhotoScanner.INSIGHTS_FOLDER_PATH))
    }

    // --- remembered folders (several, with or without All-files access) --------

    @Test
    fun everyRememberedFolderIsASource() {
        val p = plan(deepScan = false, trees = listOf(folder("Docs"), folder("Taxes")))
        assertEquals(listOf("Docs", "Taxes"), p.sources.map { it.label })
        assertEquals(listOf("content://tree/Docs", "content://tree/Taxes"), p.sources.map { it.treeUri })
        assertEquals("Scan My Device", p.buttonLabel)
    }

    @Test
    fun rememberedFoldersJoinADeepScanRatherThanBeingDropped() {
        // #3: All-files access used to replace the remembered folder outright, so a folder on
        // an SD card or in another app's provider silently left the device scan.
        val p = plan(deepScan = true, trees = listOf(folder("Docs", "/storage/1234-ABCD/Docs")))
        assertEquals(listOf("Downloads", "Camera", "Pictures", "Docs"), p.sources.map { it.label })
    }

    @Test
    fun aRememberedFolderAlreadyInsideADeepScanRootIsNotReadTwice() {
        // A Download subfolder picked before All-files access was on: its files are already in
        // the Downloads walk, and reading them twice would double every count.
        val inside = folder("Bank", "/storage/emulated/0/Downloads/Bank")
        val p = plan(deepScan = true, trees = listOf(inside))
        assertFalse(p.sources.any { it.label == "Bank" })
        // Without All-files access there is no Downloads walk, so the same folder IS a source.
        assertTrue(plan(deepScan = false, trees = listOf(inside)).sources.any { it.label == "Bank" })
    }

    @Test
    fun aRememberedFolderThatIsADeepScanRootIsNotReadTwice() {
        // Remembering Pictures and then turning on All-files access read Pictures twice: once
        // as the Deep-scan root and once through the grant, doubling its findings in the
        // session totals the Home card and the widget show.
        val pictures = folder("Pictures", "/storage/emulated/0/Pictures/")
        val p = plan(deepScan = true, trees = listOf(pictures))
        assertEquals(listOf("Downloads", "Camera", "Pictures"), p.sources.map { it.label })
        assertTrue(p.sources.none { it.treeUri != null })
        assertTrue(plan(deepScan = false, trees = listOf(pictures)).sources.any { it.treeUri != null })
    }

    @Test
    fun twoGrantsOnOneFolderAreReadOnce() {
        val a = RememberedFolder("content://tree/a", "Docs", "/storage/emulated/0/Documents")
        val b = RememberedFolder("content://tree/b", "Docs", "/storage/emulated/0/Documents")
        assertEquals(listOf("content://tree/a"),
            plan(deepScan = false, trees = listOf(a, b)).sources.mapNotNull { it.treeUri })
    }

    @Test
    fun aRememberedFolderInsideAnotherIsNotReadTwice() {
        val outer = folder("Documents", "/storage/emulated/0/Documents")
        val inner = folder("Taxes", "/storage/emulated/0/Documents/Taxes")
        val p = plan(deepScan = false, trees = listOf(outer, inner))
        assertEquals(listOf("Documents"), p.sources.map { it.label })
        // A folder whose location is unknown (another provider) is kept: null means separate.
        val other = folder("Drive", null)
        assertTrue(plan(deepScan = false, trees = listOf(outer, other)).sources.any { it.label == "Drive" })
    }

    @Test
    fun insideMeansStrictlyBelowNotANamePrefix() {
        assertTrue(DeviceScanPlanner.isInside("/a/Docs/x", "/a/Docs"))
        assertFalse("a sibling sharing a prefix", DeviceScanPlanner.isInside("/a/Docs2", "/a/Docs"))
        assertFalse("the folder itself", DeviceScanPlanner.isInside("/a/Docs", "/a/Docs/"))
    }

    @Test
    fun aFolderScannedInADeviceScanRecordsTheSamePathsAsOnItsOwn() {
        // Each folder mirrors under its own subdirectory in a device scan so two folders' files
        // cannot share a cache path — but Insights identifies a finding by its path, so the
        // record must use the single-folder layout or every finding reads as new/cleaned up.
        val root = java.io.File("/data/scan-import")
        val sub = treeSubdir("content://tree/Docs")
        val inDevice = java.io.File(java.io.File(root, sub), "a/report.pdf").absolutePath
        assertEquals("/data/scan-import/a/report.pdf", SafImporter.singleTreePath(root, inDevice, sub))
        // Anything not under that folder's subdirectory is left alone.
        assertEquals("/elsewhere/x.txt", SafImporter.singleTreePath(root, "/elsewhere/x.txt", sub))
        assertTrue("the subdirectory is stable per folder", sub == treeSubdir("content://tree/Docs"))
        assertFalse(sub == treeSubdir("content://tree/Taxes"))
        val record = source("ScanViewModel.kt")
            .substringAfter("private fun recordTreeSlices(").substringBefore("\n    }")
        assertTrue(record.contains("importer.singleTreePath(path, subdir)"))
        assertTrue(record.contains("folderPath = tree.treeUri"))
        assertTrue(record.contains("if (slice.isEmpty()) continue"))
        assertTrue(record.contains("insights.resetGeneration != scanStartResetGeneration"))
    }

    // --- the wiring -------------------------------------------------------------

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }

    @Test
    fun theCardRendersOnlyDerivedWordingNoHardcodedClaim() {
        // If any of these strings were literals in the composable, the card could say something
        // the plan does not support — which is the entire failure mode this design prevents.
        val card = source("HomeLandingScreen.kt")
            .substringAfter("private fun DeviceScanCard(").substringBefore("\n// MARK:")
        assertTrue(card.contains("plan.buttonLabel"))
        assertTrue(card.contains("plan.coverageLine"))
        assertTrue(card.contains("plan.gapLine"))
        assertTrue(card.contains("plan.gapHint"))
        assertFalse("no hardcoded device-wide claim", card.contains("\"Scan My Device\""))
        assertFalse("no hardcoded coverage claim", card.contains("\"Covers "))
    }

    @Test
    fun theScanRePlansRatherThanTrustingThePlanTheCardWasComposedWith() {
        // All-files access is toggled in the SYSTEM SETTINGS APP, so the grant can change while
        // the card is on screen. Acting on the composed plan could scan a path the app no
        // longer has permission to read, or skip one it now does.
        val vm = source("ScanViewModel.kt")
        val fn = vm.substringAfter("fun scanDevice()").substringBefore("\n    }")
        assertTrue("must re-plan inside the scan", fn.contains("DeviceScanPlanner.plan("))
        assertFalse("must not take a plan as a parameter", vm.contains("fun scanDevice(plan:"))
        // Remembered folders go through the SAME per-file step reload() uses, not a copy of it,
        // so the fail-loud rules (an unreadable file is a skip, never a clean file) cannot drift.
        assertTrue(fn.contains("materializeAndScan(entry, scanNow = true, checks)"))
        assertTrue(source("ScanViewModel.kt").contains(
            "withContext(Dispatchers.IO) { materializeAndScan(entry, scanNow, checks) }",
        ))
    }

    @Test
    fun thePicturesHintPointsAtATileThatExists() {
        // The hint says "from the tiles below". A hint pointing at a control that does not exist
        // is worse than no hint, so the preset and the tile have to arrive together.
        val home = source("HomeLandingScreen.kt")
        assertTrue(home.contains("QuickScanPreset.PICTURES"))
        assertTrue(
            "the tile must actually launch the preset",
            home.contains("onScanPreset(QuickScanPreset.PICTURES)"),
        )
        assertTrue("and the preset must exist", source("QuickScan.kt").contains("PICTURES("))
    }

    // --- the session, and the record it must NOT write -------------------------

    @Test
    fun aLocationThatContributedNothingIsNotRecorded() {
        // THE dangerous case, and the one an adversarial review of the plan caught before this
        // was written. Insights treats the NEWEST record for a location as the current truth
        // (latestPerLocation), so writing a zero-findings record for a folder the session never
        // actually examined would drop that folder's exposure to zero — the app reporting a
        // clean device while the data sits there untouched.
        //
        // The per-location loop is in the ViewModel, which is not JVM-constructible (its
        // property initialisers build SafImporter/SettingsStore/InsightsStore and its init
        // calls into the gomobile .so). The guard is therefore pinned by reading it, with the
        // arithmetic it protects asserted below as real data.
        val fn = source("ScanViewModel.kt")
            .substringAfter("private fun recordDeviceScan(").substringBefore("\n    }")
        assertTrue(
            "a location with no slice must be skipped, not recorded as empty",
            Regex("""\?: continue""").containsMatchIn(fn) || fn.contains("if (slice.isEmpty()) continue"),
        )
        assertTrue("and it must still honour the save-history opt-out", fn.contains("saveScanHistory"))
        assertTrue(
            "and the reset generation, like every other record path",
            fn.contains("insights.resetGeneration != scanStartResetGeneration"),
        )
    }

    @Test
    fun anEmptyRecordWouldIndeedWipeALocationsExposure() {
        // The arithmetic behind the guard above, as data rather than assertion-by-comment: if a
        // zero-findings record for a location IS written, active exposure for it becomes 0.
        // That is why the skip matters.
        val findings = mapOf(
            "/d/x.txt" to FileFindings(
                path = "/d/x.txt", name = "x.txt", findingCount = 1, high = 1, medium = 0, low = 0,
                incomplete = false, error = "",
                findings = listOf(
                    Finding(
                        type = "SSN", validator = "ssn", confidence = Confidence.HIGH,
                        confidenceScore = 90, line = 1, masked = "•••", matchText = "",
                        rationale = "", verdict = "",
                    ),
                ),
            ),
        )
        var recs = InsightsMath.appended(
            emptyList(), "1", 100, "/d", "Downloads", 1, findings, coverageKey = "k",
        )
        assertEquals(1, InsightsMath.activeFindings(recs, FindingSensitivity.EVERYTHING))

        // The record the guard prevents: same location, nothing found because nothing was read.
        recs = InsightsMath.appended(
            recs, "2", 200, "/d", "Downloads", 0, emptyMap(), coverageKey = "k",
        )
        assertEquals(
            "an empty record for a location silently zeroes its exposure",
            0, InsightsMath.activeFindings(recs, FindingSensitivity.EVERYTHING),
        )
    }

    @Test
    fun theSessionRecordsPerLocationNotOneMergedRow() {
        // Everything in Insights is keyed on folderPath: latestPerLocation sums locations, and
        // new/remediated are diffed against the previous scan OF THE SAME location. One merged
        // row per device scan would make each scan its own "location" and never dedup.
        val fn = source("ScanViewModel.kt")
            .substringAfter("private fun recordDeviceScan(").substringBefore("\n    }")
        assertTrue("must loop the roots", fn.contains("for (root in roots)"))
        assertTrue("keyed by the root's real path", fn.contains("folderPath = root.directPath!!"))
        assertTrue("named by the source", fn.contains("folderName = root.label"))
        // And the session label must never become a location key — it spans several.
        assertFalse(fn.contains("DEVICE_SCAN_LABEL"))
    }

    @Test
    fun theSessionAccumulatesAcrossSourcesRatherThanReplacing() {
        // Every existing entry point clears findingsByPath and overwrites documents before it
        // finds, so a loop over them would have each folder erase the previous one, fire the
        // completion side effects N times, and write N Insights rows for one user action.
        val fn = source("ScanViewModel.kt")
            .substringAfter("fun scanDevice()").substringBefore("private fun recordDeviceScan")
        assertTrue("one accumulating document map", fn.contains("LinkedHashMap<String, FoundDocument>"))
        assertTrue("keyed by path so overlapping roots contribute a file once",
            fn.contains("docs[it.path] = it"))
        assertTrue("one content pass over the union", fn.contains("runContentScan(paths, checks)"))
        assertTrue("cancellable per source", fn.contains("currentCoroutineContext().ensureActive()"))
        // Pull-to-refresh re-enumerates ONE tree, so it must be off for a multi-root session or
        // it would silently re-run part of the scan.
        assertTrue(fn.contains("canRefresh = false"))
    }

    @Test
    fun thereIsOneScanLoopNotTwo() {
        // The single-source pass and the device pass share runContentScan. Two copies of a loop
        // that publishes partial results is how they would drift on the two things that matter:
        // the incremental publish (what makes a cancel keep what it found) and the progress
        // denominator.
        val vm = source("ScanViewModel.kt")
        assertEquals(
            "exactly one chunked scan loop",
            1, Regex("""paths\.chunked\(4\)""").findAll(vm).count(),
        )
        assertEquals(
            "used by both passes", 2,
            Regex("""runContentScan\(paths, checks\)""").findAll(vm).count(),
        )
    }

    @Test
    fun theCardIsFirstAndTheLaunchPadIsBelowTheResults() {
        // The ordering IS the fix for "there is no primary action": four equal tiles made the
        // user choose a strategy before they had any findings to reason about.
        val body = source("HomeLandingScreen.kt")
            .substringAfter("verticalArrangement = Arrangement.spacedBy(20.dp),")
            .substringBefore("private fun RiskCard")
        val card = body.indexOf("DeviceScanCard(")
        val risk = body.indexOf("RiskCard(")
        val recent = body.indexOf("RecentScans(")
        val pad = body.indexOf("LaunchPad(")
        assertTrue("the card must come first", card in 0 until risk)
        assertTrue("the launch pad must sit below the results", pad > recent && recent > risk)
        assertTrue(
            "and it must be retitled so it does not compete with the primary action",
            body.contains("Scan something specific") ||
                source("HomeLandingScreen.kt").contains("Scan something specific"),
        )
    }
}
