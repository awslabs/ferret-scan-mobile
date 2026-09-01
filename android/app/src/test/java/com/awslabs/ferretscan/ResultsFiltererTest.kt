// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for the All Results filtering logic (the model behind Dashboard
 * deep-links + the Findings/Files filter chips). Covers finding-level narrowing
 * (type/confidence/verdict) and file-level health filters (clean/hide-clean/
 * high-risk/with-findings) + search.
 */
class ResultsFiltererTest {

    private fun finding(type: String, conf: Confidence, line: Int, verdict: String = "uncertain") = Finding(
        type = type, validator = type.lowercase(), confidence = conf, confidenceScore = 80,
        line = line, masked = "•••", matchText = "", rationale = "", verdict = verdict,
    )

    private fun doc(name: String) = FoundDocument("/x/$name", name, ".txt", 10, "10 B")

    private fun ff(path: String, name: String, fs: List<Finding>) = FileFindings(
        path = path, name = name, findingCount = fs.size,
        high = fs.count { it.confidence == Confidence.HIGH },
        medium = fs.count { it.confidence == Confidence.MEDIUM },
        low = fs.count { it.confidence == Confidence.LOW },
        incomplete = false, error = "", findings = fs,
    )

    // Fixture: card.csv (CREDIT_CARD high, EMAIL medium), notes.txt (clean),
    // logs.txt (EMAIL low).
    private val docs = listOf(doc("card.csv"), doc("notes.txt"), doc("logs.txt"))
    private val findingsByPath = mapOf(
        "/x/card.csv" to ff("/x/card.csv", "card.csv", listOf(
            finding("CREDIT_CARD", Confidence.HIGH, 12, verdict = "likely_real"),
            finding("EMAIL", Confidence.MEDIUM, 3),
        )),
        "/x/notes.txt" to ff("/x/notes.txt", "notes.txt", emptyList()),
        "/x/logs.txt" to ff("/x/logs.txt", "logs.txt", listOf(
            finding("EMAIL", Confidence.LOW, 40),
        )),
    )
    private val flat get() = FindingsOrganizer.flatten(docs, findingsByPath)

    // --- finding-level narrowing ---

    @Test
    fun filterByTypeKeepsOnlyThatType() {
        val out = ResultsFilterer.filterFindings(flat, ResultsFilter.findingsOfType("CREDIT_CARD"))
        assertEquals(1, out.size)
        assertEquals("CREDIT_CARD", out.first().finding.type)
    }

    @Test
    fun filterByConfidenceKeepsOnlyThatBand() {
        val out = ResultsFilterer.filterFindings(flat, ResultsFilter.findingsOfConfidence(Confidence.HIGH))
        assertEquals(1, out.size)
        assertTrue(out.all { it.finding.confidence == Confidence.HIGH })
    }

    @Test
    fun filterByVerdictKeepsOnlyThatVerdict() {
        // Constructed directly rather than via a factory: verdict filtering is reached in
        // production from a nav deep-link (Navigation.kt builds the filter itself), so the
        // behaviour is live even though no `findingsOfVerdict` helper exists.
        val out = ResultsFilterer.filterFindings(
            flat,
            ResultsFilter(ResultsMode.FINDINGS, verdict = "likely_real"),
        )
        assertEquals(1, out.size)
        assertEquals("CREDIT_CARD", out.first().finding.type)
    }

    @Test
    fun noNarrowingKeepsAllFindings() {
        assertEquals(3, ResultsFilterer.filterFindings(flat, ResultsFilter.allFindings()).size)
    }

    // --- file-level health filters ---

    @Test
    fun cleanOnlyKeepsZeroFindingFiles() {
        val rows = ResultsFilterer.fileRows(docs, findingsByPath, ResultsFilter.files(FileHealthFilter.CLEAN_ONLY))
        assertEquals(listOf("notes.txt"), rows.map { it.doc.name })
    }

    @Test
    fun highRiskKeepsOnlyFilesWithHighFindings() {
        val rows = ResultsFilterer.fileRows(docs, findingsByPath, ResultsFilter.files(FileHealthFilter.HIGH_RISK))
        assertEquals(listOf("card.csv"), rows.map { it.doc.name })
    }

    @Test
    fun withFindingsDropsCleanKeepsRest() {
        val rows = ResultsFilterer.fileRows(docs, findingsByPath, ResultsFilter.files(FileHealthFilter.WITH_FINDINGS))
        assertEquals(setOf("card.csv", "logs.txt"), rows.map { it.doc.name }.toSet())
    }

    @Test
    fun allFilesKeepsEverythingWorstFirst() {
        val rows = ResultsFilterer.fileRows(docs, findingsByPath, ResultsFilter.files(FileHealthFilter.ALL))
        // Worst-first: card.csv (1 high) before logs.txt (findings, no high) before notes.txt (clean).
        assertEquals(listOf("card.csv", "logs.txt", "notes.txt"), rows.map { it.doc.name })
    }

    // --- search ---

    @Test
    fun searchMatchesFileNameCaseAndDiacriticInsensitive() {
        val row = ResultFileRow(doc("Café-Report.txt"), null)
        assertTrue(ResultsFilterer.matchesSearch(row, "cafe"))
        assertTrue(ResultsFilterer.matchesSearch(row, "REPORT"))
        assertFalse(ResultsFilterer.matchesSearch(row, "invoice"))
        assertTrue("blank query matches everything", ResultsFilterer.matchesSearch(row, "  "))
    }

    // --- filter model ---

    @Test
    fun isNarrowedReflectsActiveFilters() {
        assertFalse(ResultsFilter.none.isNarrowed)
        assertTrue(ResultsFilter.findingsOfType("SSN").isNarrowed)
        assertTrue(ResultsFilter.findingsOfConfidence(Confidence.HIGH).isNarrowed)
        assertFalse(ResultsFilter.files(FileHealthFilter.ALL).isNarrowed)
        assertTrue(ResultsFilter.files(FileHealthFilter.CLEAN_ONLY).isNarrowed)
    }
}
