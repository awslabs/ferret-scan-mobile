// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.ContextCompat

/**
 * How much of the photo library the app can read.
 *
 * [SELECTED] is not a degraded [NONE] and not an approximate [FULL] — it is a real source over a
 * KNOWN subset, and the difference matters for what a scan may claim. Android 14's partial grant
 * makes `MediaStore` return only the photos the user picked, silently: the query succeeds and the
 * cursor is simply shorter. So a scan under [SELECTED] must report the count it actually examined
 * and must never make a claim about "your photos".
 */
enum class PhotoAccess { FULL, SELECTED, NONE }

/**
 * The photo-library permission surface, kept as a pure decision plus thin wrappers.
 *
 * Android has changed how this works three times in the app's supported range (minSdk 26), and
 * the levels do not degrade gracefully into one another:
 *
 *  - **API ≤ 32** — `READ_EXTERNAL_STORAGE`, all or nothing.
 *  - **API 33** (Android 13) — `READ_MEDIA_IMAGES` replaces it for images. Requesting the old one
 *    on 33+ returns DENIED with no dialog.
 *  - **API 34+** (Android 14) — `READ_MEDIA_VISUAL_USER_SELECTED` adds a PARTIAL grant. The user
 *    can grant "selected photos" instead of all, and the app is told which by *which permission*
 *    came back granted.
 *
 * Getting the level wrong does not fail loudly: the wrong permission is denied without a dialog,
 * or a partial grant reads as full and the app scans 12 photos while believing it scanned the
 * library. So the decision is a pure function over the SDK level and the granted flags, and the
 * Android calls are confined to one-line wrappers around it.
 */
object PhotoLibraryAccess {

    /**
     * The permissions to request on [sdkInt].
     *
     * Both media permissions are requested together on 34+ on purpose: the system decides which to
     * grant from the user's choice in the dialog, and asking for only `READ_MEDIA_IMAGES` removes
     * the "Select photos" option from that dialog entirely — narrowing the user's choice to
     * all-or-nothing on the app's behalf.
     */
    fun permissionsFor(sdkInt: Int): List<String> = when {
        sdkInt >= Build.VERSION_CODES.TIRAMISU + 1 -> listOf(
            READ_MEDIA_IMAGES, READ_MEDIA_VISUAL_USER_SELECTED,
        )
        sdkInt >= Build.VERSION_CODES.TIRAMISU -> listOf(READ_MEDIA_IMAGES)
        else -> listOf(READ_EXTERNAL_STORAGE)
    }

    /**
     * What the granted flags mean, per API level.
     *
     * Note `imagesGranted` wins over `userSelectedGranted` wherever both can be held: the full
     * grant is a superset, and reading it as partial would make the app under-report its own
     * coverage — the one direction that is safe to be wrong in, but still wrong.
     */
    fun resolve(
        sdkInt: Int,
        imagesGranted: Boolean,
        userSelectedGranted: Boolean,
        legacyGranted: Boolean,
    ): PhotoAccess = when {
        sdkInt >= Build.VERSION_CODES.TIRAMISU + 1 -> when {
            imagesGranted -> PhotoAccess.FULL
            userSelectedGranted -> PhotoAccess.SELECTED
            else -> PhotoAccess.NONE
        }
        sdkInt >= Build.VERSION_CODES.TIRAMISU ->
            if (imagesGranted) PhotoAccess.FULL else PhotoAccess.NONE
        // Pre-33 has no partial concept at all, so a granted legacy read is full access.
        else -> if (legacyGranted) PhotoAccess.FULL else PhotoAccess.NONE
    }

    /** [resolve] against the live grants. */
    fun current(context: Context, sdkInt: Int = Build.VERSION.SDK_INT): PhotoAccess = resolve(
        sdkInt = sdkInt,
        imagesGranted = held(context, READ_MEDIA_IMAGES),
        userSelectedGranted = held(context, READ_MEDIA_VISUAL_USER_SELECTED),
        legacyGranted = held(context, READ_EXTERNAL_STORAGE),
    )

    private fun held(context: Context, permission: String): Boolean =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    /**
     * The [limit] most recently modified images the app can see, newest first.
     *
     * Under [PhotoAccess.SELECTED] this returns only the photos the user picked, and it cannot
     * tell that from a small library — MediaStore reports no difference. That is why the caller
     * reports the count it examined rather than describing the library.
     *
     * `DATE_MODIFIED` rather than `DATE_TAKEN`: the latter is null for screenshots and for
     * anything without EXIF, which is a large share of exactly the images worth scanning, and a
     * null sort key would bury them.
     */
    fun recentImages(context: Context, limit: Int): List<Uri> {
        if (limit <= 0) return emptyList()
        val collection = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val projection = arrayOf(MediaStore.Images.Media._ID)
        val out = ArrayList<Uri>(minOf(limit, 256))
        runCatching {
            context.contentResolver.query(
                collection,
                projection,
                null,
                null,
                "${MediaStore.Images.Media.DATE_MODIFIED} DESC",
            )?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
                // Stops at `limit` rather than reading the cursor out and slicing: a library can
                // hold tens of thousands of rows, and the window only materialises what is read.
                while (cursor.moveToNext() && out.size < limit) {
                    out += ContentUris.withAppendedId(collection, cursor.getLong(idCol))
                }
            }
        }
        return out
    }

    // Held as literals rather than the Manifest.permission constants so this file loads under
    // JVM unit tests, where android.Manifest is a non-functional stub.
    const val READ_MEDIA_IMAGES = "android.permission.READ_MEDIA_IMAGES"
    const val READ_MEDIA_VISUAL_USER_SELECTED = "android.permission.READ_MEDIA_VISUAL_USER_SELECTED"
    const val READ_EXTERNAL_STORAGE = "android.permission.READ_EXTERNAL_STORAGE"
}
