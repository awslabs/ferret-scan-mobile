// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

/**
 * Places: the Android half of #78 ("allow common folders with one tap, keep the access, re-ask
 * when it is lost"), mirroring iOS's `Places.swift`.
 *
 * A place is somewhere Ferret Scan may look. Each has a status, recomputed at launch, when the
 * app returns to the foreground and before every scan, and exactly one action that fixes it.
 * What differs from iOS is how a place is allowed, because Android's rules differ:
 *
 *  - Documents, Pictures, Camera and any other folder: the system folder picker, opened at that
 *    folder. One tap on "Use this folder", and the grant is kept (Settings → Keep access).
 *  - Downloads: Android refuses a folder grant on Downloads itself, so its only door is
 *    All-files access — a system toggle the user can turn off again, which the app can detect.
 *    The analog of the Mac's Downloads entitlement.
 *  - Photos: the photo permission, with "Select photos" kept as its own, honest answer.
 *
 * Everything here is pure. The Android probes (is the grant held, does the folder exist) are
 * passed in, so the whole decision is unit-tested.
 */
enum class PlaceKind(
    val title: String,
    val detail: String,
    /** The external-storage document id of the folder on the primary volume, for SAF kinds. */
    val docId: String? = null,
    /** The folder's path under the primary volume root, for SAF kinds. */
    val relativePath: String? = null,
) {
    PHOTOS("Photos", "Screenshots and photos of documents"),
    DOWNLOADS("Downloads", "Files you downloaded, and anything apps saved there", relativePath = "Download"),
    DOCUMENTS("Documents", "Your documents folder", "primary:Documents", "Documents"),
    CAMERA("Camera", "Photos and videos from the camera app", "primary:DCIM", "DCIM"),
    PICTURES("Pictures", "Screenshots and images apps saved", "primary:Pictures", "Pictures"),
    CUSTOM("Another folder", "Pick any folder yourself"),
    ;

    /** The places offered by name, in the order the list shows them. */
    companion object {
        val standard = listOf(PHOTOS, DOWNLOADS, DOCUMENTS, CAMERA, PICTURES)
        /** Folder places All-files access reads without a picker (Deep scan's roots). */
        val coveredByAllFiles = setOf(DOWNLOADS, CAMERA, PICTURES)

        /** The standard folder [path] is, or null for any other folder. */
        fun forPath(path: String?, primaryRoot: String): PlaceKind? {
            path ?: return null
            val rel = path.removePrefix(primaryRoot.trimEnd('/')).trim('/')
            return entries.firstOrNull { it.relativePath != null && it.relativePath == rel }
        }
    }
}

enum class PlaceStatus(val label: String) {
    ALLOWED("Allowed"),
    /** Photos under "Select photos": real access to a subset, named as such. */
    LIMITED("Selected photos only"),
    NOT_SET_UP("Not set up"),
    /** The grant is gone: All-files access turned off, or a folder grant no longer held. */
    ACCESS_LOST("Access lost"),
    /** The grant is held, but the folder is gone (deleted, moved, card removed). */
    FOLDER_MISSING("Folder missing"),
    ;

    /** A place in this state is skipped by a device scan, which then reads as partial. */
    val needsAttention: Boolean get() = this == ACCESS_LOST || this == FOLDER_MISSING
}

/** The one thing a place's button does. */
enum class PlaceAction(val label: String) {
    /** Open the folder picker at the place's folder. */
    PICK_FOLDER("Allow"),
    /** Re-pick a folder that lost access or went missing. */
    PICK_AGAIN("Allow again"),
    /** Ask for the photo permission. */
    REQUEST_PHOTOS("Allow"),
    /** Open the system All-files access page (Downloads). */
    ALL_FILES_SETTINGS("Allow"),
    /** All-files access was on and is now off: back to the same system page. */
    ALL_FILES_SETTINGS_AGAIN("Open settings"),
    /** The photo decision is recorded; only the app's permission page can change it. */
    APP_SETTINGS("Change"),
    /** Stop scanning this folder (and release its grant). */
    REMOVE("Remove"),
    NONE(""),
}

