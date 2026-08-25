// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pins the pure photo-scan helpers: the content-hash identity (`photo:<FNV-1a>`)
 * that keys photo findings in the Insights dedup, and the OCR-cache content hash.
 * The identity MUST match iOS `PhotoOCRScanner.stableHash` exactly, or the same
 * image scanned on the two platforms would dedup differently.
 */
class PhotoScannerTest {

    // Reference values computed from the FNV-1a 64-bit spec (offset basis
    // 14695981039346656037, prime 1099511628211), rendered as Swift's
    // String(h, radix: 16) does — lowercase hex, no leading zeros. These are the
    // exact strings iOS produces for the same inputs (cross-checked).
    @Test
    fun fnv1aMatchesTheIosReferenceValues() {
        assertEquals("cbf29ce484222325", PhotoScanner.fnv1a(""))
        assertEquals("af63dc4c8601ec8c", PhotoScanner.fnv1a("a"))
        assertEquals("a430d84680aabd0b", PhotoScanner.fnv1a("hello"))
        assertEquals("17f2f9f3231a1c", PhotoScanner.fnv1a("SSN: 123-45-6789"))
    }

    @Test
    fun fnv1aIsDeterministic() {
        val text = "line one\nline two\nemail me at a@b.com"
        assertEquals(PhotoScanner.fnv1a(text), PhotoScanner.fnv1a(text))
    }

    @Test
    fun differentTextGivesDifferentIdentity() {
        // Distinct photos (distinct OCR text) must not collide in the dedup.
        assertNotEquals(PhotoScanner.photoIdentity("first photo text"),
            PhotoScanner.photoIdentity("second photo text"))
    }

    @Test
    fun photoIdentityHasTheExpectedPrefixAndDedupsIdenticalText() {
        val id = PhotoScanner.photoIdentity("some receipt text")
        assertTrue("identity is namespaced so it never collides with a real file path",
            id.startsWith("photo:"))
        // Re-scanning the SAME image (same OCR text) yields the SAME identity → dedups.
        assertEquals(id, PhotoScanner.photoIdentity("some receipt text"))
    }

    // MARK: - OCR cache content hash

    @Test
    fun cacheContentHashIsStableAndLengthSensitive() {
        val a = byteArrayOf(1, 2, 3, 4, 5)
        assertEquals(
            PhotoScanCache.contentHash(a, a.size, 5L),
            PhotoScanCache.contentHash(a, a.size, 5L),
        )
        // Same prefix bytes, different sampled length → different key (an image that
        // shares a header but differs in size must not collide).
        assertNotEquals(
            PhotoScanCache.contentHash(a, 5, 5L),
            PhotoScanCache.contentHash(a, 3, 3L),
        )
    }

    @Test
    fun cacheContentHashSeparatesImagesThatShareTheSampledPrefix() {
        // The defect this signature change fixes. Two DIFFERENT images whose first
        // HASH_SAMPLE_BYTES are identical: the sampled count is the SAME for both,
        // because it is capped, so before the true size was folded in they produced one
        // key — and photo B was served photo A's OCR text, so B's secrets were never
        // detected. A silent false negative.
        val prefix = ByteArray(PhotoScanCache.HASH_SAMPLE_BYTES) { (it % 256).toByte() }
        val sampled = PhotoScanCache.HASH_SAMPLE_BYTES
        assertNotEquals(
            "images sharing the sampled prefix must be separated by their real size",
            PhotoScanCache.contentHash(prefix, sampled, 66_336L),
            PhotoScanCache.contentHash(prefix, sampled, 76_536L),
        )
    }

    @Test
    fun theSameImageHashesIdenticallyWhereverItLives() {
        // The other direction, and it must NOT change: the key is content-addressed with
        // no path or name in it, so the same photo in two folders — or renamed — hashes
        // the same and is served from cache instead of being OCR'd twice. Duplicates
        // hitting is the feature; only DIFFERENT images sharing a key is the bug.
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        assertEquals(
            PhotoScanCache.contentHash(bytes, bytes.size, 4096L),
            PhotoScanCache.contentHash(bytes.copyOf(), bytes.size, 4096L),
        )
    }

    @Test
    fun cacheEvictsOldestBeyondCap() {
        val cache = PhotoScanCache()
        // Fill past the cap; the earliest inserted keys should be evicted.
        for (i in 0..(PhotoScanCache.MAX_ENTRIES + 10)) cache.put("k$i", "text$i")
        assertEquals(null, cache.get("k0"))                                   // evicted
        assertEquals("text${PhotoScanCache.MAX_ENTRIES + 10}",
            cache.get("k${PhotoScanCache.MAX_ENTRIES + 10}"))                 // newest kept
    }

    @Test
    fun cacheClearDropsEverything() {
        val cache = PhotoScanCache()
        cache.put("k", "some ocr text")
        assertEquals("some ocr text", cache.get("k"))
        cache.clear()
        assertEquals(null, cache.get("k"))
    }
}
