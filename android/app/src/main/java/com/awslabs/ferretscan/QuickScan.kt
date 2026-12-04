// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.net.Uri
import android.os.Build
import android.os.Environment
import java.io.File

/**
 * A one-tap "scan a well-known place" shortcut on the Home launch pad (Downloads,
 * Camera). A preset is purely descriptive — it names a public storage location two
 * ways, because Android exposes that location through two very different doors and
 * which one is usable depends on a user opt-in:
 *
 *  - [initialTreeUri]: a hint the SAF folder picker understands (`EXTRA_INITIAL_URI`)
 *    so the picker opens *already sitting in* that folder. The user still grants
 *    access explicitly (privacy-first; no standing permission is assumed). This is
 *    the DEFAULT path and needs no permission — though note the OS blocks granting
 *    the Downloads *root* itself, so there the user lands in Downloads and grants a
 *    subfolder (an Android limitation, not ours).
 *  - [directPath]: the real filesystem path (e.g. `/storage/emulated/0/Download`).
 *    Only readable when the user has opted into **Deep scan** (All-files access,
 *    `MANAGE_EXTERNAL_STORAGE`), which is off by default. When available it lets us
 *    scan the *entire* location — including the Downloads root SAF can't reach — by
 *    walking the path in place (never copying, never deleting; see [ScanSource]).
 *
 * Nothing here reads files or touches permissions; it only computes locations. The
 * ViewModel decides which door to use based on [DeepScanAccess].
 */
enum class QuickScanPreset(
    val label: String,
    val subtitle: String,
    /**
     * The document id the external-storage provider uses for this folder on the
     * primary volume (e.g. "primary:Download"). Held as a plain string — NOT an
     * [Environment] constant — so loading this enum never touches the Android
     * `Environment` class (which is a non-functional stub under JVM unit tests and
     * would throw at class-init if referenced here).
     */
    private val safDocId: String,
    /** Resolves the public directory name lazily, at call time, not class-load. */
    private val environmentDir: () -> String,
    /**
     * Whether `ACTION_OPEN_DOCUMENT_TREE` can actually GRANT this location's root.
     * Android 11+ hard-blocks a tree grant on `Download` (as well as the storage
     * root and `Android/data|obb`): the picker will open there but "Use this folder"
     * is rejected, so the user hits a dead end they cannot solve inside the picker.
     * False here means the only door to the WHOLE folder is Deep scan — the UI must
     * say so rather than launching a picker that is guaranteed to refuse.
     */
    val safRootGrantable: Boolean,
) {
    DOWNLOADS(
        label = "Downloads",
        subtitle = "Files & documents",
        safDocId = "primary:Download",
        environmentDir = { Environment.DIRECTORY_DOWNLOADS },
        // The OS refuses a tree grant on the Downloads root (documented restriction).
        safRootGrantable = false,
    ),
    CAMERA(
        label = "Camera",
        subtitle = "Photos & screenshots",
        safDocId = "primary:DCIM",
        environmentDir = { Environment.DIRECTORY_DCIM },
        // DCIM is freely grantable via SAF.
        safRootGrantable = true,
    ),

    /**
     * Where screenshots and app-saved images land on most devices — `Pictures/Screenshots`,
     * `Pictures/WhatsApp Images` and friends. Distinct from [CAMERA]: DCIM is the camera's own
     * output, and on many OEMs a screenshot never appears there, so a device scan that covered
     * only DCIM would miss the single richest source of IDs and cards on a phone.
     */
    PICTURES(
        label = "Pictures",
        subtitle = "Screenshots & saved images",
        safDocId = "primary:Pictures",
        environmentDir = { Environment.DIRECTORY_PICTURES },
        // Like DCIM, freely grantable — the Downloads-root restriction is specific to Download.
        safRootGrantable = true,
    );

    /**
     * The real on-device path for this location, or null if the external storage
     * volume isn't available (removed SD card / emulated storage not mounted). Used
     * ONLY on the Deep-scan path — the caller must have All-files access first.
     */
    fun directPath(): String? {
        val dir = Environment.getExternalStoragePublicDirectory(environmentDir()) ?: return null
        // Guard: the directory must actually exist and be a directory. A missing
        // Downloads/DCIM (fresh emulator, unusual OEM) yields null → the caller falls
        // back to the SAF picker rather than scanning a non-existent path.
        return if (dir.isDirectory) dir.absolutePath else null
    }

    /**
     * A best-effort `EXTRA_INITIAL_URI` for the SAF picker so it opens in this
     * location. This is only a *hint*; if the provider can't honor it the picker
     * simply opens at its default and the user navigates — so this never gates the
     * feature working.
     */
    fun initialTreeUri(): Uri {
        // content://com.android.externalstorage.documents/document/primary%3ADownload
        val encoded = Uri.encode(safDocId)
        return Uri.parse(
            "content://com.android.externalstorage.documents/document/$encoded"
        )
    }
}