/**
 * One place as the list shows it.
 *
 * [treeUri] is the folder grant behind a folder place, when there is one. [line] is the
 * plain-words status the row shows under its title, and says why when it needs attention.
 */
data class ScanPlace(
    val kind: PlaceKind,
    val name: String,
    val status: PlaceStatus,
    val action: PlaceAction,
    val line: String,
    val treeUri: String? = null,
    /** Where the place sits on shared storage, when known (overlap notes only). */
    val path: String? = null,
) {
    /** Stable across recomputes: a standard place by kind, another folder by its grant. */
    val id: String get() = treeUri?.takeIf { kind == PlaceKind.CUSTOM } ?: kind.name
}

/** A remembered folder plus what the probes found when the status was computed. */
data class ProbedFolder(
    val folder: RememberedFolder,
    /** The app still holds a read grant for it. */
    val grantHeld: Boolean,
    /** It still resolves to an existing folder. Meaningless when [grantHeld] is false. */
    val exists: Boolean,
)

object PlaceStatusEngine {

    /**
     * Every place, in list order: the standard ones, then each other remembered folder.
     *
     * @param allFilesGranted the OS grant for All-files access is held.
     * @param allFilesOptedIn the user turned Downloads (Deep scan) on in the app. Held without
     *   the grant means it was turned off in Android's settings: access lost, not "not set up".
     * @param folders every folder the device scan would read, probed.
     * @param primaryRoot the primary shared volume's path, to tell a standard folder from any
     *   other; injected so this never touches `Environment` under JVM tests.
     */
    fun places(
        photoAccess: PhotoAccess,
        allFilesGranted: Boolean,
        allFilesOptedIn: Boolean,
        folders: List<ProbedFolder>,
        primaryRoot: String,
    ): List<ScanPlace> {
        val allFiles = allFilesGranted && allFilesOptedIn
        val byKind = folders.groupBy { PlaceKind.forPath(it.folder.path, primaryRoot) }
        val out = mutableListOf<ScanPlace>()
        for (kind in PlaceKind.standard) {
            out += when (kind) {
                PlaceKind.PHOTOS -> photos(photoAccess)
                PlaceKind.DOWNLOADS -> downloads(allFilesGranted, allFilesOptedIn)
                else -> folderPlace(kind, byKind[kind]?.firstOrNull(), allFiles)
            }
        }
        // Every other folder, including a second grant for a standard folder (kept rather than
        // hidden: it is still access the user can see and remove).
        // (A grant AT Downloads cannot happen — Android refuses it — but would land here too.)
        val others = byKind[null].orEmpty() + byKind[PlaceKind.DOWNLOADS].orEmpty() +
            byKind.filterKeys { it != null && it != PlaceKind.DOWNLOADS }.values.flatMap { it.drop(1) }
        for (f in others) out += folderPlace(PlaceKind.CUSTOM, f, allFiles = false)
        return withOverlapNotes(out, allFiles, primaryRoot)
    }

    /**
     * An allowed folder inside another allowed place says so, as iOS does: its files are read
     * once (DeviceScanPlanner skips it), and a count of places should not suggest otherwise.
     */
    private fun withOverlapNotes(places: List<ScanPlace>, allFiles: Boolean, root: String): List<ScanPlace> {
        val covering = places.filter { it.status == PlaceStatus.ALLOWED }.mapNotNull { p ->
            val path = p.path ?: p.kind.relativePath
                ?.takeIf { allFiles && p.kind in PlaceKind.coveredByAllFiles }
                ?.let { root.trimEnd('/') + "/" + it }
            path?.let { p to it }
        }
        return places.map { p ->
            val mine = p.path ?: return@map p
            if (p.status != PlaceStatus.ALLOWED) return@map p
            val outer = covering.firstOrNull { (o, path) -> o !== p && DeviceScanPlanner.isInside(mine, path) }
                ?: return@map p
            p.copy(line = "Inside ${outer.first.name}, which is already allowed. Its files are scanned once.")
        }
    }

    /** Places a device scan actually reads, for the summary: one nested in another counts once. */
    private fun isNested(p: ScanPlace) = p.line.startsWith("Inside ")

