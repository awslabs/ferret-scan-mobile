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
 * What a zero-findings result is allowed to claim, on every surface.
 *
 * A clean claim has **two independent halves**, and every surface needs both:
 *
 *  - **coverage** — was the whole file actually read? ([FileFindings.isVerifiedClean])
 *  - **depth** — which confidence bands were reported?
 *    ([FindingSensitivity.cleanHeadline])
 *
 * Getting either wrong produces the same outcome: a green seal over data the app never
 * looked at. They had drifted apart because each surface spelled its own version of the
 * question inline — the file list, the detail screen, the Dashboard tiers, the Clean-only
 * filter and the export each had their own — so fixing one left the others lying.
 *
 * The behavioural half is tested through the pure predicates and counts; the `@Composable`
 * surfaces are pinned by source-reading tests, as [MaskedByDefaultUiTest] and
 * [FalseCleanTest] already do for logic with no JVM-testable seam.
 */
class CleanClaimTest {

    private fun finding(band: Confidence, ordinal: Int = 0) = Finding(
        type = "SSN", validator = "ssn", confidence = band, confidenceScore = 90,
        line = 1, masked = "449-**-****", matchText = "", rationale = "", verdict = "",
        ordinal = ordinal,
    )

    private fun file(
        path: String,
        bands: List<Confidence> = emptyList(),
        incomplete: Boolean = false,
        error: String = "",
    ): FileFindings {
        val findings = bands.mapIndexed { i, b -> finding(b, i) }
        return FileFindings(
            path = path, name = path.substringAfterLast('/'),
            findingCount = findings.size,
            high = findings.count { it.confidence == Confidence.HIGH },
            medium = findings.count { it.confidence == Confidence.MEDIUM },
            low = findings.count { it.confidence == Confidence.LOW },
            incomplete = incomplete, error = error, findings = findings,
        )
    }

    private fun state(
        vararg files: FileFindings,
        sensitivity: FindingSensitivity = FindingSensitivity.EVERYTHING,
        extraDocuments: List<String> = emptyList(),
    ) = ScanUiState(
        documents = (files.map { it.path } + extraDocuments)
            .map { FoundDocument(it, it.substringAfterLast('/'), "txt", 10, "10 B") },
        findingsByPath = files.associateBy { it.path },
        contentScanCompleted = true,
        sensitivity = sensitivity,
    )

    // --- cleanFiles: counted, not inferred --------------------------------------

    @Test
    fun anUnreadableFileIsNoLongerCountedGreen() {
        // `documents.size - filesWithHits` made "clean" mean "everything that isn't a
        // hit", which silently folded in every file the engine could not read. A folder of
        // undecodable documents produced a Dashboard reading "N clean".
        val s = state(
            file("/tmp/ok.txt"),
            file("/tmp/partial.docx", incomplete = true),
            file("/tmp/broken.pdf", error = "could not read"),
        )
        assertEquals("only the file that was actually read may count", 1, s.cleanFiles)
        assertEquals(2, s.filesNotFullyExamined)
        assertEquals(2, s.filesNotExaminedWithoutFindings)
    }

    @Test
    fun aFileWithFindingsAndAPartialReadIsNotCountedTwice() {
        // It is already represented in the findings tiers. Counting it in the amber tier as
        // well would make the File Health bar's segments sum to more than the file count.
        val s = state(file("/tmp/a.txt", listOf(Confidence.HIGH), incomplete = true))
        assertEquals(1, s.filesWithHits)
        assertEquals("present in the not-fully-read total…", 1, s.filesNotFullyExamined)
        assertEquals("…but NOT in the tier the bar draws", 0, s.filesNotExaminedWithoutFindings)
        assertEquals(0, s.cleanFiles)
    }

    @Test
    fun anEnumeratedFileWithNoResultIsNeitherCleanNorAFinding() {
        // A document with no scan result at all — the scan was stopped, or the file
        // appeared after it ran. Under subtraction it counted as clean.
        val s = state(file("/tmp/a.txt"), extraDocuments = listOf("/tmp/never-scanned.txt"))
        assertEquals(1, s.cleanFiles)
        assertEquals(1, s.filesWithNoResult)
    }

