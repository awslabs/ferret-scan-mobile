// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.HelpOutline
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Gavel
import androidx.compose.material.icons.filled.RemoveCircleOutline
import androidx.compose.material.icons.filled.Science
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Tag
import androidx.compose.material.icons.filled.Warning
import androidx.compose.ui.graphics.vector.ImageVector

/**
 * A finding paired with the file it came from, so findings from every scanned file
 * can be browsed together in one aggregated list. Mirrors iOS `FlatFinding`.
 */
data class FlatFinding(
    val finding: Finding,
    val filePath: String,
    val fileName: String,
    val fileExt: String,
) {
    val id: String get() = "$filePath#${finding.id}"
    val category: FileCategory get() = FileCategory.from(fileExt)
}

/** How the aggregated findings list is grouped. */
enum class FindingGroup(val label: String, val icon: ImageVector) {
    CONFIDENCE("Confidence", Icons.Default.Speed),
    TYPE("Data type", Icons.Default.Tag),
    FILE_TYPE("File type", Icons.Default.Folder),
    FILE("File", Icons.Default.Description),
    VERDICT("Verdict", Icons.Default.Gavel),
}

/** How findings are ordered within each group. */
enum class FindingSort(val label: String) {
    CONFIDENCE_DESC("Highest confidence"),
    TYPE("Data type"),
    FILE_NAME("File name"),
    LINE("Line number"),
}

/** A rendered section of the aggregated findings list. */
data class FindingSection(
    val title: String,
    val icon: ImageVector?,
    // Drives a colored dot when grouping by confidence; null otherwise.
    val colorKey: Confidence?,
    val findings: List<FlatFinding>,
    // A STABLE, UNIQUE identity for this section — the group's discriminator (e.g.
    // the file path when grouping by File), NOT the display [title]. Two files that
    // share a name in different folders can yield the same title ("report.pdf · 2"),
    // so keying a LazyColumn header on the title would collide and crash Compose;
    // the discriminator key does not. Defaults to the title for groupings whose
    // titles are already unique (confidence/verdict/category).
    val key: String = title,
) {
    val id: String get() = key
    val count: Int get() = findings.size
}

/**
 * Pure, testable flatten + group + sort + filter over all files' findings. A direct
 * port of the iOS `FindingsOrganizer` — same section titles ("<Label> · N"), same
 * group orderings (confidence High→Low; verdict likely_real→uncertain→likely_test→
 * unclassified; type/fileType/file by descending count / category order), same
 * "matches type title OR file name" search.
 */
object FindingsOrganizer {

    /** Flatten every file's findings into one list with file context attached. */
    fun flatten(documents: List<FoundDocument>, findings: Map<String, FileFindings>): List<FlatFinding> =
        documents.flatMap { doc ->
            val f = findings[doc.path] ?: return@flatMap emptyList()
            f.findings.map { FlatFinding(it, doc.path, doc.name, doc.ext) }
        }

    fun organize(
        flat: List<FlatFinding>,
        group: FindingGroup,
        sort: FindingSort,
        search: String,
    ): List<FindingSection> {
        // 1. Filter by search — matches data-type title OR file name.
        val query = search.trim()
        val filtered = if (query.isEmpty()) flat
        else flat.filter {
            it.finding.typeTitle.containsInsensitive(query) || it.fileName.containsInsensitive(query)
        }

        // 2. Sort the whole set; grouping preserves this order.
        val sorted = sortFindings(filtered, sort)

        // 3. Group.
        return when (group) {
            FindingGroup.CONFIDENCE ->
                orderedSections(
                    sorted,
                    keys = listOf(Confidence.HIGH, Confidence.MEDIUM, Confidence.LOW),
                    key = { it.finding.confidence },
                    title = { "${it.label} confidence" },
                    icon = { null },
                    color = { it },
                )

            FindingGroup.TYPE ->
                sorted.groupBy { it.finding.type }
                    .map { (type, vals) ->
                        FindingSection(
                            "${vals.first().finding.typeTitle} · ${vals.size}",
                            iconFor(type), colorKey = null, findings = vals,
                            // Key on the raw type id: two distinct ids could in
                            // principle resolve to the same typeTitle.
                            key = "type:$type",
                        )
                    }
                    .sortedByDescending { it.count }

            FindingGroup.FILE_TYPE ->
                sorted.groupBy { it.category }
                    .toList()
                    .sortedBy { it.first.order }
                    .map { (cat, vals) ->
                        FindingSection("${cat.label} · ${vals.size}", cat.icon, colorKey = null, findings = vals)
                    }

            FindingGroup.FILE ->
                sorted.groupBy { it.filePath }
                    .map { (path, vals) ->
                        FindingSection(
                            "${vals.first().fileName} · ${vals.size}",
                            Icons.Default.Description, colorKey = null, findings = vals,
                            // Key on the full path: same-named files in different
                            // folders share a display title but not a path.
                            key = "file:$path",
                        )
                    }
                    .sortedByDescending { it.count }

            FindingGroup.VERDICT ->
                orderedSections(
                    sorted,
                    keys = listOf("likely_real", "uncertain", "likely_test", ""),
                    key = { it.finding.verdict },
                    title = { verdictTitle(it) },
                    icon = { verdictIcon(it) },
                    color = { null },
                )
        }
    }

    // --- helpers ---

    private fun sortFindings(items: List<FlatFinding>, sort: FindingSort): List<FlatFinding> = when (sort) {
        FindingSort.CONFIDENCE_DESC ->
            items.sortedByDescending { it.finding.confidenceScore }
        FindingSort.TYPE ->
            items.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.finding.typeTitle })
        FindingSort.FILE_NAME ->
            items.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.fileName })
        FindingSort.LINE ->
            // Case-SENSITIVE filename order then line, matching the iOS tuple sort
            // `($0.fileName, $0.finding.line) < …` (Swift String `<` is case-sensitive
            // Unicode-scalar order — unlike the localizedStandardCompare used by the
            // other sorts). Keeps the two platforms' "Line number" ordering identical.
            items.sortedWith(
                compareBy(FlatFinding::fileName).thenBy { it.finding.line }
            )
    }

    /** Build sections in a fixed key order, dropping empties. */
    private fun <K> orderedSections(
        items: List<FlatFinding>,
        keys: List<K>,
        key: (FlatFinding) -> K,
        title: (K) -> String,
        icon: (K) -> ImageVector?,
        color: (K) -> Confidence?,
    ): List<FindingSection> {
        val grouped = items.groupBy(key)
        return keys.mapNotNull { k ->
            val vals = grouped[k]
            if (vals.isNullOrEmpty()) null
            else FindingSection("${title(k)} · ${vals.size}", icon(k), color(k), vals)
        }
    }

    private fun verdictTitle(v: String): String = when (v) {
        "likely_real" -> "Likely real"
        "likely_test" -> "Likely test / placeholder"
        "uncertain" -> "Uncertain"
        else -> "Unclassified"
    }

    private fun verdictIcon(v: String): ImageVector = when (v) {
        "likely_real" -> Icons.Default.Warning
        "likely_test" -> Icons.Default.Science
        "uncertain" -> Icons.AutoMirrored.Filled.HelpOutline
        else -> Icons.Default.RemoveCircleOutline
    }
}
