// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import android.content.res.AssetFileDescriptor
import android.provider.OpenableColumns
import android.net.Uri
import java.io.File

/**
 * A session-only, in-memory cache of OCR text keyed by the image's content bytes —
 * the Android counterpart of iOS `PhotoScanCache`. OCR is the slow step (seconds per
 * image), so re-scanning the same photos skips the ML Kit pass. An empty cached
 * string records "no text found", so textless photos also skip re-OCR.
 *
 * Scan-derived content ⇒ **in-memory only, never persisted**, dropped when the photo
 * screen is left or the app is backgrounded (same lifetime class as revealed values).
 * Content-keyed ⇒ staleness is impossible: an edited photo has different bytes → a
 * different key → fresh OCR. The engine scan itself is never cached (detector
 * settings can change between runs).
 *
 * Bounded to [MAX_ENTRIES] (LRU-ish: oldest inserted evicted first) so a large
 * multi-select can't grow the cache without limit.
 */
class PhotoScanCache {
    // insertion-ordered so eviction drops the oldest first
    private val map = LinkedHashMap<String, String>()

    @Synchronized
    fun get(imageHash: String): String? = map[imageHash]

    @Synchronized
    fun put(imageHash: String, text: String) {
        map.remove(imageHash)              // refresh recency
        map[imageHash] = text
        while (map.size > MAX_ENTRIES) {
            val oldest = map.keys.firstOrNull() ?: break
            map.remove(oldest)
        }
    }

    @Synchronized
    fun clear() = map.clear()

    /**
     * A content hash of the image at [uri]: its first [HASH_SAMPLE_BYTES] plus its TRUE
     * total size. Null when the bytes cannot be read, or when the provider will not
     * report a size — see below, because that null is deliberate.
     *
     * The cache is content-addressed, with no path or name in the key. That is the
     * point: the SAME photo in two folders, or renamed, hashes identically and is served
     * from cache instead of being OCR'd twice. Duplicates hitting is the feature.
     *
     * The danger is the other direction — two DIFFERENT photos landing on one key, which
     * serves photo B the OCR text of photo A, so B's secrets are never detected. A false
     * negative, and silent.
     *
     * Why the true size and not the bytes read: the fold used to take `read`, which is
     * capped at HASH_SAMPLE_BYTES, so for every image larger than 64 KB it was the
     * constant 65536. The length fold contributed nothing and the key was effectively
     * "first 64 KB" — two photos sharing a JPEG header and preamble collided even with
     * very different sizes. contentHash's own KDoc claimed the fold prevented exactly
     * that; it was reading the sampled count, not the file size.
     *
     * Still a bounded read, deliberately: hashing every byte of every photo would make
     * keying the cache as expensive as a full read of a whole photo library, which is
     * what the sampling exists to avoid. A collision now needs a shared 64 KB prefix AND
     * an identical byte count.
     *
     * NO SIZE MEANS NO CACHING. If the provider will not report a size this returns null
     * and the caller re-OCRs, which is slower and correct. Keying on the prefix alone
     * would be the weak key this fix removes, and a security tool should lose the cache
     * rather than risk a wrong answer.
     */
    fun imageHash(context: Context, uri: Uri): String? = runCatching {
        val size = totalSize(context, uri) ?: return@runCatching null
        context.contentResolver.openInputStream(uri)?.use { stream ->
            val head = ByteArray(HASH_SAMPLE_BYTES)
            val read = stream.readNBytesCompat(head)
            contentHash(head, read, size)
        }
    }.getOrNull()

    /**
     * The image's total size in bytes, or null if the provider will not say.
     *
     * Metadata only — this must not read the image, or it would defeat the bounded read
     * it exists to strengthen. OpenableColumns.SIZE is the documented route; the
     * descriptor length is the fallback for providers that do not implement the query.
     * A provider may legitimately answer "unknown" for either, hence nullable.
     */
    private fun totalSize(context: Context, uri: Uri): Long? {
        runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
                ?.use { c ->
                    val idx = c.getColumnIndex(OpenableColumns.SIZE)
                    if (idx >= 0 && c.moveToFirst() && !c.isNull(idx)) {
                        val v = c.getLong(idx)
                        if (v >= 0) return v
                    }
                }
        }
        runCatching {
            context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { afd ->
                val v = afd.length
                if (v != AssetFileDescriptor.UNKNOWN_LENGTH && v >= 0) return v
            }
        }
        return null
    }

    companion object {
        const val MAX_ENTRIES = 200
        const val HASH_SAMPLE_BYTES = 64 * 1024   // 64 KB prefix is plenty to distinguish images

        /**
         * FNV-1a 64-bit over the first [len] bytes of [bytes], folded with [len] AND
         * with [totalSize], the image's real byte count.
         *
         * [totalSize] is a required parameter rather than a defaulted one on purpose:
         * the previous signature folded only [len], which the caller had already capped
         * at [HASH_SAMPLE_BYTES], so the fold was a constant for any image above that
         * and two photos sharing a prefix collided. A default would let that return
         * silently. Pure + deterministic (unit-testable).
         */
        fun contentHash(bytes: ByteArray, len: Int, totalSize: Long): String {
            var h = 14695981039346656037uL
            val prime = 1099511628211uL
            val n = len.coerceAtMost(bytes.size)
            for (i in 0 until n) {
                h = (h xor (bytes[i].toUByte().toULong())) * prime
            }
            h = (h xor len.toULong()) * prime            // the sampled count
            h = (h xor totalSize.toULong()) * prime      // and the REAL size
            return h.toString(16)
        }
    }
}

/** Read up to [buf].size bytes, returning the count actually read (may be short). */
private fun java.io.InputStream.readNBytesCompat(buf: ByteArray): Int {
    var total = 0
    while (total < buf.size) {
        val r = read(buf, total, buf.size - total)
        if (r < 0) break
        total += r
    }
    return total
}
