// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The photo pipeline's three defects, which share one root cause: the scan filtered its
 * results at INGEST against the level that happened to be selected at the time.
 *
 *  - **Cancellation destroyed everything.** Results were handed back only on return, so the
 *    only way out of a minutes-long OCR pass — navigating away, which cancels the
 *    composition scope — threw away every finding already produced. The user was punished
 *    for stopping.
 *  - **Reveal could land raw values on the wrong rows.** The revealed list is matched
 *    POSITIONALLY against the masked one, and both were filtered against the *live* level.
 *    Widen the level between scan and reveal and the revealed list is longer, so a masked
 *    SSN row shows another finding's plaintext. Narrow it and reveals silently no-op.
 *  - **A narrowed level was baked into the Insights record**, permanently — widening it
 *    later would need a re-OCR of the whole library to recover findings the scan had
 *    already seen.
 *
 * The fix is the same shape as the folder path: the scanner keeps every band, the level is
 * captured once per scan, and filtering happens at display. [PhotoScanState] and
 * [PhotoRow] are `internal` rather than private precisely so this is testable — the logic
 * is pure, and only its rendering is a `@Composable`.
 */
class PhotoScanPipelineTest {

    private fun finding(band: Confidence, ordinal: Int) = Finding(
        type = "SSN", validator = "ssn", confidence = band, confidenceScore = 90,
        line = ordinal + 1, masked = "449-**-****", matchText = "", rationale = "",
        verdict = "", ordinal = ordinal,
    )

    /** A photo result holding one finding of each band, as the scanner now stores it. */
    private fun photo(id: String, bands: List<Confidence>): PhotoScanner.PhotoResult {
        val findings = bands.mapIndexed { i, b -> finding(b, i) }
        return PhotoScanner.PhotoResult(
            id = id,
            label = "Photo $id",
            findings = FileFindings(
                path = "photo:$id", name = "Photo $id",
                findingCount = findings.size,
                high = findings.count { it.confidence == Confidence.HIGH },
                medium = findings.count { it.confidence == Confidence.MEDIUM },
                low = findings.count { it.confidence == Confidence.LOW },
                incomplete = false, error = "", findings = findings,
            ),
            ocrText = "SSN 449-87-4100",
        )
    }

    private val allBands = listOf(Confidence.HIGH, Confidence.MEDIUM, Confidence.LOW)

    // --- the level is captured, not read live ------------------------------------

    @Test
    fun theStateCarriesTheLevelTheScanRanAt() {
        // Not a live read: everything on the screen — which rows show, the counts, the
        // clean claim, and the reveal match — derives from this one captured value.
        val s = PhotoScanState(sensitivity = FindingSensitivity.HIGH_ONLY)
        assertEquals(FindingSensitivity.HIGH_ONLY, s.sensitivity)
    }

    @Test
    fun aRowsDisplayedSetIsTheStoredSetNarrowedToTheLevel() {
        val row = PhotoRow(photo("a", allBands))
        assertEquals(3, row.visibleFindings(FindingSensitivity.EVERYTHING).size)
        assertEquals(2, row.visibleFindings(FindingSensitivity.BALANCED).size)
        assertEquals(1, row.visibleFindings(FindingSensitivity.HIGH_ONLY).size)
        // The stored set is untouched, so widening the level needs no re-OCR.
        assertEquals(3, row.result.findings.findings.size)
    }

    @Test
    fun theHeaderCountAgreesWithTheRowsBeneathIt() {
        // They used to come from different places — `findingCount` off the stored result
        // for the header, the filtered list for the rows — so a narrowed level made the
        // card say "3 findings" above a single row.
        val row = PhotoRow(photo("a", allBands))
        FindingSensitivity.entries.forEach { level ->
            assertEquals(
                "header and rows must agree at $level",
                row.visibleFindings(level).size, row.visibleCount(level),
            )
        }
    }

    @Test
    fun aRowWithNothingAtThisLevelDropsOutOfTheList() {
        val s = PhotoScanState(
            results = listOf(PhotoRow(photo("a", listOf(Confidence.LOW)))),
            sensitivity = FindingSensitivity.HIGH_ONLY,
        )
        assertTrue(s.visibleResults.isEmpty())
        assertEquals(0, s.totalFindings)
        // …and comes back when the level widens, from the same state object.
        val widened = s.copy(sensitivity = FindingSensitivity.EVERYTHING)
        assertEquals(1, widened.visibleResults.size)
        assertEquals(1, widened.totalFindings)
    }

