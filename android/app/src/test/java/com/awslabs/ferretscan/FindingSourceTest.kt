// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import java.io.File
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pins where a results row says it came from, and the reveal gate on its preview.
 *
 * The defect behind this (found on a real phone): photo rows named only by their place in
 * the scan, Insights naming a photo by its content hash, and no way to see which photo or
 * which folder a finding was in.
 */
class FindingSourceTest {

    // MARK: Insights names

    @Test
    fun aPhotoInInsightsIsNeverNamedByItsHash() {
        val names = FindingSource.insightsNames(listOf("photo:9f3a1c2b7d4e5f60"))
        assertEquals("Photo", names["photo:9f3a1c2b7d4e5f60"])
    }

    @Test
    fun severalPhotosAreNumberedBySortedIdentityAndFilesKeepTheirNames() {
        val paths = listOf("photo:bbbb", "/x/scan-import/report.pdf", "photo:aaaa", "photo:bbbb")
        val names = FindingSource.insightsNames(paths)
        assertEquals("Photo 1", names["photo:aaaa"])
        assertEquals("Photo 2", names["photo:bbbb"])
        assertEquals("report.pdf", names["/x/scan-import/report.pdf"])
        assertEquals(3, names.size)
        assertFalse(names.values.any { it.contains("photo:") })
    }

    // MARK: Photo labels

    private val utc = SimpleDateFormat("d MMM yyyy, HH:mm", Locale.UK).apply {
        timeZone = TimeZone.getTimeZone("UTC")
    }

    @Test
    fun aPhotoLabelKeepsItsNumberAndAddsTheDate() {
        // 2026-12-05T14:03:00Z
        assertEquals("Photo 9 · 5 Dec 2026, 14:03", FindingSource.photoLabel(8, 1_796_479_380_000L, utc))
    }

    @Test
    fun aPhotoWithNoDateIsLabelledByNumberAlone() {
        assertEquals("Photo 1", FindingSource.photoLabel(0, null, utc))
        assertEquals("Photo 2", FindingSource.photoLabel(1, 0L, utc))
    }

    // MARK: Breadcrumbs

    @Test
    fun aDocumentSaysItsFolderAndSubfolders() {
        assertEquals("Downloads", FindingSource.folderBreadcrumb("Downloads", emptyList()))
        assertEquals("Downloads › Taxes › 2025",
            FindingSource.folderBreadcrumb("Downloads", listOf("Taxes", "2025")))
    }

    @Test
    fun aProviderCannotSpoofOrBlankACrumb() {
        // U+202E RIGHT-TO-LEFT OVERRIDE would reverse what follows; a blank name would
        // draw "Downloads ›  › x".
        val crumb = FindingSource.folderBreadcrumb("Downloads", listOf("‮fdp.exe", " ", "x\ny"))
        assertFalse(crumb.contains('‮'))
        assertFalse(crumb.contains('\n'))
        assertEquals("Downloads › fdp.exe › x y", crumb)
    }

    @Test
    fun aDirectPathIsNamedUnderInternalStorage() {
        assertEquals("Internal storage › Download › Taxes",
            FindingSource.directPathBreadcrumb("/storage/emulated/0/Download/Taxes/w2.pdf"))
        assertEquals("Internal storage",
            FindingSource.directPathBreadcrumb("/storage/emulated/0/notes.txt"))
        // The app's own sample data: no place worth naming.
        assertNull(FindingSource.directPathBreadcrumb("/data/user/0/com.awslabs.ferretscan/cache/sample/a.txt"))
    }

    @Test
    fun aPhotoAlbumComesFromTheMediaStoreRelativePath() {
        assertEquals("Internal storage › DCIM › Camera", FindingSource.photoBreadcrumb("DCIM/Camera/"))
        assertNull(FindingSource.photoBreadcrumb(null))
        assertNull(FindingSource.photoBreadcrumb("/"))
    }

    @Test
    fun aPhotoFileNameIsSanitizedAndBlankIsUnknown() {
        assertEquals("IMG_2041.jpg", FindingSource.photoFileName("IMG_2041.jpg"))
        assertEquals("gpj.exe", FindingSource.photoFileName("\u202Egpj.exe"))
        assertNull(FindingSource.photoFileName("  "))
        assertNull(FindingSource.photoFileName(null))
    }

