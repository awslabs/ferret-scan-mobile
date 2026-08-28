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
 * The engine's per-file coverage disclosure, and the leak it replaces.
 *
 * `mobile-shared/scan.go` has forwarded engine v2.4.0's `notExamined` all along; Android
 * dropped it at the JSON boundary and rendered the whole-run prose line instead. That line
 * is not a paraphrase of the same thing — MEASURED from the facade for the deflated-`.docx`
 * fixture, it is:
 *
 *     cannot parse: /var/…/payroll.docx: Text Extractor: no text extracted from .docx: no
 *     document body part was found in the archive, so document content was NOT scanned
 *
 * On a device that path is inside the app's own `no_backup/scan-import/` scratch directory.
 * So the file-detail screen — the surface a user trusts most — showed an internal absolute
 * path and the words "Text Extractor", and the exported PDF carried both to wherever it was
 * shared.
 *
 * The structured form fixes that AND makes one case tellable apart that the `incomplete`
 * boolean could not: "no body text (metadata still scanned)" means the file's details WERE
 * examined and may have produced the findings shown right above the caveat, so the generic
 * "nothing completed" wording contradicts them.
 */
class NotExaminedTest {

    private fun file(
        incomplete: Boolean = false,
        reason: String = "",
        causes: List<String> = emptyList(),
        error: String = "",
        findings: Int = 0,
    ) = FileFindings(
        path = "/tmp/a.docx", name = "a.docx",
        findingCount = findings, high = findings, medium = 0, low = 0,
        incomplete = incomplete, incompleteReason = reason,
        notExamined = causes.map { NotExaminedInfo(it) },
        error = error, findings = emptyList(),
    )

    // --- the cause taxonomy -----------------------------------------------------

    @Test
    fun everyCauseTheEngineDocumentsHasItsOwnSentence() {
        // A cause added upstream must not render as the generic fallback in silence. The
        // engine's documented set is mirrored on NotExaminedInfo, so this fails when the two
        // drift — which is the moment to write the new sentence.
        val generic = NotExaminedInfo("").sentence
        NotExaminedInfo.DOCUMENTED_CAUSES.forEach { cause ->
            assertFalse(
                "cause \"$cause\" falls through to the generic sentence",
                NotExaminedInfo(cause).sentence == generic,
            )
        }
        assertEquals("all seven documented causes", 7, NotExaminedInfo.DOCUMENTED_CAUSES.size)
    }

    @Test
    fun anUnknownOrEmptyCauseStillReadsAsASentence() {
        // The engine documents empty as "unknown", so it is a real value, not a bug — and a
        // blank caveat row is worse than a vague one.
        assertEquals("This file was not fully examined.", NotExaminedInfo("").sentence)
        assertEquals(
            "This file was not fully examined.",
            NotExaminedInfo("some cause invented in 2027").sentence,
        )
    }

    @Test
    fun noSentenceLeaksEngineVocabularyOrAPath() {
        // The whole point. None of these may read like a stack trace or name a file.
        (NotExaminedInfo.DOCUMENTED_CAUSES + listOf("", "unknown")).forEach { cause ->
            val s = NotExaminedInfo(cause).sentence
            assertFalse("\"$cause\" leaks a path separator: $s", s.contains("/"))
            assertFalse("\"$cause\" leaks engine vocabulary: $s", s.contains("Extractor"))
            assertTrue("\"$cause\" must be a sentence: $s", s.endsWith("."))
        }
    }

    @Test
    fun theMetadataCauseSaysTheOppositeOfTheOthers() {
        // The one that must NOT say "nothing was checked" — its findings are on the same
        // screen. This is the distinction the `incomplete` bool could not express at all.
        val metadata = NotExaminedInfo("no body text (metadata still scanned)").sentence
        assertTrue(metadata, metadata.contains("details were checked"))
        assertFalse(metadata, metadata.contains("nothing"))
    }

    // --- the per-file caveat ----------------------------------------------------

    @Test
    fun theHeadlineInvertsForTheMetadataCause() {
        assertEquals(
            "Only this file's details were checked — not its contents.",
            file(incomplete = true, causes = listOf("no body text (metadata still scanned)"))
                .coverageHeadline,
        )
        assertEquals(
            "Scan did not fully complete — results may be partial.",
            file(incomplete = true, causes = listOf("cannot parse")).coverageHeadline,
        )
    }

    @Test
    fun theStructuredCauseIsPreferredOverTheProseLine() {
        // Both present is the ordinary case — the facade sets incompleteReason AND
        // notExamined for the same file. The sentence must win.
        val f = file(
            incomplete = true,
            reason = "cannot parse: /var/tmp/x/payroll.docx: Text Extractor: no text extracted",
            causes = listOf("cannot parse"),
        )
        val explanation = requireNotNull(f.coverageExplanation)
        assertEquals(NotExaminedInfo("cannot parse").sentence, explanation)
        assertFalse("no path may reach the screen", explanation.contains("/var/tmp"))
        assertFalse("no engine vocabulary either", explanation.contains("Extractor"))
    }

    @Test
    fun theProseLineIsStillTheFallback() {
        // The engine's single-file path sets `incomplete` from validator conditions that
        // state no cause, so the fallback is load-bearing, not legacy. Those reasons do not
        // embed a path — "validator match budget exceeded: …" — which is why keeping them is
        // better than dropping the information.
        assertEquals(
            "validator match budget exceeded: ssn",
            file(incomplete = true, reason = "validator match budget exceeded: ssn")
                .coverageExplanation,
        )
    }