    @Test
    fun theFileHealthTiersStillPartitionTheScannedFiles() {
        // The bar's invariant: every scanned file lands in exactly one visible tier.
        val s = state(
            file("/tmp/high.txt", listOf(Confidence.HIGH)),
            file("/tmp/low.txt", listOf(Confidence.LOW)),
            file("/tmp/clean.txt"),
            file("/tmp/partial.docx", incomplete = true),
            extraDocuments = listOf("/tmp/never.txt"),
        )
        val tiers = s.filesWithHigh + s.filesWithFindingsNoHigh +
            s.filesNotExaminedWithoutFindings + s.cleanFiles + s.filesWithNoResult
        assertEquals(s.documents.size, tiers)
    }

    @Test
    fun narrowingTheLevelMovesAFileFromFindingsToCleanButNeverToUnexamined() {
        // A low-only file becomes clean at BALANCED — it WAS fully read, so green is
        // honest; the level caveat is what discloses the narrowing, not this tier.
        val lowOnly = file("/tmp/a.txt", listOf(Confidence.LOW))
        assertEquals(0, state(lowOnly).cleanFiles)
        assertEquals(1, state(lowOnly, sensitivity = FindingSensitivity.BALANCED).cleanFiles)
        assertEquals(0, state(lowOnly, sensitivity = FindingSensitivity.BALANCED).filesNotFullyExamined)
    }

    @Test
    fun aPartiallyReadFileStaysUnexaminedAtEveryLevel() {
        // Narrowing must not launder a coverage problem into a clean result: filtering
        // removes findings, never the caveat that the file was not fully read.
        val partial = file("/tmp/a.docx", listOf(Confidence.LOW), incomplete = true)
        FindingSensitivity.entries.forEach { level ->
            val s = state(partial, sensitivity = level)
            assertEquals("must never be clean at $level", 0, s.cleanFiles)
            assertEquals("must stay flagged at $level", 1, s.filesNotFullyExamined)
        }
    }

    // --- the Clean-only filter --------------------------------------------------

    @Test
    fun theCleanOnlyFilterNoLongerAdmitsFilesTheEngineCouldNotRead() {
        val docs = listOf(
            FoundDocument("/tmp/ok.txt", "ok.txt", "txt", 10, "10 B"),
            FoundDocument("/tmp/partial.docx", "partial.docx", "docx", 10, "10 B"),
        )
        val findings = mapOf(
            "/tmp/ok.txt" to file("/tmp/ok.txt"),
            "/tmp/partial.docx" to file("/tmp/partial.docx", incomplete = true),
        )
        val rows = ResultsFilterer.fileRows(
            docs, findings, ResultsFilter.files(FileHealthFilter.CLEAN_ONLY),
        )
        assertEquals(1, rows.size)
        assertEquals("/tmp/ok.txt", rows.single().doc.path)
    }

    @Test
    fun anUnscannedFileIsNotCleanEither() {
        // `findings == null` means no result at all, which is the strongest form of "we
        // don't know" and must not pass a clean filter.
        val row = ResultFileRow(FoundDocument("/tmp/a.txt", "a.txt", "txt", 10, "10 B"), null)
        assertFalse(row.isClean)
    }

    // --- the aggregate file list -------------------------------------------------

    @Test
    fun theDocumentListFilesAnUnreadableFileUnderItsOwnHeading() {
        fun bucketOf(f: FileFindings): String = DocumentOrganizer.organize(
            documents = listOf(FoundDocument(f.path, f.name, "txt", 10, "10 B")),
            findings = mapOf(f.path to f),
            group = DocGroupMode.FINDINGS,
            sort = DocSortMode.NAME,
            search = "",
        ).single().title.substringBefore(" ·")

        assertEquals("Clean", bucketOf(file("/tmp/a.txt")))
        assertEquals("Not fully scanned", bucketOf(file("/tmp/a.docx", incomplete = true)))
        assertEquals("Not fully scanned", bucketOf(file("/tmp/a.pdf", error = "boom")))
    }

