// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Which photo permission to ask for, and what the answer means.
 *
 * Android changed this twice inside the app's supported range (minSdk 26) and the levels do not
 * substitute for one another. Both failure modes are SILENT, which is why this is a pure function
 * with tests rather than a couple of inline `if (SDK_INT >= …)` checks:
 *
 *  - request the wrong permission and it is denied with **no dialog at all**, so the feature just
 *    never works and nothing says why;
 *  - read a PARTIAL grant as full and `MediaStore` quietly returns only the photos the user
 *    picked — the query succeeds, the cursor is merely shorter — so the app scans twelve photos
 *    while believing it scanned the library, and then reports a clean result about all of it.
 *
 * API levels are passed in rather than read from `Build.VERSION`, so every branch is reachable
 * here instead of only the one the test device happens to run.
 */
class PhotoLibraryAccessTest {

    private val LEGACY = 32      // Android 12L and below
    private val TIRAMISU = 33    // Android 13 — READ_MEDIA_IMAGES arrives
    private val UDC = 34         // Android 14 — partial grant arrives

    // --- which permission to ask for --------------------------------------------

    @Test
    fun android14AsksForBothSoTheUserKeepsThePartialChoice() {
        // Declaring/requesting only READ_MEDIA_IMAGES removes "Select photos" from the system
        // dialog — the app narrowing the user's options to all-or-nothing on their behalf.
        val asked = PhotoLibraryAccess.permissionsFor(UDC)
        assertTrue(asked.contains(PhotoLibraryAccess.READ_MEDIA_IMAGES))
        assertTrue(asked.contains(PhotoLibraryAccess.READ_MEDIA_VISUAL_USER_SELECTED))
    }

    @Test
    fun android13AsksOnlyForTheImagesPermissionItHas() {
        // READ_MEDIA_VISUAL_USER_SELECTED does not exist on 33; asking for it there is a
        // request for an unknown permission.
        assertEquals(listOf(PhotoLibraryAccess.READ_MEDIA_IMAGES), PhotoLibraryAccess.permissionsFor(TIRAMISU))
    }

    @Test
    fun olderAndroidAsksForTheLegacyStorageRead() {
        assertEquals(
            listOf(PhotoLibraryAccess.READ_EXTERNAL_STORAGE),
            PhotoLibraryAccess.permissionsFor(LEGACY),
        )
        // And never the modern one, which does not exist there.
        assertFalse(
            PhotoLibraryAccess.permissionsFor(LEGACY).contains(PhotoLibraryAccess.READ_MEDIA_IMAGES),
        )
    }

    @Test
    fun theRequestNeverMixesErasAcrossTheBoundary() {
        // The failure this prevents is silent: the wrong permission for the level is denied with
        // no dialog, so the user sees a button that does nothing.
        assertFalse(
            "modern levels must not ask for the legacy read",
            PhotoLibraryAccess.permissionsFor(TIRAMISU)
                .contains(PhotoLibraryAccess.READ_EXTERNAL_STORAGE),
        )
        assertFalse(
            PhotoLibraryAccess.permissionsFor(UDC)
                .contains(PhotoLibraryAccess.READ_EXTERNAL_STORAGE),
        )
    }

    // --- what the answer means --------------------------------------------------

    @Test
    fun aPartialGrantIsItsOwnAnswerNotAFailureAndNotFullAccess() {
        // THE one that matters. Collapsing SELECTED into NONE throws away a working source;
        // collapsing it into FULL makes every later count a claim about the whole library.
        assertEquals(
            PhotoAccess.SELECTED,
            PhotoLibraryAccess.resolve(UDC, imagesGranted = false, userSelectedGranted = true, legacyGranted = false),
        )
        assertEquals(
            PhotoAccess.FULL,
            PhotoLibraryAccess.resolve(UDC, imagesGranted = true, userSelectedGranted = false, legacyGranted = false),
        )
        assertEquals(
            PhotoAccess.NONE,
            PhotoLibraryAccess.resolve(UDC, imagesGranted = false, userSelectedGranted = false, legacyGranted = false),
        )
    }

    @Test
    fun holdingBothReadsAsFullBecauseFullIsTheSuperset() {
        // The system can report both after an upgrade or a re-grant. Reading that as partial
        // would make the app under-report its own coverage — the safe direction to be wrong in,
        // but still wrong, and it would show a "selected photos only" caveat that is false.
        assertEquals(
            PhotoAccess.FULL,
            PhotoLibraryAccess.resolve(UDC, imagesGranted = true, userSelectedGranted = true, legacyGranted = false),
        )
    }

