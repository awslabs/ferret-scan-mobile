// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import java.text.DateFormat
import java.util.Date

/**
 * Where a results row came from, in words a user can follow back to the file.
 *
 * Found on a real phone: a photo's findings screen said "Photo 3" and Insights said
 * "photo:9f3a1c2b7d4e5f60", and a document's screen said only "report.pdf". None of
 * that names anything the user can find again. A library photo has no file name the
 * user picked, and a SAF document's real path is a `content://` handle, so the place
 * has to be said in the words the user's own file browser uses.
 *
 * Pure (no Android types), so the JVM unit suite pins the wording. Every string that
 * came from a provider or the media store is UNTRUSTED (a provider names its folders,
 * an app names its photos) and passes through [displaySafe] here, at the one place it
 * becomes display text.
 */
object FindingSource {

    /** Between the parts of a location: "Downloads › Taxes › 2025". */
    const val SEPARATOR = " › "

    /** What a device's shared storage is called in the system Files app. */
    const val INTERNAL_STORAGE = "Internal storage"

    /** The content-identity prefix of a photo row (`isPhotoPath`), held here so this stays pure. */
    private const val PHOTO_PREFIX = "photo:"

    /** The root of shared storage on every current device. */
    private val STORAGE_ROOTS = listOf("/storage/emulated/0/", "/sdcard/")

    /**
     * A document picked through a folder grant: the folder's label, then the subfolders
     * down to the file. "Downloads" for a file at the top, "Downloads › Taxes › 2025"
     * below it. Blank parts are dropped, so a provider that names a folder "" cannot
     * draw an empty crumb.
     */
    fun folderBreadcrumb(rootLabel: String, folders: List<String>): String =
        (listOf(rootLabel) + folders)
            .map { it.displaySafe.trim() }
            .filter { it.isNotEmpty() }
            .joinToString(SEPARATOR)

    /**
     * A document read from a real path (Deep scan's direct roots): the folder that holds
     * it, under "Internal storage" when it is in shared storage. Null for a path outside
     * shared storage, which on a phone means the app's own sample data: naming the app's
     * private directory would be noise, and the row's name already says what it is.
     */
    fun directPathBreadcrumb(path: String): String? {
        val root = STORAGE_ROOTS.firstOrNull { path.startsWith(it) } ?: return null
        val folders = path.removePrefix(root).split('/').dropLast(1)
        return folderBreadcrumb(INTERNAL_STORAGE, folders)
    }

    /**
     * A library photo's album, from the media store's `RELATIVE_PATH` ("DCIM/Camera/").
     * Null when the store does not say, which is the photo picker's case: it hands out
     * a photo, not where the photo lives.
     */
    fun photoBreadcrumb(relativePath: String?): String? {
        val folders = relativePath?.split('/')?.filter { it.isNotBlank() } ?: return null
        if (folders.isEmpty()) return null
        return folderBreadcrumb(INTERNAL_STORAGE, folders)
    }

    /** A photo's file name for display, or null when the provider gave none. */
    fun photoFileName(displayName: String?): String? =
        displayName?.displaySafe?.trim()?.takeIf { it.isNotEmpty() }

    /**
     * The row label for the photo at [index] (0-based) in a scan, matching iOS's
     * "Photo 9 · 5 Dec 2026, 14:03". The number stays even when the date is known:
     * photos imported together share a timestamp to the second, and three rows reading
     * the same date could not be told apart (iOS records the same finding).
     *
     * [takenAtMillis] is null when the media store has no date for the photo; the label
     * is then the bare "Photo 9". [format] is injected so tests pin a locale and zone.
     */
    fun photoLabel(
        index: Int,
        takenAtMillis: Long?,
        format: DateFormat = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT),
    ): String {
        val base = "Photo ${index + 1}"
        if (takenAtMillis == null || takenAtMillis <= 0) return base
        return "$base · ${format.format(Date(takenAtMillis))}"
    }

    /**
     * Display names for the file paths of one Insights record.
     *
     * A photo is recorded under its content identity (`photo:<hash>`), and the human
     * label lives only in the live session, not in the persisted signature. So photos are
     * numbered by sorted identity, "Photo 1", "Photo 2", and a record holding a single
     * photo says "Photo". This is iOS's `InsightsDetailView.displayName`, ported: before
     * it, Android drew the hash itself as the photo's name.
     */
    fun insightsNames(
        paths: Collection<String>,
        // A photo's saved file name ([PhotoRef.name]), when the record kept one: then the
        // photo is named "IMG_2041.jpg", the name the user's gallery shows.
        photoNames: Map<String, String?> = emptyMap(),
    ): Map<String, String> {
        val photos = paths.filter { it.startsWith(PHOTO_PREFIX) }.distinct().sorted()
        val ordinal = photos.withIndex().associate { (i, p) -> p to i + 1 }
        return paths.distinct().associateWith { path ->
            when {
                !path.startsWith(PHOTO_PREFIX) -> path.displaySafeFileName
                photoFileName(photoNames[path]) != null -> photoFileName(photoNames[path])!!
                photos.size > 1 -> "Photo ${ordinal.getValue(path)}"
                else -> "Photo"
            }
        }
    }
}