/**
 * The outcome of [ScanViewModel.resolveQuickScan]: which door to use for a preset.
 * The UI matches on this — launching the SAF picker for [PickTree] (it owns the
 * Compose launcher) or handing [DeepScan] straight to the in-place scan.
 */
sealed interface QuickScanResolution {
    /** Deep scan is available: walk this real path in place, whole folder. */
    data class DeepScan(val path: String, val label: String) : QuickScanResolution

    /** Default path: open the SAF folder picker seeded at [initialUri]. */
    data class PickTree(val initialUri: Uri, val label: String) : QuickScanResolution

    /**
     * Deep scan is unavailable AND the OS won't let SAF grant this location's root
     * (see [QuickScanPreset.safRootGrantable]) — scanning the whole folder is simply
     * not possible through the picker. The UI explains the platform limit and offers
     * the two real choices: opt into Deep scan, or pick a subfolder. Launching the
     * picker regardless would strand the user on a "Use this folder" the OS refuses.
     */
    data class NeedsDeepScan(
        val initialUri: Uri,
        val label: String,
        /** True when the user already opted in and only the OS grant is missing. */
        val optedInButNotGranted: Boolean,
    ) : QuickScanResolution
}

/**
 * Whether the app currently holds Android's All-files access
 * (`MANAGE_EXTERNAL_STORAGE`), which the **Deep scan** opt-in requests. Pure and
 * side-effect-free so it can be checked cheaply and unit-reasoned; the actual OS
 * query lives in [isGranted].
 */
object DeepScanAccess {
    /**
     * True when the process can read arbitrary shared-storage paths directly. Before
     * API 30 there is no scoped-storage split for read via the legacy model, but we
     * still gate Deep scan on API 30+ where the toggle + Settings screen exist; on
     * older versions this returns false and the app stays SAF-only.
     */
    fun isGranted(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && Environment.isExternalStorageManager()

    /** Deep scan is only offered where the OS has the All-files-access concept. */
    val isSupported: Boolean get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
}

/**
 * How the ViewModel should read the files for the current scan. Making the source
 * an explicit type (rather than an implicit "is sourceTreeUri null?" check) keeps
 * one safety-critical property obvious and enforceable: only a [Mirror] source ever
 * copies bytes into — and deletes them from — the scratch cache. A [DirectPath]
 * source (Deep scan, sample data) reads the user's real files IN PLACE and must
 * NEVER be routed through the mirror's delete path, or we could delete a real user
 * file. [None] is the initial/reset state.
 */
sealed interface ScanSource {
    /** No folder chosen yet. */
    data object None : ScanSource

    /** A SAF tree: bytes are mirrored one file at a time, scanned, then deleted. */
    data class Mirror(val treeUri: Uri, val label: String) : ScanSource

    /**
     * A real filesystem directory the process can already read (Deep-scan target or
     * debug sample data). Walked in place by the engine; NO byte is ever copied or
     * deleted. [deletable] is always false for a real user location — it exists to
     * make "this is a read-only source" impossible to miss at the call sites that
     * decide whether cleanup runs.
     */
    data class DirectPath(val path: String, val label: String) : ScanSource {
        /** Real user files are read-only to this app; the scan never deletes them. */
        val deletable: Boolean get() = false
    }
}

/** The picker's starting point for an external-storage document id ("primary:Documents"). */
internal fun primaryDocumentUri(docId: String): Uri = Uri.parse(
    "content://com.android.externalstorage.documents/document/" + Uri.encode(docId),
)