    @Test
    fun theTotalCountsOnlyWhatIsShown() {
        val s = PhotoScanState(
            results = listOf(PhotoRow(photo("a", allBands)), PhotoRow(photo("b", allBands))),
            sensitivity = FindingSensitivity.BALANCED,
        )
        assertEquals(4, s.totalFindings)
        assertEquals(6, s.results.sumOf { it.result.findings.findingCount })
    }

    @Test
    fun anAiUpRankSurvivesANarrowLevel() {
        // Same load-bearing order as the folder path: verdicts first, band filter second. A
        // medium finding the model raised to HIGH is exactly what the overlay is for, and
        // the reverse order would filter it out before the overlay could reach it.
        val medium = finding(Confidence.MEDIUM, 0)
        val result = PhotoScanner.PhotoResult(
            id = "a", label = "Photo a",
            findings = FileFindings(
                path = "photo:a", name = "Photo a", findingCount = 1,
                high = 0, medium = 1, low = 0, incomplete = false, error = "",
                findings = listOf(medium),
            ),
            ocrText = "x",
        )
        val row = PhotoRow(
            result = result,
            // Reveal is what enables the AI pass, so the raised finding is in `revealed`.
            revealed = listOf(medium.copy(matchText = "449-87-4100")),
            aiVerdicts = mapOf(
                medium.id to AIVerdict(
                    assessment = AIAssessment.HIGH_RISK, reason = "",
                    engineConfidence = Confidence.MEDIUM,
                    suggestedConfidence = Confidence.HIGH,
                ),
            ),
        )
        assertEquals(
            "the raised finding must be visible at HIGH_ONLY",
            1, row.visibleFindings(FindingSensitivity.HIGH_ONLY).size,
        )
    }

    // --- incremental accumulation (what cancellation keeps) ----------------------

    @Test
    fun eachPhotoIsFoldedInAsItArrives() {
        var s = PhotoScanState(isScanning = true, sensitivity = FindingSensitivity.EVERYTHING)
        s = s.withProgress(PhotoScanner.Progress(1, 3, 1, 0, photo("a", allBands)))
        assertEquals(1, s.results.size)
        assertEquals(1, s.scanned)
        s = s.withProgress(PhotoScanner.Progress(2, 3, 1, 1, null))   // no text in photo 2
        assertEquals("a textless photo adds no row", 1, s.results.size)
        assertEquals(1, s.noText)
        s = s.withProgress(PhotoScanner.Progress(3, 3, 2, 1, photo("c", allBands)))
        assertEquals(2, s.results.size)
        assertEquals(2, s.scanned)
    }

    @Test
    fun theProgressFractionTracksPhotosNotFindings() {
        assertEquals(0f, PhotoScanner.Progress(0, 4, 0, 0, null).fraction, 0f)
        assertEquals(0.5f, PhotoScanner.Progress(2, 4, 2, 0, null).fraction, 0f)
        assertEquals(1f, PhotoScanner.Progress(4, 4, 4, 0, null).fraction, 0f)
        // An empty pick must not divide by zero.
        assertEquals(0f, PhotoScanner.Progress(0, 0, 0, 0, null).fraction, 0f)
    }

    @Test
    fun stoppingKeepsEveryPhotoAlreadyScanned() {
        // The whole point of publishing incrementally. This is the state the cancel path
        // produces: partials kept, scanning off, and marked so nothing reads it as finished.
        var s = PhotoScanState(isScanning = true, sensitivity = FindingSensitivity.EVERYTHING)
        s = s.withProgress(PhotoScanner.Progress(1, 30, 1, 0, photo("a", allBands)))
        s = s.withProgress(PhotoScanner.Progress(2, 30, 2, 0, photo("b", allBands)))
        val stopped = s.copy(isScanning = false, hasScanned = true, wasCancelled = true)

        assertEquals("both photos survive the stop", 2, stopped.visibleResults.size)
        assertEquals(6, stopped.totalFindings)
        assertTrue(stopped.hasScanned)
        assertTrue(stopped.wasCancelled)
        assertFalse(stopped.isScanning)
    }

