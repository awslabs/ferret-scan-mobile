// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Kotlin port of the iOS FindingsOrganizerTests — same fixtures, same assertions —
 * so the aggregated "All Findings" flatten/group/sort/search matches iOS exactly.
 */
class FindingsOrganizerTest {

    private fun finding(
        type: String, conf: Confidence, score: Int, line: Int = 1, verdict: String = "uncertain",
    ) = Finding(
        type = type, validator = type.lowercase(), confidence = conf, confidenceScore = score,
        line = line, masked = "•••", matchText = "", rationale = "", verdict = verdict,
    )

    private fun doc(name: String, ext: String) =
        FoundDocument(path = "/x/$name", name = name, ext = ext, size = 10, sizeHuman = "10 B")

    private fun fileFindings(path: String, name: String, fs: List<Finding>) =
        FileFindings(
            path = path, name = name, findingCount = fs.size,
            high = fs.count { it.confidence == Confidence.HIGH },
            medium = fs.count { it.confidence == Confidence.MEDIUM },
            low = fs.count { it.confidence == Confidence.LOW },
            incomplete = false, error = "", findings = fs,
        )

    /** Two files: contacts.csv (EMAIL medium, CREDIT_CARD low), app.go (SECRETS high). */
    private fun fixture(): Pair<List<FoundDocument>, Map<String, FileFindings>> {
        val docs = listOf(doc("contacts.csv", ".csv"), doc("app.go", ".go"))
        val findings = mapOf(
            "/x/contacts.csv" to fileFindings("/x/contacts.csv", "contacts.csv", listOf(
                finding("EMAIL", Confidence.MEDIUM, 75, line = 2, verdict = "likely_real"),
                finding("CREDIT_CARD", Confidence.LOW, 21, line = 2, verdict = "likely_test"),
            )),
            "/x/app.go" to fileFindings("/x/app.go", "app.go", listOf(
                finding("SECRETS", Confidence.HIGH, 95, line = 5, verdict = "likely_real"),
            )),
        )
        return docs to findings
    }

    @Test
    fun flattenGathersAllFindings() {
        val (docs, f) = fixture()
        assertEquals(3, FindingsOrganizer.flatten(docs, f).size)
    }

    @Test
    fun groupByConfidenceHighFirst() {
        val (docs, f) = fixture()
        val flat = FindingsOrganizer.flatten(docs, f)
        val sections = FindingsOrganizer.organize(flat, FindingGroup.CONFIDENCE, FindingSort.CONFIDENCE_DESC, "")
        assertEquals(
            listOf("High confidence · 1", "Medium confidence · 1", "Low confidence · 1"),
            sections.map { it.title },
        )
        assertEquals("SECRETS", sections.first().findings.first().finding.type)
    }

    @Test
    fun groupByDataType() {
        val (docs, f) = fixture()
        val flat = FindingsOrganizer.flatten(docs, f)
        val titles = FindingsOrganizer.organize(flat, FindingGroup.TYPE, FindingSort.TYPE, "").map { it.title }.toSet()
        assertTrue(titles.contains("Email Address · 1"))
        assertTrue(titles.contains("Credit Card · 1"))
        assertTrue(titles.contains("Secret / API Key · 1"))
    }

    @Test
    fun groupByFileType() {
        val (docs, f) = fixture()
        val flat = FindingsOrganizer.flatten(docs, f)
        val titles = FindingsOrganizer.organize(flat, FindingGroup.FILE_TYPE, FindingSort.FILE_NAME, "").map { it.title }
        // Spreadsheets (csv) has 2 findings; Code (go) has 1.
        assertTrue(titles.contains("Spreadsheets · 2"))
        assertTrue(titles.contains("Code · 1"))
    }

    @Test
    fun groupByFile() {
        val (docs, f) = fixture()
        val flat = FindingsOrganizer.flatten(docs, f)
        val sections = FindingsOrganizer.organize(flat, FindingGroup.FILE, FindingSort.CONFIDENCE_DESC, "")
        // contacts.csv (2) sorts before app.go (1) by count.
        assertEquals("contacts.csv · 2", sections.first().title)
    }