    // MARK: Preview support

    @Test
    fun previewKindsFollowTheExtension() {
        assertEquals(PreviewKind.PDF, PreviewSupport.kindOf("W2.PDF"))
        assertEquals(PreviewKind.IMAGE, PreviewSupport.kindOf("scan.heic"))
        assertEquals(PreviewKind.TEXT, PreviewSupport.kindOf("contacts.csv"))
        assertEquals(PreviewKind.TEXT, PreviewSupport.kindOf(".env"))
        assertEquals(PreviewKind.NONE, PreviewSupport.kindOf("budget.xlsx"))
        assertEquals(PreviewKind.NONE, PreviewSupport.kindOf("README"))
    }

    @Test
    fun previewTextKeepsLinesButDropsDeceivingCharacters() {
        val shown = PreviewSupport.displayText("name,ssn\nJane,‮123\r\nx")
        assertEquals(3, shown.lines().size)
        assertFalse(shown.contains('‮'))
    }

    @Test
    fun aLongPdfSaysItIsCut() {
        assertEquals("Showing the first 5 of 40 pages.", PreviewSupport.truncatedNote(5, 40))
        assertNull(PreviewSupport.truncatedNote(3, 3))
    }

    @Test
    fun theWordsMatchIos() {
        // iOS PhotoPictureText, same strings (PhotoBehindFindings.swift).
        assertEquals("Photo hidden", PreviewText.PHOTO_HIDDEN_TITLE)
        assertEquals("This photo shows the sensitive text itself. Tap Reveal to see it.",
            PreviewText.PHOTO_HIDDEN_REASON)
        assertNull(PreviewText.sharedRow(1))
        assertEquals("2 photos hold this same text, so they share this row.", PreviewText.sharedRow(2))
    }

    // MARK: The reveal gate, read from source

    private fun source(name: String): String {
        val candidates = listOf(
            File("src/main/java/com/awslabs/ferretscan/$name"),
            File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        )
        return requireNotNull(candidates.firstOrNull { it.isFile }) { "$name not found" }.readText()
    }

    private fun bodyOf(src: String, name: String): String {
        val sig = requireNotNull(Regex("""\bfun\s+$name\s*\(""").find(src)) { "not found: $name" }
        val rest = src.substring(sig.range.last + 1)
        val end = Regex("""\n(?:@|(?:internal |private |public )?fun )""").find(rest)?.range?.first ?: rest.length
        return rest.substring(0, end)
    }

    /**
     * A preview IS the sensitive data, so nothing may read the file before the masked
     * branch has returned. Each preview composable must test `!revealed` and return
     * before the first call that loads anything.
     */
    @Test
    fun noPreviewLoadsAnythingBeforeTheRevealCheck() {
        val src = source("FindingPreview.kt")
        for (name in listOf("PhotoPreview", "DocumentPreview")) {
            val body = bodyOf(src, name)
            val gate = body.indexOf("if (!revealed)")
            assertTrue("$name has no reveal gate", gate >= 0)
            for (loader in listOf("LoadedPicture", "PdfPreview", "TextPreview", "decodeImage")) {
                val at = body.indexOf(loader)
                assertTrue("$name calls $loader before its reveal gate", at < 0 || at > gate)
            }
        }
    }

    /** The original is opened read-only and never handed to another app (SPEC §4). */
    @Test
    fun thePreviewOpensTheOriginalReadOnlyAndSharesNothing() {
        val src = source("FindingPreview.kt")
        assertFalse(Regex("""openFileDescriptor\([^)]*"(w|rw|wt|wa|rwt)"""").containsMatchIn(src))
        assertFalse(src.contains("openOutputStream"))
        for (forbidden in listOf("Intent", "startActivity", "FileProvider", "ACTION_VIEW", "ACTION_SEND")) {
            assertFalse("preview must not use $forbidden", src.contains(forbidden))
        }
    }

    /** The findings screen hands the preview the same flag that shows raw values. */
    @Test
    fun theFindingsScreenGatesThePreviewOnRevealedValues() {
        val src = source("FindingViews.kt")
        assertTrue(src.contains("RowSourceHeader(source, revealed = reveal && hasRawValues)"))
    }
}
