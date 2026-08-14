// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import android.net.Uri
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.Dispatchers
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

    /** One scanned photo: its findings + the thumbnail bytes and the OCR text. */
    data class PhotoResult(
        val id: String,               // stable per-session id (index-based label key)
        val label: String,            // "Photo 1"
        val thumbnail: Uri,           // the picked image Uri (for display only)
        val findings: FileFindings,   // path = photo:<hash> identity, name = label
        // The OCR text, kept IN MEMORY only (never written to disk beyond the
        // transient scratch) so Reveal can re-scan the exact same text — re-running
        // OCR would drift and break finding-id matching.
        val ocrText: String,
    )

    /** The outcome of scanning a batch of picked photos. */
    data class ScanOutcome(
        val results: List<PhotoResult>,   // photos that had findings (findingCount > 0)
        val scanned: Int,                 // photos with extractable text (OCR succeeded)
        val noText: Int,                  // photos with no text / undecodable
    )

    private val cache = PhotoScanCache()
    // Monotonic per-scan generation, folded into each result's id so ids from two
    // different scan batches can never collide (a stale in-flight reveal from batch N
    // then can't match any row in batch N+1).
    private var generation = 0

    /**
     * OCR + scan each [uris] photo. Returns the outcome; per-photo progress is
     * reported via [onProgress] (0..1). Runs entirely off the main thread. Refuses
     * (returns an empty outcome) — the caller guards all-detectors-disabled first.
     */
    suspend fun scan(
        uris: List<Uri>,
        checks: List<String>,
        hideLowConfidence: Boolean,
        onProgress: (Float) -> Unit,
    ): ScanOutcome = withContext(Dispatchers.IO) {
        val gen = ++generation
        val results = ArrayList<PhotoResult>()
        var scanned = 0
        var noText = 0
        uris.forEachIndexed { idx, uri ->
            val label = "Photo ${idx + 1}"
            val text = runCatching { ocrText(uri) }.getOrNull()
            if (text.isNullOrBlank()) {
                noText++
            } else {
                scanned++
                val identity = photoIdentity(text)
                val ff = scanExtractedText(text, identity, label, checks, showMatch = false)
                    ?.let { if (hideLowConfidence) it.filteringLowConfidence() else it }
                if (ff != null && ff.findingCount > 0) {
                    // A per-RESULT unique id (scan generation + position), so a stale
                    // in-flight reveal from a previous scan can never match a row in a
                    // fresh scan (index-only ids repeat across scans and would collide).
                    results += PhotoResult("g$gen-$idx", label, uri, ff, text)
                }
            }
            onProgress((idx + 1).toFloat() / uris.size)
        }
        ScanOutcome(results, scanned, noText)
    }

    /**
     * Re-scan a single photo's CACHED OCR text with raw values revealed
     * (`showMatch=true`), returning the revealed findings in the SAME order as the
     * masked scan (deterministic — the engine sorts stably). Applies the same
     * low-confidence filter the display used so the revealed set matches 1:1. Null
     * on failure. No re-OCR — the text is the exact text the masked scan used.
     */
    suspend fun reveal(
        photo: PhotoResult,
        checks: List<String>,
        hideLowConfidence: Boolean,
    ): List<Finding>? = withContext(Dispatchers.IO) {
        if (photo.ocrText.isBlank()) return@withContext null
        val ff = scanExtractedText(photo.ocrText, photo.findings.path, photo.label, checks, showMatch = true)
            ?.let { if (hideLowConfidence) it.filteringLowConfidence() else it }
        ff?.findings
    }

    /** Drop the session OCR cache (call when leaving the screen / on background). */
    fun clearCache() = cache.clear()

    // MARK: - Pipeline

    /**
     * The OCR text for [uri], via the session cache (keyed by image bytes). A cached
     * empty string means "no text found" — so textless photos also skip re-OCR.
     * Content-keyed: an edited photo has different bytes → fresh OCR.
     */
    private suspend fun ocrText(uri: Uri): String? {
        // If we can't hash the bytes (unreadable), OCR without caching.
        val bytesHash = cache.imageHash(context, uri) ?: return recognize(uri)
        cache.get(bytesHash)?.let { return it.ifEmpty { null } }
        val text = recognize(uri).orEmpty()
        cache.put(bytesHash, text)
        return text.ifEmpty { null }
    }

    /** Run ML Kit OCR on the image at [uri]. Bundled Latin model — on-device. */
    private suspend fun recognize(uri: Uri): String? {
        val image = runCatching { InputImage.fromFilePath(context, uri) }.getOrNull() ?: return null
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        return try {
            val text = suspendCancellableCoroutine { cont: CancellableContinuation<String?> ->
                recognizer.process(image)
                    .addOnSuccessListener { cont.resume(it.text.ifBlank { null }) }
                    .addOnFailureListener { cont.resume(null) }
            }
            text
        } finally {
            recognizer.close()   // native resources — always release
        }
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

        /** Content identity for a photo's OCR text: `photo:<FNV-1a-64 hex>`. */
        fun photoIdentity(text: String): String = "photo:${fnv1a(text)}"

        /**
         * Deterministic FNV-1a 64-bit hash of a string (stable across launches,
         * unlike Kotlin's hashCode). Uses ULong so the offset basis / prime read as
         * their true unsigned values, matching iOS `PhotoOCRScanner.stableHash`
         * (UInt64 with wrapping multiply). Rendered as lowercase hex with no leading
         * zeros — identical to Swift's `String(h, radix: 16)`.
         */
        fun fnv1a(s: String): String {
            var h = 14695981039346656037uL       // FNV-1a 64-bit offset basis
            val prime = 1099511628211uL          // FNV-1a 64-bit prime
            for (b in s.toByteArray(Charsets.UTF_8)) {
                h = (h xor (b.toUByte().toULong())) * prime   // ULong multiply wraps mod 2^64
            }
            return h.toString(16)
        }
    }
}
