// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

/**
 * One place the device scan will read.
 *
 * [directPath] is a real filesystem path, readable only with All-files access (Deep scan);
 * null means the source is reached some other way (a SAF tree the user granted, or the photo
 * library when [isPhotoLibrary]).
 */
data class DeviceScanSource(
    val label: String,
    val directPath: String?,
    /** The photo library, read through MediaStore and OCR'd — not a folder walk. */
    val isPhotoLibrary: Boolean = false,
    /** A remembered SAF folder, read through its standing grant. */
    val treeUri: String? = null,
)

/**
 * A folder the user granted and the app remembers (Settings → Remember folders).
 *
 * [path] is where the folder sits on shared storage when that can be worked out from its URI
 * (a folder on the primary volume), or null. It only serves to avoid reading the same files
 * twice: a remembered folder inside a Deep-scan root, or inside another remembered folder, is
 * already covered.
 */
data class RememberedFolder(
    val uri: String,
    val label: String,
    val path: String? = null,
)

/**
 * What the one-button device scan is going to do, computed before it runs.
 *
 * This type exists so the button can never overstate itself. Everything the card renders —
 * the label, the coverage line, the gap line — is derived from [sources], so the wording and
 * the behaviour cannot drift apart: widening what the scan covers automatically widens what
 * the card says, and there is no second place holding a copy of the claim.
 *
 * That matters here more than it usually would. Android's access to shared storage is
 * conditional in ways iOS's is not — the OS refuses a SAF tree grant on the Downloads root at
 * all, so without All-files access there is simply no door to it — and a single "Scan My
 * Device" button that quietly covered one folder would be the same class of lie as a clean
 * verdict over files that were never read.
 */
data class DeviceScanPlan(
    /** The sources this scan WILL read. Empty means there is nothing to scan yet. */
    val sources: List<DeviceScanSource>,
    /**
     * Places this scan will NOT reach — plain names only, so they read as a list rather than as
     * a list of excuses. The single actionable [gapHint] carries the reason.
     */
    val notCovered: List<String>,
    /**
     * One sentence telling the user how to close the gap, or null when there is nothing they
     * can do about it. Separate from [notCovered] because repeating a reason per item produced
     * "Camera (scan it from the tiles below), Pictures (scan it from the tiles below) and your
     * photo library" — accurate and unreadable.
     */
    val gapHint: String? = null,
) {
    val hasAnySource: Boolean get() = sources.isNotEmpty()

    /**
     * The primary button's label, derived rather than fixed.
     *
     * Names the single place when that is all the scan covers, and only becomes the
     * device-wide claim once the scan genuinely spans more than one. So the label upgrades
     * itself as coverage grows, and can never be the aspirational version of what the button
     * actually does.
     */
    val buttonLabel: String
        get() = when {
            sources.isEmpty() -> "Choose what to scan"
            sources.size == 1 -> "Scan ${sources.single().label}"
            else -> "Scan My Device"
        }

    /** e.g. "Covers Downloads, Camera and Pictures", or null when there is nothing to cover. */
    val coverageLine: String?
        get() = if (sources.isEmpty()) null else "Covers ${joinHumanly(sources.map { it.label })}"

    /** What this scan will miss, or null when it misses nothing known. */
    val gapLine: String?
        get() = if (notCovered.isEmpty()) null else "Not included: ${joinHumanly(notCovered)}"

    /** True when the scan reaches everything the app knows how to reach. */
    val isComplete: Boolean get() = hasAnySource && notCovered.isEmpty()

    private fun joinHumanly(items: List<String>): String = joinList(items)
}

/**
 * Works out what a device scan can actually reach right now.
 *
 * Pure: every input is passed in, so the whole decision is unit-testable without an Android
 * runtime. The Android facts it encodes are the ones that make this non-obvious:
 *
 *  - **Downloads is unreachable without All-files access.** Android 11+ refuses an
 *    `ACTION_OPEN_DOCUMENT_TREE` grant on the Downloads root, which is exactly why
 *    `QuickScanPreset.DOWNLOADS.safRootGrantable` is false. So "scan my Downloads" is not a
 *    thing the app can offer a user who has not opted into Deep scan — and saying otherwise
 *    would send them into a picker the OS is guaranteed to reject.
 *  - **A remembered SAF tree is a real source** and needs no permission, so it is what the
 *    scan falls back to.
 */
/** "a", "a and b", "a, b and c" — shared by the plan's lines and the planner's hint. */
private fun joinList(items: List<String>): String = when (items.size) {
    0 -> ""
    1 -> items[0]
    2 -> "${items[0]} and ${items[1]}"
    else -> items.dropLast(1).joinToString(", ") + " and " + items.last()
}

/**
 * The display name a multi-source device scan uses for the session as a whole.
 *
 * Deliberately not one of the folder names: the session spans several, and labelling it
 * "Downloads" would make the Dashboard's scope line ("\"Downloads\" · 412 files") describe a
 * fraction of what was read. Insights still records each location under its own real path, so
 * this name never becomes a location key.
 */
const val DEVICE_SCAN_LABEL = "This device"

