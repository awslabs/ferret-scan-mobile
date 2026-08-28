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
 * A scan the user STOPPED must never be announced as one that finished.
 *
 * The defect's mechanics: cancelling keeps the partial results (deliberately — the user
 * asked to stop, not to discard work), so `findingsByPath` is left non-empty and
 * [ScanUiState.hasScanned] is therefore true. Every surface that renders a completion
 * reads `hasScanned`, so all of them fired: the completion snackbar said "Scan complete",
 * the results bar showed the green "No sensitive data found", the Dashboard gauge swept
 * to "All Clear", and an exported PDF printed the clean claim in a document that outlives
 * the screen. Stopping during *enumeration* was worse still — the empty file list claimed
 * the folder held nothing scannable, a factual statement about a folder never fully read.
 *
 * [ScanUiState.wasCancelled] is the discriminator all of them now consult. Findings a
 * stopped scan DID produce are real and are kept; only claims about what was *not* found
 * are withdrawn, because unreached files are unknown, not clean.
 *
 * Tested through the pure surfaces — the state, [ThreatLevel.of], [ReportBuilder.pdf] —
 * with the `@Composable` wiring pinned by source-reading tests, the approach
 * [MaskedByDefaultUiTest] and [FalseCleanTest] already use for predicates that have no
 * JVM-testable seam.
 */
class StoppedScanHonestyTest {

    private fun finding(band: Confidence) = Finding(
        type = "SSN",
        validator = "ssn",
        confidence = band,
        confidenceScore = 90,
        line = 1,
        masked = "449-**-****",
        matchText = "",
        rationale = "",
        verdict = "",
    )

    /** A scanned file, with or without findings — a clean file still gets an entry. */
    private fun file(path: String, band: Confidence? = null): FileFindings {
        val findings = band?.let { listOf(finding(it)) } ?: emptyList()
        return FileFindings(
            path = path,
            name = path.substringAfterLast('/'),
            findingCount = findings.size,
            high = findings.count { it.confidence == Confidence.HIGH },
            medium = findings.count { it.confidence == Confidence.MEDIUM },
            low = findings.count { it.confidence == Confidence.LOW },
            incomplete = false,
            error = "",
            findings = findings,
        )
    }

    private fun stoppedState(vararg files: FileFindings) = ScanUiState(
        documents = files.map { FoundDocument(it.path, it.name, "txt", 10, "10 B") },
        findingsByPath = files.associateBy { it.path },
        // What cancelScan() publishes: detection off, results kept, completion NOT set.
        isDetecting = false,
        contentScanCompleted = false,
        wasCancelled = true,
    )

    // --- the premise ------------------------------------------------------------

    @Test
    fun aScanIsNotConsideredStoppedByDefault() {
        // The whole flag has to be opt-in: every ordinary scan constructs state without
        // mentioning it, so a default of `true` would caveat every clean result.
        assertFalse(ScanUiState().wasCancelled)
    }

    @Test
    fun aStoppedScanStillLooksLikeAScanThatRan() {
        // This is the defect's premise, not an aspiration: hasScanned is TRUE, so every
        // completion surface fires. Pinning it here means a future change to hasScanned
        // that quietly hid the symptom would be visible as a failure of this test rather
        // than as "the bug went away".
        val s = stoppedState(file("/tmp/a.txt", Confidence.HIGH))
        assertTrue("partial results make hasScanned true", s.hasScanned)
        assertTrue(s.hasFindings)
        assertFalse("but the scan never completed", s.contentScanCompleted)
    }

    @Test
    fun aStoppedScanThatFoundNothingYetAlsoLooksLikeAScanThatRan() {
        // The dangerous variant: files were scanned and were clean, so findingsByPath is
        // non-empty with zero findings — indistinguishable from a completed clean scan
        // on counts alone.
        val s = stoppedState(file("/tmp/a.txt"), file("/tmp/b.txt"))
        assertTrue(s.hasScanned)
        assertEquals(0, s.totalFindings)
    }

