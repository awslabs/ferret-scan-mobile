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
 * The false-clean defect: a file the engine could not read comes back with **zero
 * findings and an EMPTY error**, so nothing but `incomplete` distinguishes it from a
 * genuinely clean file. Before this, the UI drew the amber "did not fully complete"
 * caveat and a green "No sensitive data detected" together — a user reads the green
 * seal — and the exported report repeated the clean claim with no qualification at all.
 *
 * The reproducing shape, per the issue: a real DEFLATED zip with no
 * `word/document.xml`, named `.docx`. It returns `findingCount: 0`, `error: ""`,
 * `incomplete: true` for a file that demonstrably contains an SSN. The compression is
 * load-bearing — plain text in a `.docx` hits the engine's raw-text fallback and DOES
 * produce a finding, so it does not reproduce the dangerous case.
 *
 * These are behavioural tests over the pure decode and the pure report builders. The
 * on-screen gate lives in a `@Composable`, so it is pinned by
 * [theViewGateRequiresAllThreeConditions] reading the source — the same approach
 * [MaskedByDefaultUiTest] takes, and for the same reason: a Compose predicate has no
 * JVM-testable seam.
 */
class FalseCleanTest {

    // --- the data source: the decode must carry `incompleteReason` ---------------

    private val falseCleanJson = """
        {"results":[{
          "path":"/tmp/payroll.docx",
          "name":"payroll.docx",
          "findingCount":0,
          "high":0,"medium":0,"low":0,
          "incomplete":true,
          "incompleteReason":"no document body part was found in the archive",
          "error":"",
          "findings":[]
        }]}
    """.trimIndent()

    @Test
    fun theDecodeCarriesTheEngineReason() {
        val decoded = Scanner.decode(falseCleanJson)
        assertNotNull("a well-formed response must decode", decoded)
        val f = decoded!!.single()
        assertTrue("the file is incomplete", f.incomplete)
        assertEquals("no document body part was found in the archive", f.incompleteReason)
        // The shape that makes this dangerous: no findings AND no error.
        assertEquals(0, f.findingCount)
        assertEquals("", f.error)
    }

    @Test
    fun theReasonIsNeutralizedLikeEveryOtherEngineString() {
        // The engine builds the reason by interpolating the scanned path, so it is
        // untrusted display text — it goes through the same sanitizing as a file name.
        val spoofed = """
            {"results":[{"path":"/tmp/a.docx","name":"a.docx","findingCount":0,
              "high":0,"medium":0,"low":0,"incomplete":true,
              "incompleteReason":"could not read invoice‮gnp.exe",
              "error":"","findings":[]}]}
        """.trimIndent()
        val f = Scanner.decode(spoofed)!!.single()
        assertFalse(
            "a bidi override must not survive into the reason",
            f.incompleteReason.contains('‮'),
        )
        assertTrue(f.incompleteReason.endsWith("invoicegnp.exe"))
    }

    @Test
    fun anAbsentReasonDecodesToEmptyNotNull() {
        // An older facade, or an engine that gave no reason. The caveat falls back to
        // generic wording rather than rendering "null".
        val noReason = falseCleanJson.replace(
            "\"incompleteReason\":\"no document body part was found in the archive\",", "",
        )
        assertEquals("", Scanner.decode(noReason)!!.single().incompleteReason)
    }

    // --- the export: the clean claim must be gated ------------------------------

    private fun summary(incomplete: List<ReportBuilder.IncompleteFile>) = ReportBuilder.Summary(
        folderName = "Downloads",
        filesScanned = 3,
        totalFindings = 0,
        filesWithFindings = 0,
        highRisk = 0,
        incompleteFiles = incomplete,
        // This file owns the COVERAGE half of a clean claim; EVERYTHING isolates it from
        // the level half, which FindingSensitivityTest and CleanClaimTest own.
        sensitivity = FindingSensitivity.EVERYTHING,
    )

    @Test
    fun thePdfStillClaimsCleanWhenTheScanActuallyCompleted() {
        // The control case. Gating on `incomplete` must not suppress a legitimate
        // clean result — a security app has to state that explicitly.
        val model = ReportBuilder.pdf(summary(emptyList()), emptyList(), "Aug 20, 2026")
        assertEquals("No sensitive data found.", model.emptyMessage)
        assertNull(model.incompleteNote)
    }

    @Test
    fun thePdfDropsTheCleanClaimWhenAnyFileWasNotRead() {
        val model = ReportBuilder.pdf(
            summary(listOf(ReportBuilder.IncompleteFile("payroll.docx", "no document body part"))),
            emptyList(),
            "Aug 20, 2026",
        )
        assertNull("an unqualified clean claim over a partial scan is a false negative", model.emptyMessage)
        assertNotNull(model.incompleteNote)
        assertEquals(listOf("payroll.docx — no document body part"), model.incompleteLines)
    }

    @Test
    fun thePdfSummaryQualifiesTheFileCount() {
        // "3 files scanned" overstated coverage when one of them was never read.
        val model = ReportBuilder.pdf(
            summary(listOf(ReportBuilder.IncompleteFile("payroll.docx", "too large"))),
            emptyList(),
            "Aug 20, 2026",
        )
        assertTrue(
            "the summary must say how many were not fully read, got: ${model.summaryLine}",
            model.summaryLine.contains("3 files scanned (1 not fully read)"),
        )
    }

