// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The place model and status engine (#78, Android). Pure: every probe is an input.
 *
 * The property that matters most is the last one iOS states too: a place whose access went
 * away is shown as needing attention with its fix — never dropped, never read as clean.
 */
class PlacesTest {

    private val root = "/storage/emulated/0"

    private fun folder(label: String, rel: String?, held: Boolean = true, exists: Boolean = true) =
        ProbedFolder(
            RememberedFolder("content://tree/$label", label, rel?.let { "$root/$it" }),
            grantHeld = held, exists = exists,
        )

    private fun places(
        photos: PhotoAccess = PhotoAccess.NONE,
        granted: Boolean = false,
        optedIn: Boolean = false,
        folders: List<ProbedFolder> = emptyList(),
    ) = PlaceStatusEngine.places(photos, granted, optedIn, folders, root)

    private fun List<ScanPlace>.of(kind: PlaceKind) = single { it.kind == kind }

    @Test
    fun aFreshInstallListsEveryStandardPlaceNotSetUpWithItsDoor() {
        val p = places()
        assertEquals(PlaceKind.standard, p.map { it.kind })
        assertTrue(p.all { it.status == PlaceStatus.NOT_SET_UP })
        assertEquals(PlaceAction.REQUEST_PHOTOS, p.of(PlaceKind.PHOTOS).action)
        // Android refuses a folder grant on Downloads itself; its only door is All-files access.
        assertEquals(PlaceAction.ALL_FILES_SETTINGS, p.of(PlaceKind.DOWNLOADS).action)
        assertEquals(PlaceAction.PICK_FOLDER, p.of(PlaceKind.DOCUMENTS).action)
        assertTrue(PlaceStatusEngine.noneAllowed(p))
        assertEquals("No places allowed yet", PlaceStatusEngine.summary(p))
    }

    @Test
    fun aPickedStandardFolderIsThatPlaceAndCanBeRemoved() {
        val p = places(folders = listOf(folder("Documents", "Documents")))
        val docs = p.of(PlaceKind.DOCUMENTS)
        assertEquals(PlaceStatus.ALLOWED, docs.status)
        assertEquals(PlaceAction.REMOVE, docs.action)
        assertEquals("content://tree/Documents", docs.treeUri)
        assertFalse("not also listed as another folder", p.any { it.kind == PlaceKind.CUSTOM })
    }

    @Test
    fun anyOtherFolderIsItsOwnPlaceNamedByTheFolder() {
        val p = places(folders = listOf(folder("Bank", "Download/Bank"), folder("Drive", null)))
        assertEquals(listOf("Bank", "Drive"), p.filter { it.kind == PlaceKind.CUSTOM }.map { it.name })
        assertEquals("content://tree/Bank", p.first { it.name == "Bank" }.id)
    }

    @Test
    fun aRevokedGrantIsAccessLostWithAllowAgainNeverDropped() {
        val p = places(folders = listOf(folder("Documents", "Documents", held = false)))
        val docs = p.of(PlaceKind.DOCUMENTS)
        assertEquals(PlaceStatus.ACCESS_LOST, docs.status)
        assertEquals(PlaceAction.PICK_AGAIN, docs.action)
        assertTrue(docs.status.needsAttention)
        assertEquals("the broken grant is carried so Allow again replaces it", "content://tree/Documents", docs.treeUri)
    }

    @Test
    fun aDeletedFolderIsMissingNotEmpty() {
        // The false-clean case this exists for: a deleted folder enumerates as an empty one.
        val p = places(folders = listOf(folder("Taxes", "Documents/Taxes", exists = false)))
        val taxes = p.single { it.name == "Taxes" }
        assertEquals(PlaceStatus.FOLDER_MISSING, taxes.status)
        assertEquals(PlaceAction.PICK_AGAIN, taxes.action)
        // A lost grant outranks a missing folder: without the grant, existence is unknowable.
        val both = places(folders = listOf(folder("X", null, held = false, exists = false)))
        assertEquals(PlaceStatus.ACCESS_LOST, both.single { it.name == "X" }.status)
    }

    @Test
    fun downloadsFollowsAllFilesAccessIncludingWhenItIsTurnedOffOutsideTheApp() {
        assertEquals(PlaceStatus.ALLOWED, places(granted = true, optedIn = true).of(PlaceKind.DOWNLOADS).status)
        // Opted in, OS toggle off: that is access lost (with the way back), not "not set up".
        val off = places(granted = false, optedIn = true).of(PlaceKind.DOWNLOADS)
        assertEquals(PlaceStatus.ACCESS_LOST, off.status)
        assertEquals(PlaceAction.ALL_FILES_SETTINGS_AGAIN, off.action)
        // Granted but not opted in: the app does not read Downloads, so it is not allowed.
        assertEquals(PlaceStatus.NOT_SET_UP, places(granted = true, optedIn = false).of(PlaceKind.DOWNLOADS).status)
    }

    @Test
    fun allFilesAccessAlsoAllowsCameraAndPicturesButNotDocuments() {
        val p = places(granted = true, optedIn = true)
        assertEquals(PlaceStatus.ALLOWED, p.of(PlaceKind.CAMERA).status)
        assertEquals(PlaceStatus.ALLOWED, p.of(PlaceKind.PICTURES).status)
        // Deep scan's roots are Downloads, Camera and Pictures; Documents still needs a pick.
        assertEquals(PlaceStatus.NOT_SET_UP, p.of(PlaceKind.DOCUMENTS).status)
    }

