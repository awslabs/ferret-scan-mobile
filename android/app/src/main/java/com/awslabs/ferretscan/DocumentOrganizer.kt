// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.HelpOutline
import androidx.compose.material.icons.automirrored.filled.InsertDriveFile
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Code
import androidx.compose.material.icons.filled.DataObject
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Slideshow
import androidx.compose.material.icons.filled.TableChart
import androidx.compose.material.icons.filled.Warning
import androidx.compose.ui.graphics.vector.ImageVector
import java.text.Normalizer

/**
 * Friendly file categories used to group a large folder into digestible sections,
 * derived from the file extension. Mirrors the iOS `FileCategory` (same names,
 * same extension buckets, same display order). Shared by both the document-list
 * organizer and the finding-level "All Findings" organizer.
 */
enum class FileCategory(val label: String, val icon: ImageVector) {
    DOCUMENTS("Documents", Icons.Default.Description),
    SPREADSHEETS("Spreadsheets", Icons.Default.TableChart),
    PRESENTATIONS("Presentations", Icons.Default.Slideshow),
    IMAGES("Images", Icons.Default.Image),
    AUDIO("Audio", Icons.Default.GraphicEq),
    CODE("Code", Icons.Default.Code),
    DATA("Data & Config", Icons.Default.DataObject),
    OTHER("Other", Icons.AutoMirrored.Filled.InsertDriveFile);

    /** Stable display order for sections (declaration order). */
    val order: Int get() = ordinal

    companion object {
        fun from(ext: String): FileCategory {
            val e = ext.lowercase().removePrefix(".")
            return when {
                e in docExts -> DOCUMENTS
                e in sheetExts -> SPREADSHEETS
                e in slideExts -> PRESENTATIONS
                e in imageExts -> IMAGES
                e in audioExts -> AUDIO
                e in codeExts -> CODE
                e in dataExts -> DATA
                else -> OTHER
            }
        }

        private val docExts = setOf("pdf", "doc", "docx", "odt", "rtf", "txt", "text", "md", "markdown", "rst")
        private val sheetExts = setOf("xls", "xlsx", "ods", "csv", "tsv")
        private val slideExts = setOf("ppt", "pptx", "odp")
        private val imageExts = setOf("png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "heic", "heif", "webp", "raw", "cr2", "nef", "arw")
        private val audioExts = setOf("mp3", "wav", "flac", "aac", "m4a", "ogg", "opus", "wma")
        private val codeExts = setOf("go", "py", "js", "ts", "java", "c", "cpp", "h", "hpp", "rb", "rs", "cs", "php", "sh", "bash", "zsh", "sql", "html", "htm", "css", "scss", "sass", "less")
        private val dataExts = setOf("json", "jsonl", "ndjson", "yaml", "yml", "toml", "xml", "ini", "conf", "config", "env", "log")
    }
}

/** How the document list is grouped. */
enum class DocGroupMode(val label: String, val icon: ImageVector) {
    NONE("None", Icons.AutoMirrored.Filled.InsertDriveFile),
    TYPE("File type", Icons.Default.Description),
    FINDINGS("Findings", Icons.Default.Warning);   // only meaningful after a content scan
}

/** How documents are ordered within each group (and overall when ungrouped). */
enum class DocSortMode(val label: String) {
    NAME("Name"),
    SIZE_DESC("Largest first"),
    FINDINGS_DESC("Most findings"),
}

/** A rendered section of the document list. */
data class DocumentSection(
    val title: String,
    val icon: ImageVector?,
    val documents: List<FoundDocument>,
) {
    val id: String get() = title
    val count: Int get() = documents.size
}

/**
 * Pure, testable grouping/sorting/filtering of the document list. A direct port of
 * the iOS `DocumentOrganizer` — same filter → sort → group pipeline, same section
 * titles ("N documents", "<Category> · N", "<Bucket> · N"), same findings buckets.
 */
object DocumentOrganizer {
    /**
     * Findings-risk buckets, worst first. This list drives ORDER *and* INCLUSION —
     * sections are built by mapping over it — so a bucket omitted here silently drops
     * its documents from the list.
     *
     * "Not fully scanned" sits ABOVE "Clean" deliberately: a file the engine could not
     * read is unresolved, not safe, and grouping it under a green heading is the
     * false-clean defect this bucket exists to prevent.
     */
    private val findingsBuckets =
        listOf("Needs review", "Low confidence", "Not fully scanned", "Clean", "Not scanned")