    @Test
    fun groupByVerdictOrder() {
        val (docs, f) = fixture()
        val flat = FindingsOrganizer.flatten(docs, f)
        val sections = FindingsOrganizer.organize(flat, FindingGroup.VERDICT, FindingSort.CONFIDENCE_DESC, "")
        // likely_real first, likely_test present.
        assertEquals("Likely real · 2", sections.first().title)
        assertTrue(sections.any { it.title == "Likely test / placeholder · 1" })
    }

    @Test
    fun sortByLineWithinFile() {
        val docs = listOf(doc("multi.txt", ".txt"))
        val f = mapOf("/x/multi.txt" to fileFindings("/x/multi.txt", "multi.txt", listOf(
            finding("EMAIL", Confidence.LOW, 10, line = 9),
            finding("SSN", Confidence.HIGH, 95, line = 2),
        )))
        val flat = FindingsOrganizer.flatten(docs, f)
        val sections = FindingsOrganizer.organize(flat, FindingGroup.FILE, FindingSort.LINE, "")
        assertEquals(listOf(2, 9), sections.first().findings.map { it.finding.line })
    }

    @Test
    fun searchMatchesTypeOrFileName() {
        val (docs, f) = fixture()
        val flat = FindingsOrganizer.flatten(docs, f)
        // By data-type keyword.
        val byType = FindingsOrganizer.organize(flat, FindingGroup.CONFIDENCE, FindingSort.CONFIDENCE_DESC, "credit")
        assertEquals(1, byType.flatMap { it.findings }.size)
        // By file name.
        val byFile = FindingsOrganizer.organize(flat, FindingGroup.CONFIDENCE, FindingSort.CONFIDENCE_DESC, "app.go")
        assertEquals(1, byFile.flatMap { it.findings }.size)
        assertEquals("SECRETS", byFile.flatMap { it.findings }.first().finding.type)
    }

    @Test
    fun emptyWhenNoFindings() {
        val flat = FindingsOrganizer.flatten(listOf(doc("clean.txt", ".txt")), emptyMap())
        assertTrue(flat.isEmpty())
        assertTrue(FindingsOrganizer.organize(flat, FindingGroup.CONFIDENCE, FindingSort.CONFIDENCE_DESC, "").isEmpty())
    }

    @Test
    fun fileGroupingSectionKeysAreUniqueForSameNamedFiles() {
        // Regression: two files with the SAME name in different folders and the same
        // finding count produce the same section TITLE ("report.pdf · 1"). The section
        // `key` (used as the LazyColumn header key) must still be unique or Compose
        // crashes on a duplicate key.
        val a = FoundDocument("/tree/a/report.pdf", "report.pdf", ".pdf", 10, "10 B")
        val b = FoundDocument("/tree/b/report.pdf", "report.pdf", ".pdf", 10, "10 B")
        val findings = mapOf(
            a.path to fileFindings(a.path, a.name, listOf(finding("EMAIL", Confidence.MEDIUM, 70))),
            b.path to fileFindings(b.path, b.name, listOf(finding("EMAIL", Confidence.MEDIUM, 70))),
        )
        val flat = FindingsOrganizer.flatten(listOf(a, b), findings)
        val sections = FindingsOrganizer.organize(flat, FindingGroup.FILE, FindingSort.CONFIDENCE_DESC, "")
        assertEquals("both same-named files must appear as separate sections", 2, sections.size)
        val keys = sections.map { it.id }
        assertEquals("section keys must be unique despite identical titles", keys.size, keys.toSet().size)
    }

    @Test
    fun typeGroupingSectionKeysAreUnique() {
        val (docs, f) = fixture()
        val flat = FindingsOrganizer.flatten(docs, f)
        val keys = FindingsOrganizer.organize(flat, FindingGroup.TYPE, FindingSort.TYPE, "").map { it.id }
        assertEquals(keys.size, keys.toSet().size)
    }
}