    @Test
    fun reMaskingKeepsTheLevelAndTheStoppedFlag() {
        // ON_STOP re-masks. If either were dropped, returning to the app would re-filter at
        // the wrong level, or present partial results as complete ones.
        val s = PhotoScanState(
            results = listOf(PhotoRow(photo("a", allBands), revealed = listOf(finding(Confidence.HIGH, 0)))),
            sensitivity = FindingSensitivity.BALANCED,
            wasCancelled = true,
            hasScanned = true,
        ).maskAll()
        assertEquals(FindingSensitivity.BALANCED, s.sensitivity)
        assertTrue(s.wasCancelled)
        assertTrue("and the revealed values must be gone", s.results.all { it.revealed == null })
    }

    // --- the wiring -------------------------------------------------------------

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }

    @Test
    fun theScannerNoLongerFiltersAtIngest() {
        val src = source("PhotoScanner.kt")
        assertFalse(
            "filtering at ingest bakes a level into the Insights record permanently",
            src.contains("filtering(sensitivity)"),
        )
        assertFalse(
            "and reveal must not filter either — it is matched positionally to the masked set",
            Regex("""fun reveal\([\s\S]{0,400}?filtering\(""").containsMatchIn(src),
        )
    }

    @Test
    fun theScanChecksForCancellationBeforeEachPhotosWork() {
        // Per PHOTO, and BEFORE the work: one photo's OCR plus engine call is the unit a
        // user waits on, and stopping must not pay for one more of them.
        val loop = source("PhotoScanner.kt")
            .substringAfter("uris.forEachIndexed { idx, uri ->")
            .substringBefore("onProgress(")
        assertTrue(loop.contains("currentCoroutineContext().ensureActive()"))
        assertTrue(
            "the check must come before the OCR call",
            loop.indexOf("ensureActive()") < loop.indexOf("ocrText(uri)"),
        )
    }

    @Test
    fun aCancelledPhotoScanIsNotRecorded() {
        // Same rule the folder path follows: a stopped scan is not a scan event, so it must
        // not enter Insights — otherwise a partial pass would look like a complete one in
        // the history and on Home.
        val src = source("PhotoScanScreen.kt")
        val catch = src.substringAfter("catch (cancelled: CancellationException)").substringBefore("\n            }")
        assertFalse("must not record", catch.contains("onScanRecorded"))
        assertTrue("must mark the state", catch.contains("wasCancelled = true"))
        assertTrue("and must rethrow, never swallow cancellation", catch.contains("throw cancelled"))
    }

    @Test
    fun thereIsAStopAffordanceAndBackMeansStop() {
        val src = source("PhotoScanScreen.kt")
        assertTrue(
            "a progress bar with no stop is what makes people force-quit",
            Regex("""TextButton\(onClick = onCancel\)""").containsMatchIn(src),
        )
        // Back while scanning must cancel rather than navigate: navigating away cancels the
        // composition scope, which would silently destroy the partial results.
        assertTrue(
            Regex("""BackHandler\(enabled = state\.isScanning\) \{ cancelScan\(\) \}""")
                .containsMatchIn(src),
        )
    }

    @Test
    fun aStoppedPhotoScanMakesNoCleanClaimAtAnyLevel() {
        val src = source("PhotoScanScreen.kt")
        val empty = src.substringAfter("if (state.visibleResults.isEmpty())").substringBefore("items(")
        // The stopped branches must be checked BEFORE the level's clean headline.
        val stopped = empty.indexOf("state.wasCancelled ->")
        val headline = empty.indexOf("state.sensitivity.cleanHeadline")
        assertTrue("both branches must exist", stopped >= 0 && headline > 0)
        assertTrue("stopped must win over the clean headline", stopped < headline)
    }

    @Test
    fun theResultsScreenReadsTheScansLevelNotTheLiveOne() {
        // ResultsState takes no sensitivity parameter any more: it reads state.sensitivity,
        // which is the level captured at scan start. A parameter would let a live value in.
        val sig = source("PhotoScanScreen.kt")
            .substringAfter("private fun ResultsState(").substringBefore(") {")
        assertFalse("no live level may be passed in", sig.contains("sensitivity"))
    }
}
