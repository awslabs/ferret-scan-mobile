// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.resume

/**
 * On-device photo/OCR scan — the Android counterpart of iOS `PhotoOCRScanner`.
 *
 * For each picked image: extract text on-device with **ML Kit Text Recognition v2**
 * (bundled Latin model — no network, no INTERNET permission), write the text to a
 * per-photo scratch file under [Context.noBackupFilesDir], scan it with the engine,
 * and delete the scratch — the same materialize → scan → delete lifecycle and
 * at-rest posture as file scans. Photos never leave the device; the extracted text
 * touches disk only for the duration of the engine call.
 *
 * A finding's identity is a CONTENT hash (`photo:<FNV-1a of OCR text>`), not the
 * display label, so distinct photos never collide in the Insights dedup and
 * re-scanning the same image dedups. Reveal re-scans the CACHED OCR text (no re-OCR
 * drift). OCR text is cached per image-bytes hash for the session only (in memory,
 * wiped on background) — the [PhotoScanCache].
 *
 * Note: the on-device AI second opinion (iOS `verifyWithAI` / `aiVerdicts`) is NOT
 * ported here — Android's AI overlay is backlog #15; this is the core pipeline, the
 * same way the folder scan shipped before AI.
 */
class PhotoScanner(private val context: Context) {

    /** One scanned photo: its findings and the OCR text it was scanned from. */
    data class PhotoResult(
        val id: String,               // stable per-session id (index-based label key)
        val label: String,            // "Photo 1"
        val findings: FileFindings,   // path = photo:<hash> identity, name = label
        // The OCR text, kept IN MEMORY only (never written to disk beyond the
        // transient scratch) so Reveal can re-scan the exact same text — re-running
        // OCR would drift and break finding-id matching.
        val ocrText: String,
        // Where the picture can be read again, so its findings screen can show it once
        // the user reveals. A HANDLE, not the image: the decoded picture exists only
        // while it is on screen (FindingPreview), so holding this costs no photo content.
        // Null when the photo did not come from a content URI (tests, synthetic rows).
        val uri: Uri? = null,
        // Its album in words ("Internal storage › DCIM › Camera"), when the media store
        // says. Live-session only: never written into an Insights record.
        val place: String? = null,
        // The photo's own file name ("IMG_2041.jpg"), sanitized, when the provider says.
        // Live-session only, like [place].
        val fileName: String? = null,
    )

    /**
     * What reading one photo produced. Three outcomes, because a scanner must never report
     * a hole in its coverage as a result: [Unreadable] means the photo's contents are
     * UNKNOWN, [NoText] means it was read and there was nothing in it to scan.
     */
    internal sealed interface OcrOutcome {
        data class Text(val text: String) : OcrOutcome
        /**
         * Read successfully; there was no text in it.
         *
         * A plain `object`, not a `data object`. For a singleton, identity equality is already
         * the correct and only equality, so the generated `equals`/`hashCode` add nothing —
         * and the cast temporary inside that generated `equals` is what CodeQL reported as an
         * unread local variable (java/local-variable-is-never-read, alert #7) attributed to
         * this file. Less generated code is the better answer than dismissing an alert about
         * it. `when (outcome) { OcrOutcome.NoText -> … }` is unaffected.
         */
        object NoText : OcrOutcome
        /** [cause] is for the log/counters only — never shown; it names our failure, not the user's. */
        data class Unreadable(val cause: String) : OcrOutcome
    }