    @Test
    fun selectedPhotosIsItsOwnHonestStatus() {
        val p = places(photos = PhotoAccess.SELECTED).of(PlaceKind.PHOTOS)
        assertEquals(PlaceStatus.LIMITED, p.status)
        assertEquals(PlaceAction.APP_SETTINGS, p.action)
        assertFalse(p.status.needsAttention)
        assertEquals(PlaceStatus.ALLOWED, places(photos = PhotoAccess.FULL).of(PlaceKind.PHOTOS).status)
    }

    @Test
    fun theSummaryCountsWhatAScanWillRead() {
        val p = places(
            photos = PhotoAccess.SELECTED,
            folders = listOf(folder("Documents", "Documents"), folder("Gone", null, exists = false)),
        )
        assertEquals("Scanning 2 places", PlaceStatusEngine.summary(p))
        assertFalse(PlaceStatusEngine.noneAllowed(p))
    }

    @Test
    fun allowEverythingWalksTheUnsetPlacesWithDownloadsLast() {
        val q = PlaceStatusEngine.allowEverythingQueue(places(folders = listOf(folder("Documents", "Documents"))))
        assertEquals(
            listOf(PlaceKind.PHOTOS, PlaceKind.CAMERA, PlaceKind.PICTURES, PlaceKind.DOWNLOADS),
            q.map { it.kind },
        )
    }

    @Test
    fun standardFoldersAreRecognisedByPathOnly() {
        assertEquals(PlaceKind.DOCUMENTS, PlaceKind.forPath("$root/Documents", root))
        assertEquals(PlaceKind.CAMERA, PlaceKind.forPath("$root/DCIM/", root))
        assertNull("a subfolder is another folder", PlaceKind.forPath("$root/Documents/Taxes", root))
        assertNull(PlaceKind.forPath(null, root))
    }

    @Test
    fun theDeviceScanChecksEachFolderBeforeWalkingIt() {
        val vm = listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/ScanViewModel.kt"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/ScanViewModel.kt"),
        ).first { it.isFile }.readText()
        val fn = vm.substringAfter("fun scanDevice()").substringBefore("\n    }")
        val probe = fn.indexOf("probe(RememberedFolder(tree.treeUri, tree.label), persisted)")
        val walk = fn.indexOf("importer.enumerate(uri, recursive, includeHidden, treeSubdir(tree.treeUri))")
        assertTrue("the probe must run before the walk", probe in 0 until walk)
        // Skipped AND named on the partial-results channel, so the result cannot read as clean.
        assertTrue(fn.contains("_state.update { it.copy(skippedPlaces = it.skippedPlaces + line) }"))
    }

    @Test
    fun aFolderInsideAnotherAllowedPlaceSaysItsFilesAreScannedOnce() {
        // Found on a device: Download/Bank plus All-files access read "Scanning 6 places".
        val p = places(
            photos = PhotoAccess.FULL, granted = true, optedIn = true,
            folders = listOf(folder("Documents", "Documents"), folder("Bank", "Download/Bank"),
                folder("Taxes", "Documents/Taxes")),
        )
        val bank = p.single { it.name == "Bank" }
        assertEquals(PlaceStatus.ALLOWED, bank.status)
        assertEquals("Inside Downloads, which is already allowed. Its files are scanned once.", bank.line)
        assertTrue(p.single { it.name == "Taxes" }.line.startsWith("Inside Documents"))
        // Photos, Downloads, Documents, Camera, Pictures — Bank and Taxes are not counted again.
        assertEquals("Scanning 5 places", PlaceStatusEngine.summary(p))
        // Without All-files access Downloads is not allowed, so Bank is its own place again.
        val alone = places(folders = listOf(folder("Bank", "Download/Bank")))
        assertEquals("Allowed", alone.single { it.name == "Bank" }.line)
    }

    @Test
    fun aPartialScanSaysWhatWasNotReadInTheUsersTerms() {
        assertNull(partialResultsLine(0, 0, 0))
        assertEquals("1 place was skipped — results are partial", partialResultsLine(1, 0, 0))
        assertEquals(
            "2 places were skipped, 1 file could not be read and 3 photos could not be read — results are partial",
            partialResultsLine(2, 1, 3),
        )
        val skipped = ScanUiState(skippedPlaces = listOf("Bank: the folder is missing"))
        assertTrue("a skipped place makes the verdict partial", skipped.isPartial)
        assertTrue(ScanUiState(unreadPhotos = 1).isPartial)
        assertFalse(ScanUiState().isPartial)
    }

    @Test
    fun aPartialScanNeverAnnouncesNoSensitiveDataFound() {
        val activity = listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/MainActivity.kt"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/MainActivity.kt"),
        ).first { it.isFile }.readText()
        val partial = activity.indexOf("state.totalFindings == 0 && state.isPartial ->")
        val clean = activity.indexOf("state.totalFindings == 0 -> \"Scan complete — no sensitive data found\"")
        assertTrue("the partial branch must be checked before the clean one", partial in 0 until clean)
    }
}