/** The device scan's photo-library source, under a full grant and under a partial one. */
const val PHOTOS_LABEL = "Photos"
const val SELECTED_PHOTOS_LABEL = "Selected photos"

object DeviceScanPlanner {

    /** True when [path] is strictly inside [root] (not equal to it, not a name-prefix sibling). */
    internal fun isInside(path: String, root: String): Boolean {
        val r = root.trimEnd('/')
        val p = path.trimEnd('/')
        return p != r && p.startsWith("$r/")
    }

    /**
     * @param deepScanGranted the app holds All-files access, so [directPathFor] is readable.
     * @param directPathFor resolves a preset to a real path, or null when the volume/folder is
     *   absent. Injected rather than called directly so this stays free of `Environment`,
     *   which is a non-functional stub under JVM unit tests.
     * @param rememberedTrees the SAF folders the user has granted (oldest first), plus the
     *   session's own folder when remembering is off. Each is read through its grant, with or
     *   without All-files access.
     * @param photoAccess how much of the photo library the app may read. Anything but
     *   [PhotoAccess.NONE] makes the library a source: one OS permission and the device scan
     *   reads the newest photos with no picker, which is how iOS's device scan works.
     */
    fun plan(
        deepScanGranted: Boolean,
        directPathFor: (QuickScanPreset) -> String?,
        rememberedTrees: List<RememberedFolder>,
        photoAccess: PhotoAccess = PhotoAccess.NONE,
    ): DeviceScanPlan {
        val sources = mutableListOf<DeviceScanSource>()
        val notCovered = mutableListOf<String>()
        var hint: String? = null

        if (deepScanGranted) {
            // Worst-case-first: documents people download, then the camera roll, then
            // everything else images land in.
            val present = listOf(
                QuickScanPreset.DOWNLOADS, QuickScanPreset.CAMERA, QuickScanPreset.PICTURES,
            ).mapNotNull { preset ->
                val path = directPathFor(preset)
                // An ABSENT folder is reported as absent, never as a missing permission: a
                // fresh emulator has no DCIM, and telling that user to grant something would
                // send them to fix a problem they do not have.
                if (path == null) {
                    notCovered += "${preset.label} (not on this device)"
                    null
                } else {
                    DeviceScanSource(preset.label, path)
                }
            }
            // ALL of them. The session accumulates across sources now, so the plan no longer
            // truncates and `buttonLabel` becomes the device-wide claim on its own — which is
            // exactly the upgrade path the previous single-source version was written for.
            sources += present
        } else {
            // Named explicitly rather than left silent. Without All-files access the OS gives
            // no way to reach these at all, so a user who expects "my device" to include them
            // needs to be told why it does not — and what would change it.
            notCovered += listOf("Downloads", "Camera", "Pictures")
            hint = "Turn on All-files access in Settings to include Downloads, Camera and Pictures."
        }

        // Every remembered folder, with or without All-files access: a folder the user picked
        // for a reason is part of "my device" either way. Skipped only when its files are
        // already read — inside a Deep-scan root, or inside another remembered folder.
        // A folder EQUAL to a Deep-scan root counts as read too: remembering Pictures and
        // holding All-files access once scanned Pictures twice and doubled its findings in
        // the session totals. Against other remembered folders it is strictly inside (a
        // folder is not covered by itself), and two grants on one path are scanned once.
        val directRoots = sources.mapNotNull { it.directPath }
        val treePaths = rememberedTrees.mapNotNull { it.path }
        val scannedPaths = mutableSetOf<String>()
        for (tree in rememberedTrees.distinctBy { it.uri }) {
            val path = tree.path?.trimEnd('/')
            val covered = path != null && (
                directRoots.any { it.trimEnd('/') == path || isInside(path, it) } ||
                    treePaths.any { isInside(path, it) } ||
                    !scannedPaths.add(path)
                )
            if (!covered) sources += DeviceScanSource(tree.label, null, treeUri = tree.uri)
        }

        when (photoAccess) {
            // Last, after the folders: a folder pass is fast and its findings are files the user
            // can act on, while an OCR pass over 200 photos is long. Same order as iOS.
            PhotoAccess.FULL -> sources += DeviceScanSource(PHOTOS_LABEL, null, isPhotoLibrary = true)
            // Named as the subset it is. Under a partial grant MediaStore returns only the
            // photos the user picked, so "Photos" would describe a library the scan never saw.
            PhotoAccess.SELECTED ->
                sources += DeviceScanSource(SELECTED_PHOTOS_LABEL, null, isPhotoLibrary = true)
            PhotoAccess.NONE -> {
                // "text inside your photos", not "your photo library". When All-files access is
                // held the scan already READS the image files in DCIM and Pictures — it extracts
                // their metadata. What it does not do without photo access is OCR them, so the
                // gap is the text in the picture.
                notCovered += "text inside your photos"
                // Only when there is nothing more pressing to say: the storage gap covers three
                // folders in one step, so it keeps the single hint line.
                if (hint == null) hint = "Allow photo access in Settings to include your photos."
            }
        }

        return DeviceScanPlan(sources = sources, notCovered = notCovered, gapHint = hint)
    }
}
