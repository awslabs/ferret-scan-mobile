// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Kotlin port of the iOS DocumentOrganizerTests — same fixtures, same assertions —
 * so the two platforms' document-list grouping/sorting/search stay in lockstep.
 */
class DocumentOrganizerTest {

    private fun doc(name: String, ext: String, size: Long = 100) =
        FoundDocument(path = "/x/$name", name = name, ext = ext, size = size, sizeHuman = "$size B")

    private fun findings(path: String, high: Int, medium: Int, low: Int) =
        FileFindings(
            path = path, name = path.substringAfterLast('/'),
            findingCount = high + medium + low, high = high, medium = medium, low = low,
            incomplete = false, error = "", findings = emptyList(),
        )

    private fun sampleDocs() = listOf(
        doc("report.pdf", ".pdf"), doc("data.csv", ".csv"), doc("photo.jpg", ".jpg"),
        doc("main.go", ".go"), doc("config.yaml", ".yaml"), doc("notes.txt", ".txt"),
    )

    @Test
    fun groupByTypeSectionsAndOrder() {
        val sections = DocumentOrganizer.organize(
            sampleDocs(), emptyMap(), DocGroupMode.TYPE, DocSortMode.NAME, "")
        val titles = sections.map { it.title }
        assertTrue(titles.any { it.startsWith("Documents") })
        assertTrue(titles.any { it.startsWith("Spreadsheets") })
        assertTrue(titles.any { it.startsWith("Images") })
        assertTrue(titles.any { it.startsWith("Code") })
        // Documents section holds report.pdf + notes.txt.
        assertEquals(2, sections.first { it.title.startsWith("Documents") }.count)
        // Category order: Documents before Images before Code.
        val docsIdx = titles.indexOfFirst { it.startsWith("Documents") }
        val imgIdx = titles.indexOfFirst { it.startsWith("Images") }
        val codeIdx = titles.indexOfFirst { it.startsWith("Code") }
        assertTrue(docsIdx < imgIdx && imgIdx < codeIdx)
    }

    @Test
    fun searchFilters() {
        val sections = DocumentOrganizer.organize(
            sampleDocs(), emptyMap(), DocGroupMode.NONE, DocSortMode.NAME, "config")
        assertEquals(1, sections.size)
        assertEquals(listOf("config.yaml"), sections[0].documents.map { it.name })
    }

    @Test
    fun searchIsCaseInsensitive() {
        val sections = DocumentOrganizer.organize(
            sampleDocs(), emptyMap(), DocGroupMode.NONE, DocSortMode.NAME, "REPORT")
        assertEquals("report.pdf", sections.firstOrNull()?.documents?.firstOrNull()?.name)
    }

    @Test
    fun searchIsDiacriticInsensitive() {
        val docs = listOf(doc("café-menu.txt", ".txt"))
        // "cafe" (no accent) must match "café" (accent).
        val sections = DocumentOrganizer.organize(docs, emptyMap(), DocGroupMode.NONE, DocSortMode.NAME, "cafe")
        assertEquals("café-menu.txt", sections.firstOrNull()?.documents?.firstOrNull()?.name)
    }

    @Test
    fun sortLargestFirst() {
        val docs = listOf(
            doc("small.txt", ".txt", size = 10),
            doc("big.txt", ".txt", size = 9000),
            doc("mid.txt", ".txt", size = 500),
        )
        val sections = DocumentOrganizer.organize(docs, emptyMap(), DocGroupMode.NONE, DocSortMode.SIZE_DESC, "")
        assertEquals(listOf("big.txt", "mid.txt", "small.txt"), sections.first().documents.map { it.name })
    }

    @Test
    fun groupByFindingsBucketsWorstFirst() {
        val docs = listOf(
            doc("clean.txt", ".txt"), doc("risky.csv", ".csv"),
            doc("meh.md", ".md"), doc("unscanned.pdf", ".pdf"),
        )
        val f = mapOf(
            "/x/clean.txt" to findings("/x/clean.txt", 0, 0, 0),
            "/x/risky.csv" to findings("/x/risky.csv", 2, 1, 0),
            "/x/meh.md" to findings("/x/meh.md", 0, 0, 3),
            // unscanned.pdf intentionally absent from findings
        )
        val sections = DocumentOrganizer.organize(docs, f, DocGroupMode.FINDINGS, DocSortMode.FINDINGS_DESC, "")
        val titles = sections.map { it.title }
        assertEquals("Needs review · 1", titles.first())
        assertTrue(titles.contains("Low confidence · 1"))
        assertTrue(titles.contains("Clean · 1"))
        assertTrue(titles.contains("Not scanned · 1"))
    }

    @Test
    fun emptyResultForNoMatch() {
        val sections = DocumentOrganizer.organize(
            sampleDocs(), emptyMap(), DocGroupMode.TYPE, DocSortMode.NAME, "zzz-nope")
        assertTrue(sections.isEmpty())
    }

    @Test
    fun ungroupedSingleSectionCountLabel() {
        val sections = DocumentOrganizer.organize(
            sampleDocs(), emptyMap(), DocGroupMode.NONE, DocSortMode.NAME, "")
        assertEquals(1, sections.size)
        assertEquals("6 documents", sections[0].title)
    }

    @Test
    fun ungroupedSingularCountLabel() {
        val sections = DocumentOrganizer.organize(
            listOf(doc("only.txt", ".txt")), emptyMap(), DocGroupMode.NONE, DocSortMode.NAME, "")
        assertEquals("1 document", sections[0].title)
    }
}
