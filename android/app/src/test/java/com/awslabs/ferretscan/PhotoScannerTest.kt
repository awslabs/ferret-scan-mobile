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
        assertEquals(PhotoScanCache.contentHash(a, a.size), PhotoScanCache.contentHash(a, a.size))
        // Same prefix bytes, different sampled length → different key (an image that
        // shares a header but differs in size must not collide).
        assertNotEquals(
            PhotoScanCache.contentHash(a, 5),
            PhotoScanCache.contentHash(a, 3),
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