    @Test
    fun anIncompleteFileWithNoReasonStillGetsALine() {
        val model = ReportBuilder.pdf(
            summary(listOf(ReportBuilder.IncompleteFile("mystery.docx", ""))),
            emptyList(),
            "Aug 20, 2026",
        )
        assertEquals(listOf("mystery.docx — scan did not fully complete"), model.incompleteLines)
    }

    @Test
    fun theCsvNoLongerLosesAnUnreadableFileEntirely() {
        // The worst half: the CSV emits a row per FINDING, so a file with zero findings
        // produced no row at all and vanished from the report rather than carrying a
        // caveat. An absent row reads as "nothing was found in it".
        val csv = ReportBuilder.csv(
            findings = emptyList(),
            incompleteFiles = listOf(ReportBuilder.IncompleteFile("payroll.docx", "no body part")),
        )
        val lines = csv.trim().lines()
        assertEquals("header plus one caveat row", 2, lines.size)
        assertTrue("the file must be named", lines[1].contains("payroll.docx"))
        assertTrue("and marked as not scanned", lines[1].contains("(not fully scanned)"))
        assertTrue("with the engine's reason", lines[1].contains("no body part"))
    }

    @Test
    fun theCsvCaveatRowHasTheSameColumnCountAsTheHeader() {
        // A short row silently shifts every cell after it in a spreadsheet, which would
        // put the reason under "Confidence". Counting commas outside quotes is the
        // check that actually matters here.
        val csv = ReportBuilder.csv(
            findings = emptyList(),
            incompleteFiles = listOf(ReportBuilder.IncompleteFile("a,b.docx", "reason, with comma")),
        )
        val lines = csv.trim().lines()
        fun fields(line: String): Int {
            var n = 1
            var inQuotes = false
            var i = 0
            while (i < line.length) {
                val c = line[i]
                when {
                    c == '"' && inQuotes && i + 1 < line.length && line[i + 1] == '"' -> i++
                    c == '"' -> inQuotes = !inQuotes
                    c == ',' && !inQuotes -> n++
                }
                i++
            }
            return n
        }
        assertEquals("caveat row must match the header width", fields(lines[0]), fields(lines[1]))
    }

    // --- the on-screen gate -----------------------------------------------------

    @Test
    fun theViewGateRequiresAllThreeConditions() {
        val src = listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/FindingViews.kt"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/FindingViews.kt"),
        ).firstOrNull { it.isFile }?.readText()
        requireNotNull(src) { "FindingViews.kt not found" }

        // The gate now goes through the shared predicate rather than spelling the three
        // conditions out here, so that every surface asking "is this file clean?" asks the
        // same question. Only the CALL needs a source assertion; the predicate's content is
        // ordinary data and is asserted below.
        assertTrue(
            "the clean notice must be gated on the shared clean predicate",
            Regex("""if \(file\.isVerifiedClean\)""").containsMatchIn(src),
        )
        assertFalse(
            "and must not re-spell the conditions inline, which is how surfaces drifted",
            src.contains("file.findings.isEmpty() && file.error.isEmpty()"),
        )
        // And the caveat must still say WHY — but through coverageExplanation, which maps
        // the engine's structured cause to a sentence and keeps the prose line only as a
        // fallback. Rendering `incompleteReason` directly is the defect that replaced:
        // measured, it is an absolute path inside the app's own cache plus engine
        // vocabulary. The fallback behaviour itself is asserted in NotExaminedTest.
        assertTrue(
            "the incomplete notice must surface coverageExplanation",
            src.contains("file.coverageExplanation"),
        )
        assertFalse(
            "and must not render the engine's prose line directly",
            src.contains("file.incompleteReason"),
        )
    }

    @Test
    fun theSharedCleanPredicateRequiresAllThreeConditions() {
        // What the source-reading test above used to assert by regex, now asserted as
        // behaviour: zero findings is necessary but NOT sufficient, and `incomplete` is the
        // load-bearing condition — a file the engine could not read comes back with zero
        // findings and an EMPTY error, so nothing else distinguishes it from a clean one.
        fun file(count: Int, incomplete: Boolean, error: String) = FileFindings(
            path = "/tmp/a.docx", name = "a.docx",
            findingCount = count, high = 0, medium = 0, low = count,
            incomplete = incomplete, error = error, findings = emptyList(),
        )
        assertTrue(file(0, incomplete = false, error = "").isVerifiedClean)
        assertFalse("a partial read is not clean", file(0, incomplete = true, error = "").isVerifiedClean)
        assertFalse("an error is not clean", file(0, incomplete = false, error = "boom").isVerifiedClean)
        assertFalse("findings are not clean", file(1, incomplete = false, error = "").isVerifiedClean)

        // And the inverse predicate the amber tiers key on.
        assertTrue(file(0, incomplete = true, error = "").notFullyExamined)
        assertTrue(file(0, incomplete = false, error = "boom").notFullyExamined)
        assertFalse(file(0, incomplete = false, error = "").notFullyExamined)
    }
}