    /** The outcome of scanning a batch of picked photos. */
    data class ScanOutcome(
        // Photos that had findings, at EVERY confidence band. Filtering happens at
        // DISPLAY time (see PhotoScanState.sensitivity), like the folder path — so the
        // Insights record holds the whole result and a later widening of the level does
        // not need a re-OCR of the library.
        val results: List<PhotoResult>,
        val scanned: Int,                 // photos whose text was extracted (OCR succeeded)
        // Read successfully, no text in them. NOT the same as unreadable — see OcrOutcome.
        val noText: Int,
        // Could not be read at all: the image would not decode (commonly memory pressure on
        // a full-resolution photo) or ML Kit's recognizer failed. Their contents are UNKNOWN.
        val unreadable: Int = 0,
        // Text WAS extracted, but the engine call for it failed — scratch dir, write, or an
        // undecodable engine response. Its own bucket rather than folded into `unreadable`,
        // because "we read the photo but could not scan the text" is a different fact, and
        // rolling it into either neighbour would state something we did not observe.
        val scanFailed: Int = 0,
        // Photos that were read and scanned cleanly. Carried so a caller can account for
        // every requested photo, and so a merged device scan can represent them as real
        // rows rather than inferring them by subtraction.
        val cleanPhotos: List<CleanPhoto> = emptyList(),
    )

    /**
     * A photo that was read and scanned and held nothing.
     *
     * CONTENT-addressed, using the same [photoIdentity] hash a findings row would get — not
     * an index. iOS pads its results with index-keyed `photo:clean:<n>` rows and records in
     * its own source that re-running a device scan accumulated them and inflated the
     * "files scanned" count, worked around by stripping all prior photo rows first. A
     * content-addressed identity is idempotent, so merging the same photo twice cannot grow
     * anything and Android does not acquire that bug.
     */
    data class CleanPhoto(val identity: String, val label: String)

    /**
     * Published after each photo, so the caller can accumulate results AS THEY ARRIVE.
     *
     * This exists for cancellation: OCR over a library is minutes, and a scan that only
     * handed back its results on return meant stopping threw away every finding already
     * produced — the user punished for stopping. The counters are cumulative so a
     * cancelled scan's partial state is complete and consistent without the return value.
     */
    data class Progress(
        val done: Int,
        val total: Int,
        val scanned: Int,
        val noText: Int,
        val unreadable: Int = 0,
        val scanFailed: Int = 0,
        /** The photo just scanned, if it had findings; null otherwise. */
        val result: PhotoResult?,
        /** Set when the photo just scanned was read and clean. */
        val cleanPhoto: CleanPhoto? = null,
    ) {
        val fraction: Float get() = if (total == 0) 0f else done.toFloat() / total
    }

    private val cache = PhotoScanCache()
    // Monotonic per-scan generation, folded into each result's id so ids from two
    // different scan batches can never collide (a stale in-flight reveal from batch N
    // then can't match any row in batch N+1).
    private var generation = 0