    private fun photos(access: PhotoAccess) = when (access) {
        PhotoAccess.FULL -> ScanPlace(PlaceKind.PHOTOS, "Photos", PlaceStatus.ALLOWED,
            PlaceAction.NONE, "Allowed — Scan My Device reads your newest photos")
        PhotoAccess.SELECTED -> ScanPlace(PlaceKind.PHOTOS, "Photos", PlaceStatus.LIMITED,
            PlaceAction.APP_SETTINGS, "Only the photos you selected are scanned")
        PhotoAccess.NONE -> ScanPlace(PlaceKind.PHOTOS, "Photos", PlaceStatus.NOT_SET_UP,
            PlaceAction.REQUEST_PHOTOS, PlaceKind.PHOTOS.detail)
    }

    private fun downloads(granted: Boolean, optedIn: Boolean) = when {
        granted && optedIn -> ScanPlace(PlaceKind.DOWNLOADS, "Downloads", PlaceStatus.ALLOWED,
            PlaceAction.NONE, "Allowed with All-files access, which also covers Camera and Pictures")
        optedIn -> ScanPlace(PlaceKind.DOWNLOADS, "Downloads", PlaceStatus.ACCESS_LOST,
            PlaceAction.ALL_FILES_SETTINGS_AGAIN,
            "All-files access was turned off in Android settings, so Downloads is not scanned")
        else -> ScanPlace(PlaceKind.DOWNLOADS, "Downloads", PlaceStatus.NOT_SET_UP,
            PlaceAction.ALL_FILES_SETTINGS,
            "Android allows Downloads only with All-files access. Files are only ever read.")
    }

    private fun folderPlace(kind: PlaceKind, f: ProbedFolder?, allFiles: Boolean): ScanPlace {
        val name = if (kind == PlaceKind.CUSTOM) f?.folder?.label ?: kind.title else kind.title
        val uri = f?.folder?.uri
        return when {
            f != null && !f.grantHeld -> ScanPlace(kind, name, PlaceStatus.ACCESS_LOST,
                PlaceAction.PICK_AGAIN, "Ferret Scan can no longer open this folder", uri)
            f != null && !f.exists -> ScanPlace(kind, name, PlaceStatus.FOLDER_MISSING,
                PlaceAction.PICK_AGAIN, "This folder was deleted, moved or is on removed storage", uri)
            f != null -> ScanPlace(kind, name, PlaceStatus.ALLOWED, PlaceAction.REMOVE, "Allowed", uri,
                f.folder.path)
            allFiles && kind in PlaceKind.coveredByAllFiles -> ScanPlace(kind, name,
                PlaceStatus.ALLOWED, PlaceAction.NONE, "Allowed with All-files access")
            else -> ScanPlace(kind, name, PlaceStatus.NOT_SET_UP, PlaceAction.PICK_FOLDER, kind.detail)
        }
    }

    /** "Scanning 3 places", counting what a device scan will actually read. */
    fun summary(places: List<ScanPlace>): String {
        val n = places.count {
            (it.status == PlaceStatus.ALLOWED || it.status == PlaceStatus.LIMITED) && !isNested(it)
        }
        return when (n) {
            0 -> "No places allowed yet"
            1 -> "Scanning 1 place"
            else -> "Scanning $n places"
        }
    }

    /** True when the list has nothing a scan could read: the first-launch list is offered. */
    fun noneAllowed(places: List<ScanPlace>): Boolean =
        places.none { it.status == PlaceStatus.ALLOWED || it.status == PlaceStatus.LIMITED }

    /**
     * The places "Allow everything" walks through, in order: every place not yet allowed,
     * Downloads last because its door is a system page the app cannot return from by result.
     */
    fun allowEverythingQueue(places: List<ScanPlace>): List<ScanPlace> =
        places.filter { it.status == PlaceStatus.NOT_SET_UP && it.kind != PlaceKind.CUSTOM }
            .sortedBy { if (it.kind == PlaceKind.DOWNLOADS) 1 else 0 }
}
