// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

/**
 * The two ways the "All Results" page can list a scan: individual findings, or the
 * files they came from. A deep-link from the Dashboard picks the mode that fits the
 * thing tapped (a finding type / confidence → Findings; a file-health segment →
 * Files).
 */
enum class ResultsMode(val label: String) {
    FINDINGS("Findings"),
    FILES("Files"),
}

/**
 * File-health filter for the Files view. "Clean" means a file that was fully read AND
 * reported zero findings ([FileFindings.isVerifiedClean]) — NOT merely "scanned with zero
 * findings", which is what this comment used to say and is why the code matched it: a file
 * the engine could not read reports zero findings too, so that definition let the
 * Clean-only list fill up with files whose contents are unknown. "High-risk" means at least
 * one HIGH finding. Only meaningful in [ResultsMode.FILES].
 */
enum class FileHealthFilter(val label: String) {
    ALL("All files"),
    WITH_FINDINGS("With findings"),
    CLEAN_ONLY("Clean only"),
    HIGH_RISK("High-risk"),
}

/**
 * The active filter for the All Results page: which mode, plus the optional
 * finding-level narrowing (a specific data type / confidence band / verdict) and
 * the file-level health filter. All fields are independent; [none] is the unfiltered
 * default. Deep-links from the Dashboard construct a specific instance (e.g.
 * [findingsOfType], [findingsOfConfidence], [files]).
 *
 * Kept as a plain data class (Serializable-friendly for rememberSaveable via its
 * primitive/enum fields) so the whole filter can be threaded through navigation.
 */
data class ResultsFilter(
    val mode: ResultsMode = ResultsMode.FINDINGS,
    // Findings-view narrowing (null = no narrowing on that axis):
    val type: String? = null,
    val confidence: Confidence? = null,
    val verdict: String? = null,
    // Files-view narrowing:
    val health: FileHealthFilter = FileHealthFilter.ALL,
) {
    /** True when nothing is narrowed within the current mode (search aside). */
    val isNarrowed: Boolean
        get() = when (mode) {
            ResultsMode.FINDINGS -> type != null || confidence != null || verdict != null
            ResultsMode.FILES -> health != FileHealthFilter.ALL
        }

    companion object {
        val none = ResultsFilter()
        fun findingsOfType(type: String) = ResultsFilter(ResultsMode.FINDINGS, type = type)
        fun findingsOfConfidence(c: Confidence) = ResultsFilter(ResultsMode.FINDINGS, confidence = c)
        fun findingsOfVerdict(v: String) = ResultsFilter(ResultsMode.FINDINGS, verdict = v)
        fun allFindings() = ResultsFilter(ResultsMode.FINDINGS)
        fun files(health: FileHealthFilter) = ResultsFilter(ResultsMode.FILES, health = health)

        /**
         * Saver so an edited filter can live in rememberSaveable: user chip edits
         * survive rotation, process death, and time spent on a pushed detail screen.
         */
        val Saver = androidx.compose.runtime.saveable.listSaver<ResultsFilter, String?>(
            save = { listOf(it.mode.name, it.type, it.confidence?.name, it.verdict, it.health.name) },
            restore = {
                ResultsFilter(
                    mode = runCatching { ResultsMode.valueOf(it[0]!!) }.getOrDefault(ResultsMode.FINDINGS),
                    type = it[1],
                    confidence = it[2]?.let { c -> runCatching { Confidence.valueOf(c) }.getOrNull() },
                    verdict = it[3],
                    health = runCatching { FileHealthFilter.valueOf(it[4]!!) }.getOrDefault(FileHealthFilter.ALL),
                )
            },
        )
    }
}

/** A file row for the Files view: the document plus its findings summary (if scanned). */
data class ResultFileRow(
    val doc: FoundDocument,
    val findings: FileFindings?,   // null = not scanned (shouldn't happen post-scan)
) {
    val findingCount: Int get() = findings?.findingCount ?: 0
    val high: Int get() = findings?.high ?: 0
    val medium: Int get() = findings?.medium ?: 0
    val low: Int get() = findings?.low ?: 0
    // Zero findings is NOT enough: a file the engine could not read also reports zero,
    // so "Clean only" used to admit exactly the files whose contents are unknown. The
    // shared predicate is the single definition — see FileFindings.isVerifiedClean.
    val isClean: Boolean get() = findings?.isVerifiedClean == true
    val topConfidence: Confidence get() = findings?.topConfidence ?: Confidence.LOW
}

/**
 * Pure filtering for the All Results page. Finding-level narrowing runs over the
 * flattened list; file-level narrowing runs over the documents. Kept separate from
 * the UI and from [FindingsOrganizer] (which still owns grouping/sorting) so the
 * filter rules are unit-testable.
 */
object ResultsFilterer {

    /** Apply the finding-level narrowing of [filter] to a flattened findings list. */
    fun filterFindings(flat: List<FlatFinding>, filter: ResultsFilter): List<FlatFinding> =
        flat.filter { ff ->
            (filter.type == null || ff.finding.type == filter.type) &&
                (filter.confidence == null || ff.finding.confidence == filter.confidence) &&
                (filter.verdict == null || ff.finding.verdict == filter.verdict)
        }

    /**
     * Build the Files view rows for [documents], applying the [FileHealthFilter].
     * Rows are sorted worst-first (high, then total findings, then name) so the most
     * important files surface at the top — matching the app's worst-first ordering.
     */
    fun fileRows(
        documents: List<FoundDocument>,
        findingsByPath: Map<String, FileFindings>,
        filter: ResultsFilter,
    ): List<ResultFileRow> {
        val rows = documents.map { ResultFileRow(it, findingsByPath[it.path]) }
        val kept = rows.filter { row ->
            when (filter.health) {
                FileHealthFilter.ALL -> true
                FileHealthFilter.WITH_FINDINGS -> row.findingCount > 0
                FileHealthFilter.CLEAN_ONLY -> row.isClean
                FileHealthFilter.HIGH_RISK -> row.high > 0
            }
        }
        return kept.sortedWith(
            compareByDescending<ResultFileRow> { it.high }
                .thenByDescending { it.findingCount }
                .thenComparing(compareBy(String.CASE_INSENSITIVE_ORDER) { it.doc.name })
        )
    }

    /** Case/diacritic-insensitive search over a file row (matches the document name). */
    fun matchesSearch(row: ResultFileRow, query: String): Boolean =
        query.isBlank() || row.doc.name.containsInsensitive(query.trim())
}