    @Test
    fun android13HasNoPartialConceptSoAUserSelectedFlagCannotCreateOne() {
        // The permission does not exist on 33. If a stale grant or a manifest merge ever made the
        // flag true there, it must not invent a partial state the platform cannot produce.
        assertEquals(
            PhotoAccess.NONE,
            PhotoLibraryAccess.resolve(TIRAMISU, imagesGranted = false, userSelectedGranted = true, legacyGranted = false),
        )
        assertEquals(
            PhotoAccess.FULL,
            PhotoLibraryAccess.resolve(TIRAMISU, imagesGranted = true, userSelectedGranted = false, legacyGranted = false),
        )
    }

    @Test
    fun theLegacyGrantOnlyCountsOnLegacyLevels() {
        assertEquals(
            PhotoAccess.FULL,
            PhotoLibraryAccess.resolve(LEGACY, imagesGranted = false, userSelectedGranted = false, legacyGranted = true),
        )
        // On 33+ the legacy grant is meaningless even if the flag says granted — the platform
        // stopped honouring it for media. Treating it as access would make the app query and get
        // nothing, then report a clean library.
        assertEquals(
            PhotoAccess.NONE,
            PhotoLibraryAccess.resolve(TIRAMISU, imagesGranted = false, userSelectedGranted = false, legacyGranted = true),
        )
        assertEquals(
            PhotoAccess.NONE,
            PhotoLibraryAccess.resolve(UDC, imagesGranted = false, userSelectedGranted = false, legacyGranted = true),
        )
    }

    @Test
    fun everySdkInTheSupportedRangeResolvesToSomething() {
        // minSdk is 26 and targetSdk 36, so there is no level in range that should fall through
        // to an unhandled branch — a `when` without an else here would be a runtime hole.
        for (sdk in 26..36) {
            val none = PhotoLibraryAccess.resolve(sdk, false, false, false)
            assertEquals("sdk $sdk with nothing granted", PhotoAccess.NONE, none)
            assertTrue("sdk $sdk must ask for something", PhotoLibraryAccess.permissionsFor(sdk).isNotEmpty())
        }
    }

    // --- the enumeration contract -----------------------------------------------

    @Test
    fun aNonPositiveLimitReturnsBeforeTouchingTheResolver() {
        // So a "0 most recent" setting cannot turn into an unbounded query over the whole media
        // store. Asserted by reading the source rather than by calling it: `Context` and
        // `MediaStore` are android.jar stubs here and there is no Robolectric on the classpath,
        // so the function cannot be driven at all — and a fake Context would be evaluated as an
        // argument before the guard ever ran, which is how the first version of this test failed.
        val fn = source("PhotoLibraryAccess.kt")
            .substringAfter("fun recentImages(").substringBefore("\n    }")
        val guard = fn.indexOf("if (limit <= 0) return emptyList()")
        val resolver = fn.indexOf("contentResolver")
        assertTrue("the guard must exist", guard >= 0)
        assertTrue("and must precede any resolver use", guard < resolver)
    }

    // --- the wiring -------------------------------------------------------------

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }

    @Test
    fun theEnumerationStopsAtTheLimitRatherThanReadingTheWholeLibrary() {
        // A library can hold tens of thousands of rows. Reading the cursor out and slicing would
        // materialise every one of them to keep 200.
        val fn = source("PhotoLibraryAccess.kt")
            .substringAfter("fun recentImages(").substringBefore("\n    }")
        assertTrue(fn.contains("out.size < limit"))
        assertFalse("must not read everything then slice", fn.contains(".take(limit)"))
    }

    @Test
    fun theSortKeyIsOneThatScreenshotsActuallyHave() {
        // DATE_TAKEN is null for screenshots and for anything without EXIF — a large share of
        // exactly the images worth scanning — and a null sort key buries them.
        val fn = source("PhotoLibraryAccess.kt")
            .substringAfter("fun recentImages(").substringBefore("\n    }")
        assertTrue(fn.contains("DATE_MODIFIED"))
        assertFalse(fn.contains("DATE_TAKEN"))
    }

    @Test
    fun theProjectionAsksForNothingItDoesNotNeed() {
        // Reading only _ID keeps the query cheap and means no path, name or location is pulled
        // out of the media store at all — the scan opens the Uri, it does not want the metadata.
        val fn = source("PhotoLibraryAccess.kt")
            .substringAfter("val projection =").substringBefore(")")
        assertTrue(fn.contains("_ID"))
        assertFalse(fn.contains("DATA"))
        assertFalse(fn.contains("DISPLAY_NAME"))
    }
}