    // --- the exported report ----------------------------------------------------

    private fun summary(
        sensitivity: FindingSensitivity,
        coverageCaveat: String? = null,
        incomplete: List<ReportBuilder.IncompleteFile> = emptyList(),
    ) = ReportBuilder.Summary(
        folderName = "Downloads", filesScanned = 3, totalFindings = 0,
        filesWithFindings = 0, highRisk = 0,
        incompleteFiles = incomplete,
        sensitivity = sensitivity,
        coverageCaveat = coverageCaveat,
    )

    @Test
    fun theReportsCleanClaimIsLevelAware() {
        val everything = ReportBuilder.pdf(
            summary(FindingSensitivity.EVERYTHING), emptyList(), "Aug 27, 2026",
        )
        assertEquals("No sensitive data found.", everything.emptyMessage)
        assertNull("nothing was withheld, so nothing to qualify", everything.emptyCaveat)

        val highOnly = ReportBuilder.pdf(
            summary(FindingSensitivity.HIGH_ONLY), emptyList(), "Aug 27, 2026",
        )
        assertEquals("No high-risk findings.", highOnly.emptyMessage)
        assertNotNull("and it must say what it did not look at", highOnly.emptyCaveat)
        assertTrue(highOnly.emptyCaveat!!.contains("Medium and low-confidence"))
    }

    @Test
    fun theReportStatesItsScopeEvenWhenItHasFindings() {
        // "12 findings" over a high-risk-only scan is a different statement than 12 out of
        // everything, so the scope belongs on the summary line, not only on a clean claim.
        val model = ReportBuilder.pdf(
            summary(FindingSensitivity.HIGH_ONLY, coverageCaveat = "9 of 12 detectors · high-risk findings only"),
            emptyList(),
            "Aug 27, 2026",
        )
        assertTrue(
            "got: ${model.summaryLine}",
            model.summaryLine.contains("(9 of 12 detectors · high-risk findings only)"),
        )
    }

    @Test
    fun theCoverageGatesStillOutrankTheLevel() {
        // The level makes the clean claim narrower; an unread file removes it entirely.
        // Both gates have to hold, and the coverage one wins.
        val model = ReportBuilder.pdf(
            summary(
                FindingSensitivity.EVERYTHING,
                incomplete = listOf(ReportBuilder.IncompleteFile("payroll.docx", "no body part")),
            ),
            emptyList(),
            "Aug 27, 2026",
        )
        assertNull(model.emptyMessage)
    }

    @Test
    fun theCsvCarriesTheScopeAsARowBecauseACsvGetsFilteredAndReshared() {
        val csv = ReportBuilder.csv(
            findings = emptyList(),
            coverageCaveat = "high-risk findings only",
        )
        val lines = csv.trim().lines()
        assertEquals("header plus one caveat row", 2, lines.size)
        assertTrue(lines[1].contains("(scan narrowed)"))
        assertTrue(lines[1].contains("high-risk findings only"))
    }

    @Test
    fun aFullScanAddsNoCsvCaveatRow() {
        assertEquals(1, ReportBuilder.csv(findings = emptyList()).trim().lines().size)
    }

    @Test
    fun theCsvCaveatRowHasTheSameWidthAsTheHeader() {
        // A short row shifts every cell after it in a spreadsheet.
        val lines = ReportBuilder.csv(
            findings = emptyList(), coverageCaveat = "low-confidence hidden",
        ).trim().lines()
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
        assertEquals(fields(lines[0]), fields(lines[1]))
    }