/**
 * A history record's findings grouped by file, for Scan Detail's "Finding Locations".
 *
 * Narrowed to the bands the app reports ([sensitivity]), as the record's totals already
 * are: the list under "Total Findings: 74" must add up to 74. [band], when set, narrows
 * to one band, which is what tapping a High/Med/Low count does.
 */
object HistoryLocations {
    /** One location of a scan in Scan Detail: its record, files, and display names. */
    data class Section(
        val record: ScanRecord,
        val files: Map<String, List<SignedFinding>>,
        val names: Map<String, String>,
    ) {
        val count: Int get() = files.values.sumOf { it.size }
    }

    /**
     * [records] as Scan Detail sections: locations with nothing at this level dropped, and
     * the rest worst first (most High, then Medium, then Low), so the location to look at
     * is at the top.
     */
    fun sections(
        records: List<ScanRecord>,
        sensitivity: FindingSensitivity,
        band: Confidence? = null,
    ): List<Section> = records.map { r ->
        val files = group(r.findings, sensitivity, band)
        Section(r, files, FindingSource.insightsNames(files.keys, r.photoRefs.mapValues { it.value.name }))
    }.filter { it.files.isNotEmpty() }
        .sortedWith(compareByDescending<Section> { s -> s.files.values.sumOf { l -> l.count { it.confidence == Confidence.HIGH } } }
            .thenByDescending { s -> s.files.values.sumOf { l -> l.count { it.confidence == Confidence.MEDIUM } } }
            .thenByDescending { it.count })

    /** The scan's band totals at [sensitivity]: the sum over its locations. */
    fun totals(records: List<ScanRecord>, sensitivity: FindingSensitivity): HomeLandingData.Bands {
        val b = records.map { HomeLandingData.bandsOf(it, sensitivity) }
        return HomeLandingData.Bands(b.sumOf { it.high }, b.sumOf { it.medium }, b.sumOf { it.low })
    }

    /** Every record of [record]'s scan session, newest first; just [record] when it has none. */
    fun sessionOf(records: List<ScanRecord>, record: ScanRecord): List<ScanRecord> =
        if (record.sessionId.isEmpty()) listOf(record)
        else records.filter { it.sessionId == record.sessionId }.sortedByDescending { it.dateMillis }

    fun group(
        findings: List<SignedFinding>,
        sensitivity: FindingSensitivity,
        band: Confidence? = null,
    ): Map<String, List<SignedFinding>> =
        findings
            .filter { sensitivity.includes(it.confidence) && (band == null || it.confidence == band) }
            .groupBy { it.signature.filePath }
            .toSortedMap()
}

/**
 * The words around a picture that shows sensitive data. Shared by the photo and the
 * document preview so the two say the same thing, and matching iOS's
 * `PhotoPictureText` for the photo case.
 */
object PreviewText {
    const val PHOTO_HIDDEN_TITLE = "Photo hidden"
    const val PHOTO_HIDDEN_REASON = "This photo shows the sensitive text itself. Tap Reveal to see it."

    const val DOCUMENT_HIDDEN_TITLE = "Preview hidden"
    const val DOCUMENT_HIDDEN_REASON =
        "The preview shows the file's contents, including the sensitive values. Tap Reveal to see it."

    /** Over the pictures when one row stands for several photos holding the same text. */
    fun sharedRow(count: Int): String? =
        if (count > 1) "$count photos hold this same text, so they share this row." else null

    /** When the file could not be drawn, said rather than leaving an empty frame. */
    const val UNAVAILABLE = "This file can't be shown here. It may have moved, or its format can't be previewed."
}
