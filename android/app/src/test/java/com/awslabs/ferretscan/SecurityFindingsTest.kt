// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/**
 * Regression tests for the 2026-07 Android security findings (see
 * docs/android-security-findings-2026-07.md). Each fix exposes a pure, Context-free
 * seam so the invariant can be pinned without an Android runtime:
 *  - A-1/A-5 : [SafImporter.safe] + [SafImporter.contains] (path-traversal containment)
 *  - A-2     : [AppShortcuts.sanitizeRoute] (exported-intent route allowlist)
 *  - A-3     : [Scanner.decode] (undecodable engine response != "clean")
 */
class SecurityFindingsTest {

    @get:Rule
    val tmp = TemporaryFolder()

    // --- A-1: safe() neutralizes traversal / separator display names ---

    @Test
    fun safeRejectsTraversalAndSeparatorNames() {
        // The traversal shapes that would escape the dest dir all collapse to "_".
        assertEquals("_", SafImporter.safe(".."))
        assertEquals("_", SafImporter.safe("."))
        assertEquals("_", SafImporter.safe(""))
        assertEquals("_", SafImporter.safe("   "))       // whitespace-only trims to empty
        // Separators (both flavors) are replaced, never left to build a subpath.
        assertEquals("a_b", SafImporter.safe("a/b"))
        assertEquals("a_b", SafImporter.safe("a\\b"))
        assertEquals("_.._", SafImporter.safe("/../"))   // not exactly "..", but no separator survives
        // A benign name is untouched.
        assertEquals("report.pdf", SafImporter.safe("report.pdf"))
        // A leading-dot file (hidden) is a legitimate name, not traversal — preserved.
        assertEquals(".env", SafImporter.safe(".env"))
    }

    // --- A-1 + A-5: contains() canonical containment ---

    @Test
    fun containsAcceptsFilesStrictlyUnderRoot() {
        val root = tmp.newFolder("scan-import")
        val inside = File(root, "sub/report.pdf")
        assertTrue(SafImporter.contains(root, inside))
        assertTrue(SafImporter.contains(root, File(root, "a.txt")))
    }

    @Test
    fun containsRejectsTraversalEscapeAboveRoot() {
        val root = tmp.newFolder("scan-import")
        // A ".."-built path that the OS resolves to the PARENT of the mirror root.
        val escaped = File(root, "../scan_history.json")
        assertFalse("`..` must be canonicalized and rejected", SafImporter.contains(root, escaped))
        // Two levels up, into a sibling app-private file.
        val deepEscape = File(root, "../../databases/prefs")
        assertFalse(SafImporter.contains(root, deepEscape))
    }

    @Test
    fun containsRejectsSiblingSharingRootPrefix() {
        // A-5: a sibling dir whose name starts with the root's name must NOT pass a
        // bare startsWith check — the trailing separator in contains() prevents it.
        val parent = tmp.newFolder("parent")
        val root = File(parent, "scan-import").apply { mkdirs() }
        val sibling = File(parent, "scan-import-tmp").apply { mkdirs() }
        val siblingFile = File(sibling, "leak.txt")
        assertFalse(SafImporter.contains(root, siblingFile))
    }

    @Test
    fun containsAcceptsTheRootButCallersOnlyPassChildren() {
        // The root path itself satisfies containment (it's the prefix). This is
        // harmless: importOne/deleteMirror only ever pass child *file* paths, and you
        // cannot write to or delete a directory as a file. The invariant that matters
        // — nothing OUTSIDE the root passes — is covered by the escape tests above.
        val root = tmp.newFolder("scan-import")
        assertTrue(SafImporter.contains(root, root))
        // But a path that resolves to the parent (via "..") is rejected.
        assertFalse(SafImporter.contains(root, File(root, "..")))
    }

    // --- A-2: exported-route allowlist ---

    @Test
    fun sanitizeRouteAllowsOnlyPublishedTokens() {
        assertEquals(AppShortcuts.ROUTE_SCAN, AppShortcuts.sanitizeRoute(AppShortcuts.ROUTE_SCAN))
        assertEquals(AppShortcuts.ROUTE_DASHBOARD, AppShortcuts.sanitizeRoute(AppShortcuts.ROUTE_DASHBOARD))
        assertEquals(AppShortcuts.ROUTE_INSIGHTS, AppShortcuts.sanitizeRoute(AppShortcuts.ROUTE_INSIGHTS))
    }

