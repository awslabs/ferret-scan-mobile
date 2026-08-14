// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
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
     * A content hash of the image bytes at [uri], read through the ContentResolver.
     * Null if the bytes can't be read. Uses the pure [contentHash] so it stays
     * consistent and testable; reads at most [HASH_SAMPLE_BYTES] plus the length so a
     * huge image doesn't force a full read just to key the cache (bytes + length is
     * enough to distinguish edited photos in practice).
     */
    fun imageHash(context: Context, uri: Uri): String? = runCatching {
        context.contentResolver.openInputStream(uri)?.use { stream ->
            val head = ByteArray(HASH_SAMPLE_BYTES)
            val read = stream.readNBytesCompat(head)
            contentHash(head, read)
        }
    }.getOrNull()

    companion object {
        const val MAX_ENTRIES = 200
        const val HASH_SAMPLE_BYTES = 64 * 1024   // 64 KB prefix is plenty to distinguish images

        /**
         * FNV-1a 64-bit over the first [len] bytes of [bytes], folded with [len] so
         * two images sharing a common header prefix but differing in size don't
         * collide. Pure + deterministic (unit-testable).
         */
        fun contentHash(bytes: ByteArray, len: Int): String {
            var h = 14695981039346656037uL
            val prime = 1099511628211uL
            val n = len.coerceAtMost(bytes.size)
            for (i in 0 until n) {
                h = (h xor (bytes[i].toUByte().toULong())) * prime
            }
            h = (h xor len.toULong()) * prime      // fold in the sampled length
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