    // --- the wiring -------------------------------------------------------------

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }

    @Test
    fun noSurfaceStillSpellsTheCleanPredicateItself() {
        // The whole point of the shared predicate. If a surface re-derives "zero findings
        // means clean", it will drift again — that is exactly how these five ended up
        // disagreeing with one another.
        listOf("MainActivity.kt", "Sheets.kt", "DashboardScreen.kt", "DocumentOrganizer.kt",
            "AllResultsFilter.kt", "FindingViews.kt")
            .forEach { name ->
                val src = source(name)
                assertFalse(
                    "$name must not infer clean from a bare zero-findings test",
                    Regex("""findingCount == 0\s*(->|\))\s*[^\n]*[Cc]lean""").containsMatchIn(src),
                )
            }
    }

    @Test
    fun theScanBarIsThreeWayInPrecedenceOrder() {
        val bar = source("MainActivity.kt")
            .substringAfter("private fun ResultsSummaryBar(").substringBefore("\n}")
        // Stopped first (it invalidates everything), then unread files, then the level.
        val stopped = bar.indexOf("state.wasCancelled")
        val unread = bar.indexOf("notExamined > 0")
        val level = bar.indexOf("state.sensitivity.cleanHeadline")
        assertTrue("all three branches must exist", stopped >= 0 && unread > 0 && level > 0)
        assertTrue("stopped must be checked before unread files", stopped < unread)
        assertTrue("unread files must be checked before the level", unread < level)
        // Matched as a CALL, not as a bare string: the comment above the branch quotes the
        // old wording to explain why it went, and a test that forbids the string also
        // forbids the explanation.
        assertFalse(
            "the literal claim must no longer be rendered",
            bar.contains("Text(\"No sensitive data found\""),
        )
        assertTrue(
            "and the level's caveat must be shown with its headline",
            bar.contains("state.sensitivity.cleanCaveat"),
        )
    }

    @Test
    fun theFileDetailSealIsLevelAware() {
        val src = source("FindingViews.kt")
        assertTrue(
            "the per-file seal must come from the level, not a literal",
            src.contains("sensitivity.perFileCleanHeadline"),
        )
        assertFalse(
            "and not from a literal",
            src.contains("Notice(\"No sensitive data detected in this file.\""),
        )
    }

    @Test
    fun theDetailScreenReadsTheLevelFromStateNotSettings() {
        // `findings` handed to that screen was filtered by state.sensitivity. Reading the
        // level from `settings` instead would label a filtered file with a different
        // level's wording during the window before DataStore's first emission.
        val call = source("MainActivity.kt")
            .substringAfter("findings != null -> FileFindingsScreen(")
            .substringBefore("doc != null ->")
        assertTrue(call.contains("sensitivity = state.sensitivity"))
    }

    @Test
    fun theFileHealthBarHasTheUnexaminedTierAndKeepsItOutOfGreen() {
        val bar = source("DashboardScreen.kt")
            .substringAfter("private fun FileHealth(").substringBefore("\n}")
        assertTrue(
            "the tier must be built from the two unexamined counts",
            bar.contains("state.filesNotExaminedWithoutFindings + state.filesWithNoResult"),
        )
        assertTrue("it needs its own segment", bar.contains("notExamined > 0"))
        assertTrue("and its own legend entry", bar.contains("not fully examined"))
        // The a11y description drives the whole bar for TalkBack — a tier missing from it
        // is invisible to exactly the users who cannot see the segments.
        assertTrue(bar.contains("unknownPart"))
    }

    @Test
    fun theWidgetMakesNoClaimItCannotQualify() {
        val src = source("ScanWidget.kt")
        assertFalse(
            "the widget's snapshot carries no level, so it cannot say this",
            src.contains("Text(\"No sensitive data found\""),
        )
        assertTrue(src.contains("\"No findings recorded\""))
    }

    @Test
    fun bothFileRowsAreThreeWay() {
        listOf("MainActivity.kt" to "isVerifiedClean", "Sheets.kt" to "row.isClean")
            .forEach { (name, predicate) ->
                val src = source(name)
                assertTrue("$name must branch on $predicate", src.contains(predicate))
                assertTrue(
                    "$name needs the third state",
                    src.contains("\"Not fully scanned\""),
                )
            }
    }
}