    @Test
    fun backgroundingTheAppDoesNotEraseTheCaveat() {
        // ON_STOP re-masks revealed values via maskAllValues(). If that dropped the flag,
        // returning to the app would present the same partial results as complete ones.
        val revealed = file("/tmp/a.txt", Confidence.HIGH).let {
            it.copy(findings = it.findings.map { f -> f.copy(matchText = "449-87-4100") })
        }
        assertTrue(stoppedState(revealed).maskAllValues().wasCancelled)
        // …and on the cheap no-op path too, which returns early.
        assertTrue(stoppedState(file("/tmp/a.txt")).maskAllValues().wasCancelled)
    }

    // --- the gauge --------------------------------------------------------------

    @Test
    fun aStoppedScanNeverEarnsTheAllClearGauge() {
        val s = stoppedState(file("/tmp/a.txt"), file("/tmp/b.txt"))
        assertEquals(
            "zero findings from a stopped scan is unknown, not clean",
            ThreatLevel.NOT_SCANNED, ThreatLevel.of(s),
        )
    }

    @Test
    fun findingsAStoppedScanDidProduceStillDriveTheirRealLevel() {
        // The downgrade is deliberately narrow. A high-risk finding found before the
        // stop is a fact, and burying it under "Not Scanned" would be its own dishonesty
        // — and would hide the one thing the user most needs to act on.
        assertEquals(
            ThreatLevel.CRITICAL,
            ThreatLevel.of(stoppedState(file("/tmp/a.txt", Confidence.HIGH))),
        )
        assertEquals(
            ThreatLevel.WARNING,
            ThreatLevel.of(stoppedState(file("/tmp/a.txt", Confidence.MEDIUM))),
        )
        assertEquals(
            ThreatLevel.LOW,
            ThreatLevel.of(stoppedState(file("/tmp/a.txt", Confidence.LOW))),
        )
    }

    @Test
    fun aCompletedCleanScanStillEarnsTheAllClearGauge() {
        // The control: the downgrade must not swallow a real clean verdict.
        val completed = ScanUiState(
            documents = listOf(FoundDocument("/tmp/a.txt", "a.txt", "txt", 10, "10 B")),
            findingsByPath = mapOf("/tmp/a.txt" to file("/tmp/a.txt")),
            contentScanCompleted = true,
        )
        assertEquals(ThreatLevel.CLEAN, ThreatLevel.of(completed))
    }

    @Test
    fun theCountOnlyLevelOverloadIsUnchanged() {
        // `from(counts)` also serves persisted records — the Home landing cards and the
        // home-screen widget — which have no notion of cancellation because a stopped
        // scan is never recorded in the first place. Handling the downgrade in `of()`
        // instead of adding an enum case is what keeps those surfaces untouched.
        assertEquals(ThreatLevel.CLEAN, ThreatLevel.from(true, 0, 0, 0))
        assertEquals(ThreatLevel.NOT_SCANNED, ThreatLevel.from(false, 0, 0, 0))
    }

    // --- the exported report ----------------------------------------------------

    private fun summary(
        stoppedEarly: Boolean,
        incomplete: List<ReportBuilder.IncompleteFile> = emptyList(),
    ) = ReportBuilder.Summary(
        folderName = "Downloads",
        filesScanned = 3,
        totalFindings = 0,
        filesWithFindings = 0,
        highRisk = 0,
        incompleteFiles = incomplete,
        stoppedEarly = stoppedEarly,
        // EVERYTHING isolates the stopped-scan rule from the sensitivity rules.
        sensitivity = FindingSensitivity.EVERYTHING,
    )

    @Test
    fun aStoppedScanIsNeverExportedAsACleanBillOfHealth() {
        val model = ReportBuilder.pdf(summary(stoppedEarly = true), emptyList(), "Aug 27, 2026")
        assertNull("a PDF outlives the screen — it must not carry a false clean claim",
            model.emptyMessage)
        assertNotNull("and it must say why instead", model.incompleteNote)
        assertTrue(
            "the caveat must name the cause, got: ${model.incompleteNote}",
            model.incompleteNote!!.contains("stopped before it finished"),
        )
    }