    fun organize(
        documents: List<FoundDocument>,
        findings: Map<String, FileFindings>,
        group: DocGroupMode,
        sort: DocSortMode,
        search: String,
    ): List<DocumentSection> {
        // 1. Filter by search (case/diacritic-insensitive substring on name).
        val query = search.trim()
        val filtered = if (query.isEmpty()) documents
        else documents.filter { it.name.containsInsensitive(query) }

        // 2. Sort the whole set first; grouping preserves this order.
        val sorted = sortDocuments(filtered, sort, findings)

        // 3. Group.
        return when (group) {
            DocGroupMode.NONE ->
                if (sorted.isEmpty()) emptyList()
                else listOf(DocumentSection(sectionTitle(sorted.size), icon = null, documents = sorted))

            DocGroupMode.TYPE ->
                sorted.groupBy { FileCategory.from(it.ext) }
                    .toList()
                    .sortedBy { it.first.order }
                    .map { (cat, docs) ->
                        DocumentSection("${cat.label} · ${docs.size}", cat.icon, docs)
                    }

            DocGroupMode.FINDINGS -> {
                val byBucket = sorted.groupBy { bucket(it, findings) }
                findingsBuckets.mapNotNull { name ->
                    val docs = byBucket[name]
                    if (docs.isNullOrEmpty()) null
                    else DocumentSection("$name · ${docs.size}", bucketIcon(name), docs)
                }
            }
        }
    }

    private fun sectionTitle(count: Int): String = pluralize(count, "document")

    private fun sortDocuments(
        docs: List<FoundDocument>,
        sort: DocSortMode,
        findings: Map<String, FileFindings>,
    ): List<FoundDocument> = when (sort) {
        DocSortMode.NAME ->
            docs.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })

        DocSortMode.SIZE_DESC ->
            docs.sortedByDescending { it.size }

        DocSortMode.FINDINGS_DESC ->
            // Rank by (high, medium, total); ties fall back to name.
            docs.sortedWith(
                compareByDescending<FoundDocument> { findings[it.path]?.high ?: 0 }
                    .thenByDescending { findings[it.path]?.medium ?: 0 }
                    .thenByDescending { findings[it.path]?.findingCount ?: 0 }
                    .thenComparing(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })
            )
    }

    /** Which findings bucket a document falls into. */
    private fun bucket(doc: FoundDocument, findings: Map<String, FileFindings>): String {
        val f = findings[doc.path] ?: return "Not scanned"
        return when {
            f.high > 0 || f.medium > 0 -> "Needs review"
            f.low > 0 -> "Low confidence"
            // "Clean" means no findings AND the engine actually read the whole file —
            // the same definition the detail screen and the exported report use. A file
            // that errored or was only partly read comes back with zero findings and an
            // EMPTY error, so without these two checks the aggregate list filed it
            // under a green "Clean" heading. That is the false-clean defect, on the one
            // surface still showing it after the detail view and the export were fixed.
            f.error.isNotEmpty() || f.incomplete -> "Not fully scanned"
            else -> "Clean"
        }
    }

    private fun bucketIcon(name: String): ImageVector = when (name) {
        "Needs review" -> Icons.Default.Warning
        "Low confidence" -> Icons.AutoMirrored.Filled.HelpOutline
        "Clean" -> Icons.Default.CheckCircle
        // Deliberately NOT CheckCircle: the whole point is that it does not read as a
        // pass. Schedule is what the detail screen's partial-scan notice already uses.
        "Not fully scanned" -> Icons.Default.Schedule
        else -> Icons.Default.Search
    }
}

/**
 * Case- AND diacritic-insensitive substring test, matching the iOS
 * `.caseInsensitive, .diacriticInsensitive` search options: "café" matches "cafe"
 * and vice versa, in either case.
 */
fun String.containsInsensitive(query: String): Boolean =
    foldForSearch().contains(query.foldForSearch())

/** Lowercase and strip combining diacritical marks for insensitive comparison. */
private fun String.foldForSearch(): String =
    Normalizer.normalize(this, Normalizer.Form.NFD)
        .replace(Regex("\\p{Mn}+"), "")
        .lowercase()