    @Test
    fun sanitizeRouteDropsUnknownOrHostileTokens() {
        assertNull(AppShortcuts.sanitizeRoute(null))
        assertNull(AppShortcuts.sanitizeRoute(""))
        assertNull(AppShortcuts.sanitizeRoute("settings"))        // a real route, but not a published shortcut
        assertNull(AppShortcuts.sanitizeRoute("not_a_route_xyz")) // would crash NavController.navigate
        assertNull(AppShortcuts.sanitizeRoute("insightsDetail/1"))
    }

    // --- A-3: undecodable engine response is distinguishable from a clean scan ---

    @Test
    fun decodeReturnsNullOnEmptyOrGarbage() {
        assertNull("empty string (the old panic-return shape) is a failure, not clean",
            Scanner.decode(""))
        assertNull("malformed JSON is a failure", Scanner.decode("{not json"))
        assertNull("a JSON error object with no results array is a failure",
            Scanner.decode("""{"error":"panic: boom"}"""))
    }

    @Test
    fun decodeReturnsEmptyListForAGenuineCleanScan() {
        // A real, parseable empty result set — the file was scanned and was clean.
        val clean = Scanner.decode("""{"results":[]}""")
        assertNotNull("a parseable empty result set is NOT a failure", clean)
        assertTrue(clean!!.isEmpty())
    }

    // --- A-3 (fail-loud, review follow-up): an all-files-fail content scan still
    //     reads as "scanned" so the partial-results warning + completion flow fire,
    //     while `hasFindings` stays false so it isn't persisted as a clean record. ---

    @Test
    fun allFilesFailScanStillCountsAsScannedButHasNoFindings() {
        // Every scannable document failed to decode: findings map is empty, but a
        // content scan completed and produced access errors.
        val state = ScanUiState(
            documents = emptyList(),
            findingsByPath = emptyMap(),
            accessErrors = listOf("a.pdf: could not scan", "b.pdf: could not scan"),
            contentScanCompleted = true,
        )
        assertTrue("an all-fail scan must read as scanned (loud warning + completion fire)",
            state.hasScanned)
        assertFalse("but it has no findings, so it is NOT recorded as a clean scan",
            state.hasFindings)
        assertEquals(0, state.totalFindings)
    }

    @Test
    fun notYetScannedIsNeitherScannedNorHasFindings() {
        val fresh = ScanUiState()
        assertFalse(fresh.hasScanned)
        assertFalse(fresh.hasFindings)
    }

    @Test
    fun aScanWithFindingsMapNonEmptyReadsAsScanned() {
        // A scan that produced findings: both flags true regardless of the completion
        // flag (findings-present alone implies scanned).
        val one = FileFindings(
            path = "/x/a.txt", name = "a.txt", findingCount = 1, high = 1, medium = 0, low = 0,
            incomplete = false, error = "", findings = emptyList(),
        )
        val withHits = ScanUiState(findingsByPath = mapOf("/x/a.txt" to one))
        assertTrue(withHits.hasScanned)
        assertTrue(withHits.hasFindings)
    }

    @Test
    fun decodeParsesFindingsForAPopulatedResult() {
        // Confidence tokens are uppercase in the engine's JSON contract
        // (Confidence.from matches "HIGH"/"MEDIUM"/"LOW" exactly).
        val json = """
            {"results":[{"path":"/x/a.txt","name":"a.txt","findingCount":1,
              "high":1,"medium":0,"low":0,"incomplete":false,"error":"",
              "findings":[{"type":"SSN","validator":"ssn","confidence":"HIGH",
                "confidenceScore":90,"line":3,"masked":"•••-••-••••"}]}]}
        """.trimIndent()
        val decoded = Scanner.decode(json)
        assertNotNull(decoded)
        assertEquals(1, decoded!!.size)
        assertEquals("a.txt", decoded[0].name)
        assertEquals(1, decoded[0].findings.size)
        assertEquals(Confidence.HIGH, decoded[0].findings[0].confidence)
        assertEquals("•••-••-••••", decoded[0].findings[0].masked)
    }
}