    @Test
    fun theStoppedCaveatStandsAloneBecauseUnreachedFilesCannotBeListed() {
        // Files an incomplete scan never OPENED produce no FileFindings at all, so unlike
        // the not-fully-read case there is nothing to enumerate. The note has to carry
        // the whole caveat by itself, or the "Incomplete" section renders empty.
        val model = ReportBuilder.pdf(summary(stoppedEarly = true), emptyList(), "Aug 27, 2026")
        assertTrue(model.incompleteLines.isEmpty())
        assertTrue(
            "so the note must state the consequence outright",
            model.incompleteNote!!.contains("undetected sensitive data"),
        )
    }

    @Test
    fun theSummaryLineSaysTheFileCountIsNotTheWholeFolder() {
        val model = ReportBuilder.pdf(summary(stoppedEarly = true), emptyList(), "Aug 27, 2026")
        assertTrue(
            "\"3 files scanned\" implies the folder held 3 files, got: ${model.summaryLine}",
            model.summaryLine.contains("3 files scanned (scan stopped early)"),
        )
    }

    @Test
    fun bothCaveatsAppearWhenAStoppedScanAlsoHitAnUnreadableFile() {
        // They are different facts: one file was opened and could not be fully read,
        // while the rest were never opened. Reporting only one understates the gap.
        val model = ReportBuilder.pdf(
            summary(
                stoppedEarly = true,
                incomplete = listOf(ReportBuilder.IncompleteFile("payroll.docx", "no body part")),
            ),
            emptyList(),
            "Aug 27, 2026",
        )
        assertNull(model.emptyMessage)
        val note = requireNotNull(model.incompleteNote)
        assertTrue("must mention the stop, got: $note", note.contains("stopped before it finished"))
        assertTrue("must mention the unread file, got: $note", note.contains("1 file"))
        assertEquals(listOf("payroll.docx — no body part"), model.incompleteLines)
        assertTrue(model.summaryLine.contains("(scan stopped early)"))
        assertTrue(model.summaryLine.contains("(1 not fully read)"))
    }

    @Test
    fun aCompletedScanReportsExactlyAsBefore() {
        // `stoppedEarly` defaults to false, so every existing caller and test keeps its
        // behaviour — including the legitimate clean claim.
        val model = ReportBuilder.pdf(summary(stoppedEarly = false), emptyList(), "Aug 27, 2026")
        assertEquals("No sensitive data found.", model.emptyMessage)
        assertNull(model.incompleteNote)
        assertFalse(model.summaryLine.contains("stopped"))
    }