    /**
     * OCR + scan each [uris] photo. Returns the outcome; [onProgress] is called after
     * every photo with the cumulative counters and that photo's result, so the caller can
     * publish incrementally. Runs entirely off the main thread.
     *
     * CANCELLABLE, and the cancellation point is per PHOTO — the granularity that matters,
     * because one photo's OCR plus engine call is the unit of work a user waits on. A
     * cancelled scan throws, so everything the caller has already accumulated from
     * [onProgress] is what survives; nothing is returned and nothing is discarded.
     */
    suspend fun scan(
        uris: List<Uri>,
        checks: List<String>,
        onProgress: (Progress) -> Unit,
    ): ScanOutcome = withContext(Dispatchers.IO) {
        val gen = ++generation
        val results = ArrayList<PhotoResult>()
        val cleanPhotos = ArrayList<CleanPhoto>()
        var scanned = 0
        var noText = 0
        var unreadable = 0
        var scanFailed = 0
        uris.forEachIndexed { idx, uri ->
            // Before the work, not after: stopping must not pay for one more photo's OCR.
            currentCoroutineContext().ensureActive()
            val info = photoInfo(uri)
            val label = FindingSource.photoLabel(idx, info.takenAtMillis)
            // NOT runCatching. It catches Throwable, which includes CancellationException —
            // so a stop landing inside the OCR was swallowed and the photo was then counted
            // as one we had read and found empty, attributing a coverage hole to a read
            // result we never observed. Cancellation is rethrown; everything else (chiefly
            // OutOfMemoryError from decoding a full-resolution image) is what it says it is:
            // a photo we could not read.
            val outcome = try {
                ocrText(uri)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Throwable) {
                OcrOutcome.Unreadable("decode")
            }
            var produced: PhotoResult? = null
            var clean: CleanPhoto? = null
            when (outcome) {
                is OcrOutcome.Unreadable -> unreadable++
                OcrOutcome.NoText -> noText++
                is OcrOutcome.Text -> {
                    scanned++
                    val identity = photoIdentity(outcome.text)
                    // Unfiltered: the display applies the level (PhotoScanState.sensitivity),
                    // so what is recorded to Insights is the complete result.
                    val ff = scanExtractedText(outcome.text, identity, label, checks, showMatch = false)
                    when {
                        // The engine call failed after the text was extracted. Its own
                        // bucket, and deliberately NOT written as `(ff?.findingCount ?: 0)
                        // == 0`: that spelling turns an engine failure into a clean photo,
                        // which is the false-clean defect this whole area exists to prevent.
                        ff == null -> scanFailed++
                        ff.findingCount > 0 -> {
                            // A per-RESULT unique id (scan generation + position), so a stale
                            // in-flight reveal from a previous scan can never match a row in a
                            // fresh scan (index-only ids repeat across scans and would collide).
                            produced = PhotoResult("g$gen-$idx", label, ff, outcome.text, uri, info.place, info.fileName)
                            results += produced
                        }
                        else -> {
                            clean = CleanPhoto(identity, label)
                            cleanPhotos += clean
                        }
                    }
                }
            }
            onProgress(
                Progress(
                    done = idx + 1, total = uris.size, scanned = scanned, noText = noText,
                    unreadable = unreadable, scanFailed = scanFailed,
                    result = produced, cleanPhoto = clean,
                ),
            )
        }
        ScanOutcome(results, scanned, noText, unreadable, scanFailed, cleanPhotos)
    }

    /**
     * Re-scan a single photo's CACHED OCR text with raw values revealed
     * (`showMatch=true`), returning the revealed findings in the SAME order as the
     * masked scan (deterministic — the engine sorts stably). Null on failure. No re-OCR —
     * the text is the exact text the masked scan used.
     *
     * Deliberately UNFILTERED, matching what [scan] stores. The revealed list is matched
     * POSITIONALLY against the stored masked list, so both sides must be the same set; the
     * display filter is then applied identically to whichever of the two is on screen.
     * Filtering here against a live level was a real hazard: widen the level between scan
     * and reveal and the revealed list is longer than the displayed one, so raw values land
     * on the wrong rows — a masked SSN row showing another finding's plaintext.
     */
    suspend fun reveal(
        photo: PhotoResult,
        checks: List<String>,
    ): List<Finding>? = withContext(Dispatchers.IO) {
        if (photo.ocrText.isBlank()) return@withContext null
        scanExtractedText(photo.ocrText, photo.findings.path, photo.label, checks, showMatch = true)
            ?.findings
    }

    /** When a photo was taken and which album holds it, as far as the media store says. */
    private data class PhotoInfo(val takenAtMillis: Long?, val place: String?, val fileName: String? = null)

    /**
     * Read [uri]'s date and album. Best-effort and never fatal: a provider that answers
     * none of these columns (the photo picker answers no RELATIVE_PATH) gives a photo
     * labelled by number alone, which is what every photo was before.
     *
     * DATE_TAKEN (milliseconds) first, DATE_MODIFIED (seconds) second: a screenshot or a
     * downloaded image has no DATE_TAKEN, and its file date is still a date the user can
     * match against their gallery.
     */
    private fun photoInfo(uri: Uri): PhotoInfo {
        if (uri.scheme != "content") return PhotoInfo(null, null)
        return runCatching {
            context.contentResolver.query(uri, null, null, null, null)?.use { c ->
                if (!c.moveToFirst()) return@use null
                fun long(col: String): Long? = c.getColumnIndex(col).takeIf { it >= 0 }
                    ?.takeUnless { c.isNull(it) }?.let { c.getLong(it) }?.takeIf { it > 0 }
                fun string(col: String): String? = c.getColumnIndex(col).takeIf { it >= 0 }
                    ?.takeUnless { c.isNull(it) }?.let { c.getString(it) }
                val taken = long(android.provider.MediaStore.MediaColumns.DATE_TAKEN)
                    ?: long(android.provider.MediaStore.MediaColumns.DATE_MODIFIED)?.times(1000)
                PhotoInfo(
                    taken,
                    FindingSource.photoBreadcrumb(string(android.provider.MediaStore.MediaColumns.RELATIVE_PATH)),
                    // DISPLAY_NAME is answered by the media store AND the photo picker, so
                    // a picked photo, which has no album, still has a name.
                    FindingSource.photoFileName(string(android.provider.MediaStore.MediaColumns.DISPLAY_NAME)),
                )
            }
        }.getOrNull() ?: PhotoInfo(null, null)
    }