    @Test
    fun aFullyExaminedFileHasNothingToExplain() {
        // Better no line than an empty one.
        assertNull(file().coverageExplanation)
        assertNull(file(incomplete = true).coverageExplanation)
    }

    // --- coverage predicates ----------------------------------------------------

    @Test
    fun aStatedCauseAloneIsEnoughToDisqualifyAClean() {
        // The engine sets `incomplete` and `notExamined` INDEPENDENTLY, so a file could
        // arrive with a cause and incomplete = false. Then zero findings would read as a
        // clean bill of health for a file the engine says it did not examine. Consulting
        // both is cheap and only ever conservative. (iOS checks `incomplete` alone.)
        val f = file(incomplete = false, causes = listOf("file too large to scan"))
        assertTrue(f.notFullyExamined)
        assertFalse("must never be verified clean", f.isVerifiedClean)
    }

    @Test
    fun aFullyExaminedFileWithNoFindingsIsStillClean() {
        // The control: the extra condition must not swallow a real clean result.
        assertTrue(file().isVerifiedClean)
    }

    @Test
    fun aCausedFileCountsInTheDashboardsUnexaminedTier() {
        val f = file(causes = listOf("cannot read"))
        val s = ScanUiState(
            documents = listOf(FoundDocument(f.path, f.name, "docx", 10, "10 B")),
            findingsByPath = mapOf(f.path to f),
            contentScanCompleted = true,
        )
        assertEquals(0, s.cleanFiles)
        assertEquals(1, s.filesNotExaminedWithoutFindings)
    }

    // --- the exported report ----------------------------------------------------

    private fun summary(incomplete: List<ReportBuilder.IncompleteFile>) = ReportBuilder.Summary(
        folderName = "Downloads", filesScanned = 2, totalFindings = 0,
        filesWithFindings = 0, highRisk = 0,
        incompleteFiles = incomplete,
        sensitivity = FindingSensitivity.EVERYTHING,
    )

    @Test
    fun theReportCarriesTheSentenceNotTheProseLine() {
        val model = ReportBuilder.pdf(
            summary(listOf(ReportBuilder.IncompleteFile(
                "payroll.docx", NotExaminedInfo("cannot parse").sentence,
            ))),
            emptyList(),
            "Aug 27, 2026",
        )
        val line = model.incompleteLines.single()
        assertTrue(line, line.startsWith("payroll.docx — "))
        assertFalse("a PDF gets shared; no internal path may travel with it", line.contains("/"))
        assertFalse(line.contains("Extractor"))
    }

    @Test
    fun anEmptyReasonStillProducesAUsableLine() {
        // coverageExplanation is null for a file the engine gave neither a cause nor a
        // reason for — the report supplies its own generic line rather than a dangling dash.
        val model = ReportBuilder.pdf(
            summary(listOf(ReportBuilder.IncompleteFile("mystery.docx", ""))),
            emptyList(), "Aug 27, 2026",
        )
        assertEquals(listOf("mystery.docx — scan did not fully complete"), model.incompleteLines)
    }

    // --- the wiring -------------------------------------------------------------

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }

    @Test
    fun theDecodeTakesTheCauseAndDeliberatelyNotTheRest() {
        val src = source("Bridge.kt")
        assertTrue(
            "notExamined must be decoded at all — it was silently dropped here",
            src.contains("""notExamined = r.optJSONArray("notExamined")"""),
        )
        // Not decoding `detail` and `path` is the guarantee. `detail` is engine vocabulary
        // and `path` is the scratch copy's location; a field that is never decoded cannot be
        // rendered by a later change, which is stronger than a comment asking not to.
        val decode = src.substringAfter("""notExamined = r.optJSONArray("notExamined")""")
            .substringBefore("},")
        assertFalse("detail must not be decoded", decode.contains("\"detail\""))
        assertFalse("path must not be decoded", decode.contains("\"path\""))
        assertTrue("the cause is engine text like any other", decode.contains("safeString(\"cause\")"))
    }

    @Test
    fun theExportListsEveryNotFullyExaminedFileNotJustIncompleteOnes() {
        // A file whose scan ERRORED arrives with a non-empty error, incomplete = false and
        // zero findings, so keying this list on `incomplete` left it out — and the clean
        // claim is gated on the list being empty, so the PDF said "No sensitive data found."
        // over a folder where a scan had failed.
        val src = source("ReportExporter.kt")
        assertTrue(
            Regex("""\?\.takeIf \{ it\.notFullyExamined \}""").containsMatchIn(src),
        )
        assertTrue(
            "and the reason must be the mapped sentence",
            src.contains("it.coverageExplanation.orEmpty()"),
        )
        assertFalse(
            "never the prose line, which embeds an absolute path",
            src.contains("it.incompleteReason"),
        )
    }

    @Test
    fun theFacadeStillForwardsTheField() {
        // Cross-language guard: this whole port is dead code if the Go side stops sending it,
        // and a Kotlin test suite would not notice. The Go test that measures real engine
        // output is `TestNotExaminedIsForwardedPerFile`; this asserts the JSON contract it
        // pins still names the fields this decode reads.
        val go = requireNotNull(
            listOf(
                java.io.File("../../mobile-shared/scan.go"),
                java.io.File("mobile-shared/scan.go"),
                java.io.File("../../../../../../../mobile-shared/scan.go"),
            ).firstOrNull { it.isFile }?.readText(),
        ) { "mobile-shared/scan.go not found" }
        assertTrue(go.contains("""NotExamined []notExamined `json:"notExamined"`"""))
        assertTrue(go.contains("""Cause  string `json:"cause"`"""))
    }
}
