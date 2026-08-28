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

    /**
     * Named-argument [PhotoScanner.Progress] builder. Positional construction is how these
     * tests silently changed meaning when a counter was inserted — the compiler caught it
     * only because the types happened to differ.
     */
    private fun progress(
        done: Int,
        total: Int,
        scanned: Int = 0,
        noText: Int = 0,
        unreadable: Int = 0,
        scanFailed: Int = 0,
        result: PhotoScanner.PhotoResult? = null,
        cleanPhoto: PhotoScanner.CleanPhoto? = null,
    ) = PhotoScanner.Progress(
        done = done, total = total, scanned = scanned, noText = noText,
        unreadable = unreadable, scanFailed = scanFailed,
        result = result, cleanPhoto = cleanPhoto,
    )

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
        s = s.withProgress(progress(1, 3, scanned = 1, result = photo("a", allBands)))
        assertEquals(1, s.results.size)
        assertEquals(1, s.scanned)
        s = s.withProgress(progress(2, 3, scanned = 1, noText = 1))   // no text in photo 2
        assertEquals("a textless photo adds no row", 1, s.results.size)
        assertEquals(1, s.noText)
        s = s.withProgress(progress(3, 3, scanned = 2, noText = 1, result = photo("c", allBands)))
        assertEquals(2, s.results.size)
        assertEquals(2, s.scanned)
    }

    @Test
    fun theProgressFractionTracksPhotosNotFindings() {
        assertEquals(0f, progress(0, 4).fraction, 0f)
        assertEquals(0.5f, progress(2, 4, scanned = 2).fraction, 0f)
        assertEquals(1f, progress(4, 4, scanned = 4).fraction, 0f)
        // An empty pick must not divide by zero.
        assertEquals(0f, progress(0, 0).fraction, 0f)
    }

    @Test
    fun stoppingKeepsEveryPhotoAlreadyScanned() {
        // The whole point of publishing incrementally. This is the state the cancel path
        // produces: partials kept, scanning off, and marked so nothing reads it as finished.
        var s = PhotoScanState(isScanning = true, sensitivity = FindingSensitivity.EVERYTHING)
        s = s.withProgress(progress(1, 30, scanned = 1, result = photo("a", allBands)))
        s = s.withProgress(progress(2, 30, scanned = 2, result = photo("b", allBands)))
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

    // --- coverage arithmetic: five outcomes, none of them each other --------------

    @Test
    fun anUnreadablePhotoIsNotCountedAsTextless() {
        // "Read it, nothing in it" is a RESULT. "Could not read it" is a hole in the scan's
        // coverage. Reporting either as the other is a false statement about what was
        // examined — and the single counter reported a full-resolution decode failure
        // (commonly an OutOfMemoryError) to the user as a fact about the photo's contents.
        var s = PhotoScanState(isScanning = true)
        s = s.withProgress(progress(1, 2, unreadable = 1))
        s = s.withProgress(progress(2, 2, noText = 1, unreadable = 1))
        assertEquals(1, s.unreadable)
        assertEquals(1, s.noText)
        assertEquals("neither may be counted as scanned", 0, s.scanned)
    }

    @Test
    fun aPhotoWhoseScanFailedIsNeitherCleanNorTextless() {
        // The fifth outcome, and the dangerous one: the text WAS extracted, so the photo is
        // "scanned", but the engine call for it failed. Written as `(ff?.findingCount ?: 0)
        // == 0` it would become a CLEAN photo — a false clean produced by a null check.
        var s = PhotoScanState(isScanning = true)
        s = s.withProgress(progress(1, 1, scanned = 1, scanFailed = 1))
        assertEquals(1, s.scanFailed)
        assertTrue("must not become a clean photo", s.cleanPhotos.isEmpty())
        assertTrue("and must not become a findings row", s.results.isEmpty())
    }

    @Test
    fun everyRequestedPhotoIsAccountedFor() {
        // The identity that makes the coverage claim checkable: a photo in none of the
        // buckets is one the app has quietly lost, and its coverage is overstated by exactly
        // that many. Asserted over a pass containing all five outcomes.
        var s = PhotoScanState(isScanning = true)
        s = s.withProgress(progress(1, 5, scanned = 1, result = photo("a", allBands)))
        s = s.withProgress(progress(2, 5, scanned = 2, cleanPhoto = PhotoScanner.CleanPhoto("photo:h", "Photo 2")))
        s = s.withProgress(progress(3, 5, scanned = 2, noText = 1))
        s = s.withProgress(progress(4, 5, scanned = 2, noText = 1, unreadable = 1))
        s = s.withProgress(progress(5, 5, scanned = 3, noText = 1, unreadable = 1, scanFailed = 1))
        assertEquals("all five outcomes present", 5, s.accountedFor)
    }

    @Test
    fun aStoppedPassNeverInventsAReadFailure() {
        // Cancellation used to be swallowed by `runCatching`, which catches Throwable — so a
        // stop landing inside the OCR was counted as a photo we had read and found empty.
        // A stopped pass reports what it got to and attributes nothing it did not observe.
        var s = PhotoScanState(isScanning = true)
        s = s.withProgress(progress(1, 30, scanned = 1, result = photo("a", allBands)))
        val stopped = s.copy(isScanning = false, hasScanned = true, wasCancelled = true)
        assertEquals(0, stopped.unreadable)
        assertEquals(0, stopped.noText)
        assertEquals(0, stopped.scanFailed)
        assertEquals("only what it actually got to", 1, stopped.accountedFor)
    }

    @Test
    fun aCleanPhotoIdentityIsContentAddressedSoMergingTwiceCannotGrow() {
        // iOS pads with index-keyed `photo:clean:<n>` rows and its own source records that
        // re-running a device scan accumulated them and inflated "files scanned". A content
        // hash is idempotent, so the same photo twice is the same row.
        val clean = PhotoScanner.CleanPhoto(PhotoScanner.photoIdentity("ssn 449"), "Photo 1")
        val again = PhotoScanner.CleanPhoto(PhotoScanner.photoIdentity("ssn 449"), "Photo 7")
        assertEquals("the same content is the same identity", clean.identity, again.identity)
        assertTrue(clean.identity.startsWith("photo:"))
        assertEquals(1, setOf(clean.identity, again.identity).size)
    }

    @Test
    fun aPhotoWithTextAndNoFindingsIsStillReportedAsRead() {
        // The control: the new distinctions must not suppress a legitimate clean photo.
        var s = PhotoScanState(isScanning = true)
        s = s.withProgress(progress(1, 1, scanned = 1,
            cleanPhoto = PhotoScanner.CleanPhoto("photo:abc", "Photo 1")))
        assertEquals(1, s.cleanPhotos.size)
        assertEquals(0, s.unreadable)
        assertEquals(0, s.scanFailed)
        assertEquals(1, s.scanned)
    }

    // --- the wiring -------------------------------------------------------------

    /**
     * [src] with comment lines removed, for assertions that forbid a spelling.
     *
     * The comments here deliberately QUOTE the dangerous spellings to explain why they are
     * wrong, so a test that greps the raw text forbids its own explanation. Asserting against
     * code only is what lets the reasoning stay next to the code it protects.
     */
    private fun codeOnly(src: String): String = src.lineSequence()
        .filterNot { it.trimStart().startsWith("//") }
        .joinToString("\n")

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }

    @Test
    fun theOcrEdgeCapLeavesAWideMarginOverMlKitsGuidance() {
        // The cap is chosen with margin, not tuned — the detection cost of downscaling has not
        // been measured against real photos. ML Kit's guidance is >=1024x768 for small text, so
        // a cap below that would be trading findings for speed on the app's own say-so.
        assertTrue(
            "the cap must stay well above ML Kit's 1024x768 small-text guidance",
            PhotoScanner.MAX_OCR_EDGE >= 2048,
        )
    }

    @Test
    fun anEmptyReadRetriesAtFullResolution() {
        // What makes the downscale safe in a scanner. Without the retry, a photo whose text was
        // legible only at full size would read as "nothing in it" — a clean result the app
        // manufactured by looking at a smaller image than it had. With it, the residual risk is
        // only "found some text, missed some", never "missed everything".
        //
        // No JVM seam: BitmapFactory, ExifInterface and ML Kit are all android.jar stubs and
        // there is no Robolectric on the classpath, so the two-pass flow cannot be driven here.
        val recognize = codeOnly(
            source("PhotoScanner.kt")
                .substringAfter("private suspend fun recognize(uri: Uri): OcrOutcome")
                .substringBefore("private suspend fun recognizeBitmap"),
        )
        assertTrue("the bounded decode must be tried first", recognize.contains("decodeBounded(uri)"))
        assertTrue(
            "and only a completely empty read may fall through to full resolution",
            recognize.contains("if (outcome !is OcrOutcome.NoText) return outcome"),
        )
        assertTrue(
            "the fallback is the full-resolution path",
            recognize.contains("InputImage.fromFilePath(context, uri)"),
        )
        // A bounded decode that itself failed must still be reported as unreadable if the full
        // pass also fails — never as a photo we read and found empty.
        assertTrue(
            recognize.contains("""if (bounded == null) OcrOutcome.Unreadable("decode") else OcrOutcome.NoText"""),
        )
    }

    @Test
    fun theBoundedDecodeIsSampledNotShrunkAndHonoursRotation() {
        val decode = codeOnly(
            source("PhotoScanner.kt")
                .substringAfter("private fun decodeBounded(uri: Uri): Bitmap?")
                .substringBefore("private fun exifRotation"),
        )
        // inSampleSize decodes fewer pixels in the first place. Decoding full-size and then
        // scaling down would still allocate the 48 MB bitmap that causes the OOM — the saving
        // is memory as much as time.
        assertTrue("must decode fewer pixels, not shrink afterwards", decode.contains("inSampleSize"))
        assertTrue("bounds pass first", decode.contains("inJustDecodeBounds = true"))
        // EXIF rotation matters more than usual here: a sideways image reads as no text, which
        // under the retry above would cost a full-resolution pass on every rotated photo.
        assertTrue("rotation must be applied", decode.contains("exifRotation(uri)"))
        assertTrue("the bitmap must be released", source("PhotoScanner.kt").contains("bounded.recycle()"))
    }

    @Test
    fun theOutcomeIsDecidedInsideRecognizeNotByItsCaller() {
        // The near-miss that would have INVERTED this fix. `recognize` used to return
        // `String?`, and null already meant three different things: the decode failed, the
        // recognizer failed, or the photo genuinely had no text. Classifying "null" as
        // unreadable at the CALLER would therefore have marked every textless photo as one
        // the app could not read — the exact opposite of the intent.
        //
        // No JVM seam: ML Kit and android.net.Uri are android.jar stubs here and there is no
        // Robolectric on the classpath, so the branch itself cannot be driven. What is
        // checkable is that the distinction is made where the three causes are still
        // distinguishable.
        val src = source("PhotoScanner.kt")
        assertTrue(
            "recognize must return the outcome, not a nullable string",
            Regex("""private suspend fun recognize\(uri: Uri\): OcrOutcome""").containsMatchIn(src),
        )
        // Spans recognize + recognizeBitmap: the ML Kit call was extracted so the bounded and
        // full-resolution attempts share it, so the three causes are now decided across both.
        val recognize = src.substringAfter("private suspend fun recognize(uri: Uri): OcrOutcome")
            .substringBefore("private fun decodeBounded")
        assertTrue("a decode failure is unreadable", recognize.contains("""Unreadable("decode")"""))
        assertTrue("a recognizer failure is unreadable", recognize.contains("""Unreadable("recognizer")"""))
        assertTrue("blank text is a RESULT, not a failure", recognize.contains("OcrOutcome.NoText"))
        assertFalse(
            "the old collapsing spelling must be gone",
            recognize.contains("ifBlank { null }"),
        )
    }

    @Test
    fun cancellationIsRethrownRatherThanCountedAsAPhotoWeRead() {
        // `runCatching` catches Throwable, which includes CancellationException — so a stop
        // landing inside the OCR was swallowed and the photo counted as read-and-empty.
        val loop = source("PhotoScanner.kt")
            .substringAfter("uris.forEachIndexed { idx, uri ->")
            .substringBefore("onProgress(")
        assertFalse("must not swallow cancellation", loop.contains("runCatching { ocrText"))
        assertTrue(loop.contains("catch (cancelled: CancellationException)"))
        assertTrue(loop.contains("throw cancelled"))
    }

    @Test
    fun anEngineFailureIsNotSpelledAsACleanPhoto() {
        // The dangerous spelling: `(ff?.findingCount ?: 0) == 0` turns a failed engine call
        // into a clean photo. The null case must be its own branch, before any count test.
        val loop = codeOnly(
            source("PhotoScanner.kt")
                .substringAfter("val ff = scanExtractedText(")
                .substringBefore("onProgress("),
        )
        assertTrue("the null case needs its own branch", loop.contains("ff == null -> scanFailed++"))
        assertFalse(
            "and must never be folded into a count comparison",
            Regex("""ff\?\.findingCount""").containsMatchIn(loop),
        )
    }

    @Test
    fun anUnreadablePhotoIsNotCachedAsAPermanentVerdict() {
        // A decode failure is usually memory pressure, which is transient. Caching it would
        // mark the photo unreadable for the rest of the session, so a retry after the
        // pressure passed could never succeed. A cached EMPTY string, by contrast, is a real
        // result worth keeping — and must come back as NoText, not as a cache miss.
        val ocr = source("PhotoScanner.kt")
            .substringAfter("private suspend fun ocrText(uri: Uri): OcrOutcome")
            .substringBefore("\n    }")
        assertTrue("a cached empty read is NoText", ocr.contains("if (it.isEmpty()) OcrOutcome.NoText"))
        assertTrue(
            "Unreadable must not be written to the cache",
            Regex("""is OcrOutcome\.Unreadable -> \{\}""").containsMatchIn(ocr),
        )
    }

    @Test
    fun theSummaryNamesEachCauseAsItself() {
        val src = source("PhotoScanScreen.kt")
        assertTrue(src.contains("read, nothing in them"))
        assertTrue(src.contains("couldn't be read"))
        assertTrue(src.contains("couldn't be scanned"))
        // The clean claim must carry the coverage half as well as the level half: photos the
        // pass could not examine mean it covers fewer photos than the user picked.
        assertTrue(
            "a clean claim must disclose photos it could not check",
            src.contains("state.unreadable + state.scanFailed"),
        )
    }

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