    /** Drop the session OCR cache (call when leaving the screen / on background). */
    fun clearCache() = cache.clear()

    // MARK: - Pipeline

    /**
     * The OCR text for [uri], via the session cache (keyed by image bytes). A cached
     * empty string means "no text found" — so textless photos also skip re-OCR.
     * Content-keyed: an edited photo has different bytes → fresh OCR.
     */
    private suspend fun ocrText(uri: Uri): OcrOutcome {
        // If we can't hash the bytes (unreadable), OCR without caching.
        val bytesHash = cache.imageHash(context, uri) ?: return recognize(uri)
        // A cached EMPTY string means "we read this photo and it had no text" — a real
        // result worth not re-OCR'ing. Mapping it back to NoText rather than to a null that
        // the caller re-reads as "unreadable" is what keeps the cache from corrupting the
        // coverage arithmetic on the second pass over the same photo.
        cache.get(bytesHash)?.let {
            return if (it.isEmpty()) OcrOutcome.NoText else OcrOutcome.Text(it)
        }
        val outcome = recognize(uri)
        // Deliberately NOT caching Unreadable. A decode failure is usually memory pressure,
        // which is transient — caching it would mark the photo permanently unreadable for
        // the session, so a retry after the pressure passes could never succeed.
        when (outcome) {
            is OcrOutcome.Text -> cache.put(bytesHash, outcome.text)
            OcrOutcome.NoText -> cache.put(bytesHash, "")
            is OcrOutcome.Unreadable -> {}
        }
        return outcome
    }

    /**
     * Run ML Kit OCR on the image at [uri]. Bundled Latin model — on-device.
     *
     * Each failure mode gets its own answer. This used to return `String?`, which collapsed
     * THREE different things into one null — a decode failure, a recognizer failure, and a
     * photo that genuinely has no text in it — so the caller could not tell "we could not
     * read this" from "we read it and there was nothing". The first is a hole in the scan's
     * coverage; the second is a result. Reporting either as the other is a false statement
     * about what was examined.
     *
     * Tries a DOWNSCALED decode first (see [decodeBounded]), then the original image if that
     * found no text at all. See [MAX_OCR_EDGE] for the size reasoning and [recognizeBitmap]
     * for why the retry is what makes the downscale safe in a scanner.
     */
    private suspend fun recognize(uri: Uri): OcrOutcome {
        val bounded = decodeBounded(uri)
        if (bounded != null) {
            val outcome = try {
                recognizeBitmap(InputImage.fromBitmap(bounded, 0))
            } finally {
                bounded.recycle()
            }
            // Any text at all means the downscale was fine for this image. Only a completely
            // empty read is worth paying for a second, full-resolution pass — which bounds
            // the residual risk of downscaling to "found some text, missed some", never to
            // "missed everything because the text was too small to see".
            if (outcome !is OcrOutcome.NoText) return outcome
        }
        // Full resolution: either the bounded decode failed, or it read nothing. This is the
        // path that can OOM on a large image, which is why it is no longer the first thing
        // tried for every photo.
        val full = runCatching { InputImage.fromFilePath(context, uri) }.getOrNull()
            ?: return if (bounded == null) OcrOutcome.Unreadable("decode") else OcrOutcome.NoText
        return recognizeBitmap(full)
    }