    // --- the wiring -------------------------------------------------------------

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }

    @Test
    fun cancelPublishesTheFlagInTheSameEmissionAsTheCompletionEdge() {
        // Load-bearing: the UI watches the isDetecting true→false edge. If the flag were
        // published in a SECOND update, there would be a snapshot in which a stopped scan
        // is indistinguishable from a finished one — and that is the snapshot the
        // completion effect would read.
        val body = source("ScanViewModel.kt")
            .substringAfter("fun cancelScan()").substringBefore("\n    }")
        assertTrue(
            "isDetecting = false and wasCancelled = true must ship together",
            Regex("""_state\.update \{[^}]*isDetecting = false[^}]*wasCancelled = true[^}]*\}""")
                .containsMatchIn(body),
        )
    }

    @Test
    fun everyRunStartClearsTheFlag() {
        // A stale flag would caveat the NEXT scan's results — a false partial-warning is
        // less dangerous than a false all-clear, but it trains the user to ignore the
        // warning, which costs the same thing eventually.
        val vm = source("ScanViewModel.kt")
        listOf("fun selectDirectPath(", "fun reload(", "fun scanContents(")
            .forEach { entry ->
                val body = vm.substringAfter(entry).substringBefore("\n    }")
                assertTrue(
                    "$entry must clear wasCancelled as the run starts",
                    body.contains("wasCancelled = false"),
                )
            }
    }

    @Test
    fun finishingClearsTheFlagSoALateCancelCannotCaveatCompleteResults() {
        // Cancellation only takes effect at a suspension point, and there is none between
        // the last file and the completion update — so a cancel landing in that window
        // would otherwise leave a finished scan wearing a "you stopped this" warning.
        val vm = source("ScanViewModel.kt")
        assertTrue(
            "the completion updates must clear it",
            Regex("""contentScanCompleted = (true|if \(scanNow\) true else it\.contentScanCompleted),[\s\S]{0,400}?wasCancelled = false""")
                .findAll(vm).count() >= 2,
        )
    }

    @Test
    fun theCompletionEffectBranchesOnTheFlagBeforeAnnouncingAnything() {
        val main = source("MainActivity.kt")
        // The cancelled branch must come FIRST: the completed branch is reached only when
        // the scan was not stopped, so its wording needs no further guarding.
        val effect = main.substringAfter("LaunchedEffect(state.isDetecting)")
            .substringBefore("wasDetecting = state.isDetecting")
        val cancelledBranch = effect.substringBefore("} else if (")
        assertTrue(
            "the first branch must be the stopped one",
            Regex("""if \(wasDetecting && !state\.isDetecting && state\.wasCancelled\)""")
                .containsMatchIn(effect),
        )
        assertFalse(
            "a stopped scan may never be called complete",
            cancelledBranch.contains("Scan complete"),
        )
        assertFalse(
            "nor claim nothing sensitive is there",
            cancelledBranch.contains("no sensitive data found"),
        )
        assertTrue(
            "it must say the scan was stopped",
            cancelledBranch.contains("Scan stopped"),
        )
        // Auto-navigation is the other half of the lie: "stop" cannot mean "and now be
        // moved to a results dashboard". Only the explicit "View" action may navigate.
        assertFalse(
            "the stopped branch must not navigate on its own",
            Regex("""navigate\(Routes\.DASHBOARD\)""")
                .containsMatchIn(cancelledBranch.substringBefore("SnackbarResult.ActionPerformed")),
        )
    }

    @Test
    fun theResultsBarWithdrawsTheGreenAllClearWhenStopped() {
        // The snackbar is transient; this bar persists, so it is where a false all-clear
        // would sit on screen indefinitely.
        val bar = source("MainActivity.kt")
            .substringAfter("private fun ResultsSummaryBar(").substringBefore("\n}")
        assertTrue(
            "the zero-findings verdict must be gated on the flag",
            Regex("""state\.totalFindings == 0 && state\.wasCancelled""").containsMatchIn(bar),
        )
        // The green seal is what the user actually reads, so the stopped case must not
        // reach it.
        val stoppedCase = bar.substringAfter("state.totalFindings == 0 && state.wasCancelled")
            .substringBefore("} else if")
        assertFalse("no success green on a stopped scan", stoppedCase.contains("BrandSuccess"))
        assertTrue(
            "and the bar must carry the partial-coverage caveat",
            bar.contains("You stopped this scan"),
        )
    }

    @Test
    fun theEmptyFileListStopsClaimingTheFolderHasNothingScannable() {
        val main = source("MainActivity.kt")
        assertTrue(
            "the empty state must be told whether the enumeration was stopped",
            Regex("""NoDocuments\(\s*folderName = state\.folderName,[\s\S]{0,400}?stopped = state\.wasCancelled""")
                .containsMatchIn(main),
        )
        val empty = main.substringAfter("private fun NoDocuments(").substringBefore("\n}")
        assertTrue(
            "and must say what actually happened",
            empty.contains("Stopped before the folder was read"),
        )
        // The scan bar hides itself when there are no documents, so without this the
        // stopped-during-enumeration state has no way forward at all.
        assertTrue("the stopped state needs a way out", empty.contains("onRetry"))
    }

    @Test
    fun theDashboardCarriesTheCaveatNextToItsScopeLine() {
        val dash = source("DashboardScreen.kt")
        assertTrue(
            "the gauge's scope line must disclose the stop",
            Regex("""if \(state\.wasCancelled\)[\s\S]{0,300}?You stopped this scan""")
                .containsMatchIn(dash),
        )
        assertTrue(
            "and its accessibility description too — that is the node TalkBack lands on",
            Regex("""gaugeDescription[\s\S]{0,400}?state\.wasCancelled""").containsMatchIn(dash),
        )
    }

    @Test
    fun theExportMapsTheFlagOntoTheReportSummary() {
        assertTrue(
            "exportDataFrom must carry the stop into the report",
            Regex("""stoppedEarly = state\.wasCancelled""")
                .containsMatchIn(source("ReportExporter.kt")),
        )
    }
}