    /** The ML Kit call itself, shared by the bounded and full-resolution attempts. */
    private suspend fun recognizeBitmap(image: InputImage): OcrOutcome {
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        return try {
            suspendCancellableCoroutine { cont: CancellableContinuation<OcrOutcome> ->
                recognizer.process(image)
                    .addOnSuccessListener {
                        cont.resume(
                            if (it.text.isBlank()) OcrOutcome.NoText else OcrOutcome.Text(it.text),
                        )
                    }
                    .addOnFailureListener { cont.resume(OcrOutcome.Unreadable("recognizer")) }
            }
        } finally {
            recognizer.close()   // native resources — always release
        }
    }

    /**
     * Decode [uri] with its long edge capped at [MAX_OCR_EDGE], honouring EXIF rotation.
     * Null when the image cannot be decoded at all.
     *
     * `InputImage.fromFilePath` decodes at FULL resolution — internally
     * `MediaStore.Images.Media.getBitmap`, which for a rotated photo holds two complete
     * bitmaps live while it rotates. A 12 MP JPEG is ~48 MB as ARGB_8888, so that single call
     * was both the dominant cost of a photo scan and the source of the OutOfMemoryError that
     * used to be reported as "no text found".
     *
     * `inSampleSize` decodes fewer pixels in the first place rather than shrinking afterwards,
     * so the peak allocation is the SMALL bitmap — the saving is memory as much as time.
     */
    private fun decodeBounded(uri: Uri): Bitmap? = runCatching {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        context.contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, bounds)
        }
        val longEdge = maxOf(bounds.outWidth, bounds.outHeight)
        if (longEdge <= 0) return@runCatching null
        // Powers of two only: BitmapFactory rounds down to one anyway, so computing it
        // explicitly keeps the decoded size predictable.
        var sample = 1
        while (longEdge / (sample * 2) >= MAX_OCR_EDGE) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        val decoded = context.contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, opts)
        } ?: return@runCatching null
        // EXIF rotation must be applied, or a portrait photo taken in landscape orientation
        // reaches the recognizer sideways and reads as no text — which under the retry above
        // would silently cost a second full-resolution pass on every such photo.
        val rotation = exifRotation(uri)
        if (rotation == 0) decoded else rotate(decoded, rotation)
    }.getOrNull()

    /**
     * The image's EXIF rotation in degrees, or 0 when absent or unreadable.
     *
     * `android.media.ExifInterface` (framework, InputStream constructor since API 24 — minSdk
     * here is 26) rather than `androidx.exifinterface`. The AndroidX version exposes
     * `rotationDegrees` directly and handles more container formats, but it is a new
     * third-party dependency in an app that ships a THIRD-PARTY attribution file, and the
     * orientation tag on a camera JPEG is exactly what the framework class already reads.
     */
    private fun exifRotation(uri: Uri): Int = runCatching {
        val orientation = context.contentResolver.openInputStream(uri)?.use {
            ExifInterface(it).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } ?: ExifInterface.ORIENTATION_NORMAL
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90
            ExifInterface.ORIENTATION_ROTATE_180 -> 180
            ExifInterface.ORIENTATION_ROTATE_270 -> 270
            else -> 0
        }
    }.getOrDefault(0)

    private fun rotate(src: Bitmap, degrees: Int): Bitmap {
        val m = Matrix().apply { postRotate(degrees.toFloat()) }
        val out = Bitmap.createBitmap(src, 0, 0, src.width, src.height, m, true)
        if (out !== src) src.recycle()
        return out
    }

    /**
     * Write [text] to a per-scan scratch file under noBackupFilesDir, scan it, and
     * delete the scratch — one photo's text on disk at a time, never persisted.
     * `path` = the content [identity] (for Insights dedup); `name` = the display
     * [label]. Returns null if the scratch write or scan fails.
     */
    private fun scanExtractedText(
        text: String, identity: String, label: String, checks: List<String>, showMatch: Boolean,
    ): FileFindings? {
        // Unique per call (UUID, not just nanoTime — concurrent reveals could collide
        // on a coarse clock). All under the SCRATCH_PREFIX so a launch-time reaper can
        // purge any dir orphaned by a process kill mid-scan (see PhotoScanner.reapScratch).
        val dir = File(context.noBackupFilesDir, "$SCRATCH_PREFIX${java.util.UUID.randomUUID()}")
        val file = File(dir, "$label.txt")
        return try {
            if (!dir.mkdirs()) return null
            file.writeText(text)
            val r = Scanner.scanOrNull(listOf(file.absolutePath), checks, showMatch)?.firstOrNull()
                ?: return null
            // Re-key to the content identity + display label (the engine keyed it by
            // the scratch path, which is disposable and must never surface).
            r.copy(path = identity, name = label)
        } catch (_: Exception) {
            null
        } finally {
            dir.deleteRecursively()
        }
    }

    companion object {
        /** The Insights folder-path key photo scans are recorded under (iOS parity). */
        const val INSIGHTS_FOLDER_PATH = "photos://scan"

        /**
         * The longest edge, in pixels, an image is decoded to before OCR.
         *
         * ML Kit's own guidance is that text should be at least 16x16 px and that an image
         * should be at least 1024x768 for small text, so 2560 keeps a wide margin: a
         * 4000x3000 photo comes down to 2560x1920 — about 2.4x fewer pixels to decode and
         * recognize — while text that was 16 px stays above 10 px.
         *
         * Chosen with margin rather than tuned. The detection cost of downscaling has NOT
         * been measured against real photos, which is precisely why [recognize] retries at
         * full resolution on an empty read: that bounds the risk to "found some text, missed
         * some" instead of "missed everything", without needing a number nobody has measured.
         */
        // A plain `val`, deliberately not `const`. A `const val` is inlined at every call
        // site, so the test that guards this floor (`MAX_OCR_EDGE >= 2048`) folded into a
        // compile-time constant and CodeQL reported it as a useless comparison
        // (java/constant-comparison, alert #8) — correctly, for the code as written. The
        // guard is not useless: it fails if someone lowers the cap below ML Kit's guidance.
        // Reading it as a field keeps the comparison a real runtime test, and const-ness
        // bought nothing here — it is read only from Kotlin, never from an annotation or a
        // `when` branch that would require a constant.
        val MAX_OCR_EDGE = 2560

        /** Prefix for per-scan OCR scratch dirs under noBackupFilesDir. */
        const val SCRATCH_PREFIX = "scan-ocr-"

        /**
         * Delete any OCR scratch dirs left behind by a process that was killed mid-
         * scan (crash / low-memory kill) before its `finally` could clean up — so no
         * scanned plaintext text is present at launch. Mirrors the SafImporter
         * `scan-import` purge in MainActivity.onCreate. Best-effort.
         */
        fun reapScratch(context: Context) {
            runCatching {
                context.noBackupFilesDir.listFiles { f -> f.isDirectory && f.name.startsWith(SCRATCH_PREFIX) }
                    ?.forEach { it.deleteRecursively() }
            }
        }

        /**
         * The [PhotoRef] for each row in [results], for the Insights record: the first
         * photo's handle and name per identity (a row stands for every photo holding
         * the same text; one handle is enough to open it again).
         */
        fun refsOf(results: List<PhotoResult>): Map<String, PhotoRef> {
            val out = LinkedHashMap<String, PhotoRef>()
            for (r in results) {
                val uri = r.uri?.toString() ?: continue
                out.putIfAbsent(r.findings.path, PhotoRef(uri, r.fileName))
            }
            return out
        }

        /** Content identity for a photo's OCR text: `photo:<FNV-1a-64 hex>`. */
        fun photoIdentity(text: String): String = "photo:${fnv1a(text)}"

        /**
         * Deterministic FNV-1a 64-bit hash of a string, matching iOS
         * `PhotoOCRScanner.stableHash`. Kept as a name here because a photo's identity
         * contract is documented in terms of it; the implementation is shared with
         * Insights' coverage key — see [stableHash].
         */
        fun fnv1a(s: String): String = stableHash(s)
    }
}
