// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream

/**
 * Deduplication key for a finding across scans. Two findings are "the same" if they
 * match on these fields — even across different scans of the same folder — so a
 * rescan only surfaces genuinely new findings. Mirrors iOS `FindingSignature`.
 *
 * NOTE: the masked shape (never the raw value) is part of the key, so nothing
 * sensitive is persisted — the on-device-only, masked-by-default invariant holds.
 */
data class FindingSignature(
    val filePath: String,
    val validator: String,
    val type: String,
    val line: Int,
    val masked: String,
    /**
     * Which occurrence this is among findings sharing all the fields above, in the
     * engine's deterministic order: 0 for the first, 1 for the second, and so on.
     *
     * Without it the identity is value-BLIND, because `masked` erases the value's
     * characters: three different SSNs on one line all mask to `•••-••-••••`, so they
     * collapsed into ONE signature. Two visible consequences, both reproduced against
     * a real 6-file scan (128 findings, 87 signatures):
     *
     *  - **All-Time Total read LOWER than Active Findings** (90 vs 131). Active sums
     *    raw `totalFindings`; all-time counts distinct signatures. A total below the
     *    active count reads as broken no matter how it is explained.
     *  - **"New (Last Scan)" missed a genuinely new value** landing on an
     *    already-flagged line: the set difference saw no new signature, so the delta
     *    stayed flat and the reminder never fired. (Found independently on iOS —
     *    `InsightsDeltaTests.swift` pinned it as a defect there.)
     *
     * Why an occurrence index and NOT [Finding.ordinal], which solves the same
     * collision for LazyColumn keys: `ordinal` is the finding's position in the whole
     * FILE, so deleting one finding shifts every later ordinal, and a set difference
     * would then report untouched findings as new. The occurrence index is scoped to
     * the group, so it is stable under unrelated edits elsewhere in the file.
     *
     * Still value-blind by design — the raw value is never persisted (§7.2), and
     * confidence stays out of identity so a band wobble is not a "new" finding.
     *
     * MIGRATION: records written before this field decode with `occurrence = 0`
     * ([InsightsJson.decode] uses `optInt`), which is exactly their old identity, so
     * history is preserved and nothing is double-counted. Those older records already
     * collapsed their duplicates before persisting, so their counts cannot be repaired
     * retroactively — the numbers become correct for scans recorded from here on.
     */
    val occurrence: Int = 0,
)

/**
 * A persisted finding = its dedup [signature] plus its confidence band. Confidence
 * is deliberately kept OUT of [FindingSignature] (identity) — a confidence wobble
 * across scans must not count as a "new" finding — but IS stored here so the
 * All-Time Breakdown can group by Risk. Mirrors iOS storing confidence on the
 * record's finding while excluding it from the signature (SPEC §2.12).
 */
data class SignedFinding(
    val signature: FindingSignature,
    val confidence: Confidence,
)

/** One completed scan event, stored persistently. Mirrors iOS `ScanRecord`. */
/**
 * Where a photo row of a record can be found again: its media-store handle and its file
 * name. A handle and a name, never the image or its text, and only for photos that had
 * findings. iOS keeps the photo library identifier for the same reason (SPEC §2.11).
 */
data class PhotoRef(val uri: String, val name: String? = null)

data class ScanRecord(
    val id: String,               // stable unique id (UUID string)
    val dateMillis: Long,         // epoch millis; stamped by the caller
    val folderPath: String,
    val folderName: String,
    val totalFiles: Int,
    val totalFindings: Int,
    val highCount: Int,
    val mediumCount: Int,
    val lowCount: Int,
    val findings: List<SignedFinding>,
    val newFindingsCount: Int,
    /**
     * Findings present in the PREVIOUS scan of this same location and absent from this
     * one — cleaned up, deleted, or moved out. The counterpart of [newFindingsCount],
     * and the number the user actually wants after tidying a folder: "no current
     * findings" alone does not say whether the exposure was dealt with or simply not
     * looked for.
     *
     * Stored per record rather than derived, so all-time remediation is a sum of EVENTS.
     * That distinction matters: remediate → the finding returns → remediate again is
     * **2**, which no set difference over the whole history can express. It also means
     * the count is computed with the coverage context available at the moment of the
     * scan (see [coverageKey]), which a later replay would have to reconstruct.
     *
     * Defaulted, so records written before this field decode as 0. Their remediation is
     * genuinely unknown — not zero — so the all-time figure is understated for pre-field
     * history and becomes correct from here on, the same posture the `occurrence`
     * migration took.
     */
    val remediatedCount: Int = 0,
    /**
     * For a photo record: each `photo:<hash>` row's [PhotoRef], so Scan Detail can name
     * the photo and open it again. Empty for folders, and for records written before this
     * field, which then show "Photo N" as before.
     */
    val photoRefs: Map<String, PhotoRef> = emptyMap(),
    /**
     * A stable fingerprint of WHAT THIS SCAN WAS ABLE TO FIND, so two scans of the same
     * location are only compared when they were looking for the same things.
     *
     * Without it, turning a detector off makes every finding it used to produce vanish,
     * and a naive diff would report that as remediation — the app congratulating the user
     * for data that is still sitting on the device. The comparison is skipped entirely
     * when either side's key is empty (pre-field records, so unknown) or the two differ.
     *
     * Only the DETECTOR set goes in. The sensitivity level deliberately does not: records
     * store unfiltered findings, so changing what is displayed cannot move what is
     * stored. A file disappearing from the folder DOES count as remediation — from that
     * location's point of view the exposure is gone, which is the honest reading.
     */
    val coverageKey: String = "",
    /**
     * Which SCAN this record was part of, when one user action produced several.
     *
     * A device scan reads Downloads, Camera and Pictures and writes one record per location —
     * it has to, because everything in Insights is keyed on `folderPath` and dedup diffs
     * against the previous scan of the SAME place. But "your latest scan" is then not any one
     * of those records. Without this the Home card picked the newest record by date, which for
     * three records written milliseconds apart is arbitrary: a device scan that found 74
     * findings in Downloads displayed "Pictures — All Clear", because Pictures happened to be
     * recorded last. Observed on a real scan, which is how it was found.
     *
     * Defaulted to empty for records written before the field; [InsightsMath.latestSession]
     * treats an empty id as a session of one, which is exactly what those records were.
     */
    val sessionId: String = "",
) {
    /** Just the dedup signatures (identity), for set math. */
    val signatures: List<FindingSignature> get() = findings.map { it.signature }
}

/** Remediation as the two numbers the UI shows. Mirrors nothing on iOS — see [InsightsMath.remediation]. */
data class RemediationCounts(
    /** Cleaned up since the previous scan of the most recently scanned location. */
    val thisScan: Int,
    /** Every remediation event across the stored history. */
    val allTime: Int,
)

/**
 * Aggregated data point for the trend chart. [active] is the total findings across
 * the latest scan of every location as of this point (rises AND falls — the honest
 * risk-over-time signal); [newCount] is findings first seen in this scan. Mirrors
 * iOS `TrendPoint.activeExposure`.
 */
data class TrendPoint(
    val id: String,
    val dateMillis: Long,
    val active: Int,
    val newCount: Int,
    val folderName: String,
)

/** A dimension the All-Time Breakdown can group by. Mirrors iOS `BreakdownDimension`. */
enum class BreakdownDimension(val label: String) { TYPE("Type"), RISK("Risk"), LOCATION("Location") }

/** How the Scan History list is grouped. Mirrors iOS (flat / by week / by month). */
enum class HistoryGrouping(val label: String) { FLAT("Flat"), WEEK("By week"), MONTH("By month") }

/** A collapsible period section of scan history: a header label + its records (newest first). */
data class HistoryGroup(val title: String, val records: List<ScanRecord>)

/** One (type, count) row for the widget's top-types breakdown. */
data class WidgetTypeCount(val type: String, val count: Int)

/**
 * The immutable snapshot the home-screen widget renders — current active exposure
 * plus enough context for the medium/large layouts. Aggregates only (no folder
 * names, no masked values, no paths). Built by [InsightsMath.widgetSnapshot].
 */
data class WidgetSnapshot(
    val totalFindings: Int = 0,
    val high: Int = 0,
    val medium: Int = 0,
    val low: Int = 0,
    val locationCount: Int = 0,
    val lastScanMillis: Long? = null,
    val hasScanned: Boolean = false,
    val topTypes: List<WidgetTypeCount> = emptyList(),
)

/**
 * Pure, testable core of the insights history: given an immutable list of
 * [ScanRecord]s it computes every stat the Insights screen shows, and derives the
 * next list when a scan is appended (dedup + 200-cap). No Android dependency, so
 * the subtle dedup/trend math is unit-testable exactly like the organizers.
 *
 * A direct port of the iOS `InsightsStore` computed properties and `recordScan`
 * dedup logic.
 */
object InsightsMath {
    /** Cap total stored records so history storage stays bounded (matches iOS: 1000). */
    const val MAX_RECORDS = 1000

    /**
     * Append a scan to [records], computing its dedup-aware `newFindingsCount`
     * against prior scans OF THE SAME FOLDER (by signature, confidence-independent),
     * then trim to [MAX_RECORDS] oldest-first. Returns the new list (does not mutate
     * the input). [id]/[dateMillis] are passed in so this stays pure.
     */
    fun appended(
        records: List<ScanRecord>,
        id: String,
        dateMillis: Long,
        folderPath: String,
        folderName: String,
        totalFiles: Int,
        findingsByPath: Map<String, FileFindings>,
        coverageKey: String = "",
        sessionId: String = "",
    ): List<ScanRecord> {
        val signed = extractSigned(findingsByPath)
        val sigSet = signed.mapTo(HashSet()) { it.signature }

        // Compared against the location's PREVIOUS scan, not against everything ever seen
        // there. Two consequences, both intended:
        //
        //  - a finding that was cleaned up and has come BACK counts as new again, which is
        //    what the user asked for and what the lifetime union could not express: it
        //    remembered the signature forever, so a returning secret was silently not new
        //    and the "new since last scan" delta stayed flat;
        //  - it makes `new` and `remediated` two directions of the same comparison, so they
        //    can never disagree about which scan they are relative to.
        val previous = previousForLocation(records, folderPath, dateMillis)
        val previousSigs = previous?.signatures?.toHashSet() ?: emptySet()
        val newSigs = sigSet - previousSigs
        // Gone since the previous scan — but only when the two scans were looking for the
        // same things. See ScanRecord.coverageKey: otherwise disabling a detector would
        // read as the user having cleaned up data that is still there.
        val comparable = previous != null &&
            previous.coverageKey.isNotEmpty() && coverageKey.isNotEmpty() &&
            previous.coverageKey == coverageKey
        val remediated = if (comparable) (previousSigs - sigSet).size else 0

        val allFindings = findingsByPath.values.flatMap { it.findings }
        val record = ScanRecord(
            id = id,
            dateMillis = dateMillis,
            folderPath = folderPath,
            folderName = folderName,
            totalFiles = totalFiles,
            totalFindings = allFindings.size,
            highCount = allFindings.count { it.confidence == Confidence.HIGH },
            mediumCount = allFindings.count { it.confidence == Confidence.MEDIUM },
            lowCount = allFindings.count { it.confidence == Confidence.LOW },
            findings = signed,
            newFindingsCount = newSigs.size,
            remediatedCount = remediated,
            coverageKey = coverageKey,
            sessionId = sessionId,
        )

        val next = records + record
        return if (next.size > MAX_RECORDS) next.takeLast(MAX_RECORDS) else next
    }

    /**
     * The most recent record for [folderPath] strictly before [dateMillis] — the scan this
     * one is a follow-up to.
     *
     * Ordered by date rather than by list position: records arrive in insertion order,
     * which is usually date order, but nothing enforces it and a clock change or an
     * imported file must not silently pick the wrong baseline.
     */
    private fun previousForLocation(
        records: List<ScanRecord>,
        folderPath: String,
        dateMillis: Long,
    ): ScanRecord? = records
        .filter { it.folderPath == folderPath && it.dateMillis < dateMillis }
        .maxByOrNull { it.dateMillis }

    /**
     * What has been cleaned up: since the last scan, and across all stored history.
     *
     * `thisScan` reads the most recent record by DATE — the scan the user just ran — so it
     * answers "did what I just tidied actually go away?". `allTime` sums every record's
     * event count, which is why remediate → return → remediate again is 2.
     *
     * Both are bounded by what is still stored: history is capped at [MAX_RECORDS], so a
     * remediation event whose record has aged out is no longer counted. That is the same
     * bound every other all-time figure here lives with.
     */
    fun remediation(records: List<ScanRecord>): RemediationCounts = RemediationCounts(
        thisScan = records.maxByOrNull { it.dateMillis }?.remediatedCount ?: 0,
        allTime = records.sumOf { it.remediatedCount },
    )

    /**
     * The coverage fingerprint for a scan running [enabledChecks].
     *
     * Order-independent (sorted) so re-selecting the same detectors in a different order is
     * the same coverage, and hashed rather than stored verbatim to keep the history file
     * small — ~19 validator ids per record across a 1000-record cap adds up. Empty in,
     * empty out: an unknown detector set must stay unknown rather than hash to a value that
     * would compare equal to another unknown one.
     */
    fun coverageKey(enabledChecks: List<String>): String =
        if (enabledChecks.isEmpty()) "" else stableHash(enabledChecks.sorted().joinToString(","))

    // --- computed stats (all pure over a records list) ---

    fun allUniqueSignatures(records: List<ScanRecord>): Set<FindingSignature> =
        records.flatMapTo(HashSet()) { it.signatures }

    fun totalUniqueFindings(records: List<ScanRecord>): Int = allUniqueSignatures(records).size

    fun totalScans(records: List<ScanRecord>): Int = records.size

    fun foldersScanned(records: List<ScanRecord>): Int = records.mapTo(HashSet()) { it.folderPath }.size

    fun lastScanNewFindings(records: List<ScanRecord>): Int = records.lastOrNull()?.newFindingsCount ?: 0

    /**
     * Every record belonging to the most recent SCAN, newest first.
     *
     * One user action can write several records — a device scan writes one per location — so
     * "the latest scan" is a set, not a record. Grouped by [ScanRecord.sessionId] rather than by
     * a time window, because records written milliseconds apart cannot be told from two scans
     * run a second apart, and guessing wrong is what made a 74-finding device scan display
     * "Pictures — All Clear".
     *
     * A record with an empty session id is its own session: that is what every record written
     * before the field actually was.
     */
    fun latestSession(records: List<ScanRecord>): List<ScanRecord> {
        val newest = records.maxByOrNull { it.dateMillis } ?: return emptyList()
        if (newest.sessionId.isEmpty()) return listOf(newest)
        return records.filter { it.sessionId == newest.sessionId }
            .sortedByDescending { it.dateMillis }
    }

    /**
     * The latest [ScanRecord] for each location (folderPath), by date. The basis for
     * "active" stats — each location counts only as of the last time it was scanned.
     */
    fun latestPerLocation(records: List<ScanRecord>): Map<String, ScanRecord> {
        val latest = HashMap<String, ScanRecord>()
        for (r in records) {
            val prev = latest[r.folderPath]
            if (prev == null || r.dateMillis >= prev.dateMillis) latest[r.folderPath] = r
        }
        return latest
    }

    /**
     * Active findings = total findings across the latest scan of every location.
     * The headline "N active" number (matches Home's Overall card + the badge).
     * Rises when a new/worse location is scanned, FALLS when a location comes back
     * cleaner — unlike the all-time unique total which only grows.
     */
    fun activeFindings(
        records: List<ScanRecord>,
        sensitivity: FindingSensitivity = FindingSensitivity.EVERYTHING,
    ): Int = latestPerLocation(records).values.sumOf { r ->
        // Band-filtered so this agrees with the Dashboard and Home about the same scan.
        // Defaulted to EVERYTHING: an unknown level must never under-report.
        (if (sensitivity.includes(Confidence.HIGH)) r.highCount else 0) +
            (if (sensitivity.includes(Confidence.MEDIUM)) r.mediumCount else 0) +
            (if (sensitivity.includes(Confidence.LOW)) r.lowCount else 0)
    }

    /**
     * The home-screen widget's snapshot of current exposure, built from the latest
     * scan of every location — the same "active" basis as [activeFindings], the Home
     * Overall card, and the Insights Active-Findings tile, so all surfaces agree.
     * Mirrors iOS `InsightsStore.makeWidgetData`.
     *
     * Aggregates ONLY: counts, a "N locations" label (never a real folder name), and
     * the top finding TYPES (never masked values or paths) — nothing here can leak a
     * file, folder, or raw value even though the widget renders in a separate process.
     */
    fun widgetSnapshot(
        records: List<ScanRecord>,
        topLimit: Int = 5,
        sensitivity: FindingSensitivity = FindingSensitivity.EVERYTHING,
    ): WidgetSnapshot {
        val latest = latestPerLocation(records).values
        // Narrowed to the bands the app REPORTS, so a home screen cannot contradict the app
        // about the same scan. Records are stored unfiltered on purpose (widening the level
        // later needs no rescan), and filtering by band is exact: a record's totalFindings is
        // highCount + mediumCount + lowCount by construction.
        val high = if (sensitivity.includes(Confidence.HIGH)) latest.sumOf { it.highCount } else 0
        val medium = if (sensitivity.includes(Confidence.MEDIUM)) latest.sumOf { it.mediumCount } else 0
        val low = if (sensitivity.includes(Confidence.LOW)) latest.sumOf { it.lowCount } else 0
        val total = high + medium + low
        // Top types across the active set (by occurrence), highest first — counted from the
        // SIGNED findings so the same band filter applies to the breakdown as to the totals.
        val typeCounts = HashMap<String, Int>()
        for (r in latest) {
            for (f in r.findings) {
                if (!sensitivity.includes(f.confidence)) continue
                typeCounts[f.signature.type] = (typeCounts[f.signature.type] ?: 0) + 1
            }
        }
        val top = typeCounts.entries
            .sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
            .take(topLimit)
            .map { WidgetTypeCount(it.key, it.value) }
        return WidgetSnapshot(
            totalFindings = total,
            high = high, medium = medium, low = low,
            locationCount = latest.size,
            lastScanMillis = records.maxOfOrNull { it.dateMillis },
            hasScanned = records.isNotEmpty(),
            topTypes = top,
        )
    }

    /**
     * Active-findings line + new-per-scan bars for the trend chart. Walks records in
     * DATE order; at each point the line is the sum of the latest-so-far findings per
     * location (so the last point equals [activeFindings]); `newCount` is signatures
     * first seen in that scan. Mirrors iOS `trendData()` (active exposure).
     */
    fun trendData(records: List<ScanRecord>): List<TrendPoint> {
        val ordered = records.sortedBy { it.dateMillis }
        val seen = HashSet<FindingSignature>()
        val latestByLocation = HashMap<String, Int>()  // folderPath -> that scan's totalFindings
        return ordered.map { record ->
            latestByLocation[record.folderPath] = record.totalFindings
            val before = seen.size
            seen.addAll(record.signatures)
            TrendPoint(
                id = record.id,
                dateMillis = record.dateMillis,
                active = latestByLocation.values.sum(),
                newCount = seen.size - before,
                folderName = record.folderName,
            )
        }
    }

    /**
     * Evenly-spaced "nice" Y-axis ticks from 0 up to a rounded ceiling ≥ [rawMax],
     * for the trend chart's gridlines/labels. Picks a step of 1/2/5×10ⁿ that yields
     * roughly [target] divisions, so labels are whole numbers and the top gridline is
     * a clean value — the Compose-Canvas equivalent of Swift Charts' automatic axis.
     * Always returns at least `[0, 1]`.
     */
    fun axisTicks(rawMax: Int, target: Int = 4): List<Int> {
        val max = rawMax.coerceAtLeast(1)
        val rough = max.toDouble() / target.coerceAtLeast(1)
        val mag = Math.pow(10.0, Math.floor(Math.log10(rough.coerceAtLeast(1.0))))
        val norm = rough / mag
        val step = (when {
            norm <= 1.0 -> 1.0
            norm <= 2.0 -> 2.0
            norm <= 5.0 -> 5.0
            else -> 10.0
        } * mag).toInt().coerceAtLeast(1)
        val top = ((max + step - 1) / step) * step
        return (0..top step step).toList()
    }

    /**
     * All-time findings grouped by the chosen [dimension], each as (label, count),
     * ordered for display. TYPE/RISK dedup over the flat unique signature set;
     * LOCATION dedups per-folder (unique signatures within each location).
     */
    fun uniqueFindings(records: List<ScanRecord>, dimension: BreakdownDimension): List<Pair<String, Int>> =
        when (dimension) {
            BreakdownDimension.TYPE -> {
                val counts = HashMap<String, Int>()
                for (sig in allUniqueSignatures(records)) counts[sig.type] = (counts[sig.type] ?: 0) + 1
                counts.entries.sortedByDescending { it.value }.map { it.key to it.value }
            }
            BreakdownDimension.RISK -> {
                // Dedup signatures, take each one's confidence from any record holding
                // it (identity excludes confidence; use the highest band seen — the
                // fail-safe, surfacing-more direction for a security tool).
                val bandBySig = HashMap<FindingSignature, Confidence>()
                for (r in records) for (sf in r.findings) {
                    val cur = bandBySig[sf.signature]
                    if (cur == null || sf.confidence.sortRank < cur.sortRank) bandBySig[sf.signature] = sf.confidence
                }
                val counts = HashMap<Confidence, Int>()
                for (band in bandBySig.values) counts[band] = (counts[band] ?: 0) + 1
                // High → Medium → Low order (not by count).
                Confidence.entries.mapNotNull { c -> counts[c]?.let { c.label to it } }
            }
            BreakdownDimension.LOCATION -> {
                // Unique signatures within each location (folderName as the stable label).
                val byLocation = HashMap<String, HashSet<FindingSignature>>()
                for (r in records) {
                    val set = byLocation.getOrPut(r.folderName) { HashSet() }
                    set.addAll(r.signatures)
                }
                byLocation.entries.sortedByDescending { it.value.size }.map { it.key to it.value.size }
            }
        }

    /** Flat mode caps the list so it stays navigable (iOS caps flat at 50). */
    const val FLAT_HISTORY_CAP = 50

    /**
     * Group scan history for display, newest-first within each group. FLAT is a
     * single capped section; WEEK/MONTH bucket by calendar period using [zoneOffsetMillis]
     * (the caller passes the device's current UTC offset so this stays pure/testable
     * — no implicit clock access). Period headers are stable labels ("This week",
     * "Week of <date>", month name/year).
     */
    fun groupedHistory(
        records: List<ScanRecord>,
        grouping: HistoryGrouping,
        zoneOffsetMillis: Int,
        nowMillis: Long,
    ): List<HistoryGroup> {
        val newestFirst = records.sortedByDescending { it.dateMillis }
        if (grouping == HistoryGrouping.FLAT) {
            val capped = newestFirst.take(FLAT_HISTORY_CAP)
            return if (capped.isEmpty()) emptyList() else listOf(HistoryGroup("", capped))
        }
        val dayMs = 86_400_000L
        fun localDayIndex(t: Long): Long = Math.floorDiv(t + zoneOffsetMillis, dayMs)
        val nowDay = localDayIndex(nowMillis)
        val out = LinkedHashMap<String, MutableList<ScanRecord>>()
        for (r in newestFirst) {
            val key = when (grouping) {
                HistoryGrouping.WEEK -> {
                    val weeksAgo = (nowDay - localDayIndex(r.dateMillis)) / 7
                    when (weeksAgo) {
                        0L -> "This week"
                        1L -> "Last week"
                        else -> "$weeksAgo weeks ago"
                    }
                }
                HistoryGrouping.MONTH -> monthLabel(r.dateMillis, zoneOffsetMillis)
                HistoryGrouping.FLAT -> ""  // unreachable
            }
            out.getOrPut(key) { mutableListOf() }.add(r)
        }
        return out.map { (title, recs) -> HistoryGroup(title, recs) }
    }

    /** "January 2026"-style label for a month bucket, in the device's local time. */
    private fun monthLabel(millis: Long, zoneOffsetMillis: Int): String {
        val cal = java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone("UTC"))
        cal.timeInMillis = millis + zoneOffsetMillis
        val month = arrayOf("January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December")[cal.get(java.util.Calendar.MONTH)]
        return "$month ${cal.get(java.util.Calendar.YEAR)}"
    }

    private fun extractSigned(findingsByPath: Map<String, FileFindings>): List<SignedFinding> {
        // One SignedFinding per finding the engine reported, distinguished by a
        // per-group occurrence index (see FindingSignature.occurrence): several
        // different values of the same masked SHAPE on one line used to collapse into
        // a single signature, which made All-Time Total read lower than Active
        // Findings and hid genuinely new values from the "new since last scan" delta.
        //
        // Files are visited in a STABLE order (sorted by path) and findings within a
        // file in the engine's own deterministic order, so the same scan of unchanged
        // content always produces the same occurrence numbers — which is what lets the
        // delta be a plain set difference.
        val bandBySig = LinkedHashMap<FindingSignature, Confidence>()
        val seenInGroup = HashMap<FindingSignature, Int>()
        for ((path, file) in findingsByPath.entries.sortedBy { it.key }) {
            for (f in file.findings) {
                // The group key is the value-blind identity; occurrence 0 for the
                // first finding in that group, 1 for the next, and so on.
                val group = FindingSignature(path, f.validator, f.type, f.line, f.masked)
                val n = seenInGroup.getOrDefault(group, 0)
                seenInGroup[group] = n + 1
                val sig = group.copy(occurrence = n)
                // Distinct occurrences no longer merge, so this only resolves a true
                // duplicate (identical group AND occurrence) — keep the strongest band
                // so Risk grouping is never undercounted.
                val cur = bandBySig[sig]
                if (cur == null || f.confidence.sortRank < cur.sortRank) bandBySig[sig] = f.confidence
            }
        }
        return bandBySig.map { (sig, band) -> SignedFinding(sig, band) }
    }
}

/**
 * JSON (de)serialization for the insights history. Kept separate from [InsightsMath]
 * so the math stays dependency-free and this stays trivially reviewable. Uses
 * `org.json` (already the app's JSON layer in Bridge.kt) rather than adding a
 * serialization dependency.
 */
object InsightsJson {
    fun encode(records: List<ScanRecord>): String {
        val arr = JSONArray()
        for (r in records) {
            val sigs = JSONArray()
            for (sf in r.findings) {
                val s = sf.signature
                sigs.put(JSONObject().apply {
                    put("filePath", s.filePath)
                    put("validator", s.validator)
                    put("type", s.type)
                    put("line", s.line)
                    put("masked", s.masked)
                    // Occurrence index within the same-shape group. Absent in records
                    // written before this field; decode() defaults it to 0, which is
                    // precisely their old identity, so history survives unchanged.
                    put("occurrence", s.occurrence)
                    put("confidence", sf.confidence.raw)
                })
            }
            arr.put(JSONObject().apply {
                put("id", r.id)
                put("dateMillis", r.dateMillis)
                put("folderPath", r.folderPath)
                put("folderName", r.folderName)
                put("totalFiles", r.totalFiles)
                put("totalFindings", r.totalFindings)
                put("highCount", r.highCount)
                put("mediumCount", r.mediumCount)
                put("lowCount", r.lowCount)
                put("newFindingsCount", r.newFindingsCount)
                // Both absent in records written before remediation tracking. decode()
                // defaults remediatedCount to 0 and coverageKey to "" — and "" means
                // "coverage unknown", which makes those records refuse to take part in a
                // remediation comparison rather than contribute a guessed number.
                put("remediatedCount", r.remediatedCount)
                put("coverageKey", r.coverageKey)
                put("sessionId", r.sessionId)
                if (r.photoRefs.isNotEmpty()) {
                    put("photoRefs", JSONObject().apply {
                        r.photoRefs.forEach { (id, ref) ->
                            put(id, JSONObject().apply {
                                put("uri", ref.uri)
                                ref.name?.let { put("name", it) }
                            })
                        }
                    })
                }
                put("findings", sigs)
            })
        }
        return arr.toString()
    }

    /**
     * Decode the history. **Non-destructive**: a record that fails to parse is
     * skipped rather than discarding the whole file, so a schema change never
     * silently wipes history (SPEC §2.12). Records written before `confidence` was
     * stored decode fine — the missing field defaults to LOW (safe) — and records
     * written before `occurrence` default to 0, which is exactly the identity they
     * were persisted with, so no old finding is re-counted as new.
     */
    /**
     * [decode], but null when [json] is not a JSON array at all.
     *
     * The distinction is load-bearing for [InsightsStore.load]. `decode` folds a
     * truncated or garbage file to an empty list, which is indistinguishable from a
     * legitimately empty history (`[]`) — so a half-written file read as "no history"
     * and the next write made that permanent. Per-record salvage is unchanged: a single
     * bad record is still skipped rather than failing the whole file.
     */
    fun decodeOrNull(json: String): List<ScanRecord>? {
        val arr = runCatching { JSONArray(json) }.getOrNull() ?: return null
        val out = ArrayList<ScanRecord>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            runCatching {
                val sigsArr = o.optJSONArray("findings")
                val sigs = ArrayList<SignedFinding>(sigsArr?.length() ?: 0)
                if (sigsArr != null) {
                    for (j in 0 until sigsArr.length()) {
                        val s = sigsArr.optJSONObject(j) ?: continue
                        sigs.add(SignedFinding(
                            signature = FindingSignature(
                                filePath = s.optString("filePath"),
                                validator = s.optString("validator"),
                                type = s.optString("type"),
                                line = s.optInt("line"),
                                masked = s.optString("masked"),
                                // Absent in pre-occurrence records → 0, which is
                                // exactly the identity they were written with, so old
                                // history is preserved and nothing double-counts.
                                occurrence = s.optInt("occurrence"),
                            ),
                            // Absent in pre-confidence records → LOW (from() default).
                            confidence = Confidence.from(s.optString("confidence").ifEmpty { null }),
                        ))
                    }
                }
                out.add(ScanRecord(
                    id = o.optString("id"),
                    dateMillis = o.optLong("dateMillis"),
                    folderPath = o.optString("folderPath"),
                    folderName = o.optString("folderName"),
                    totalFiles = o.optInt("totalFiles"),
                    totalFindings = o.optInt("totalFindings"),
                    highCount = o.optInt("highCount"),
                    mediumCount = o.optInt("mediumCount"),
                    lowCount = o.optInt("lowCount"),
                    findings = sigs,
                    newFindingsCount = o.optInt("newFindingsCount"),
                    // Pre-remediation records: 0 events and an EMPTY coverage key, so they
                    // decline to be a remediation baseline instead of inventing one.
                    remediatedCount = o.optInt("remediatedCount"),
                    coverageKey = o.optString("coverageKey"),
                    // Absent in pre-session records → empty, which latestSession reads as a
                    // session of one. That is precisely what those records were.
                    sessionId = o.optString("sessionId"),
                    // Absent before photo refs were kept → empty, which shows "Photo N".
                    photoRefs = decodePhotoRefs(o.optJSONObject("photoRefs")),
                ))
            }  // a malformed record is skipped, not fatal
        }
        return out
    }

    /**
     * [decodeOrNull] with an unusable file folded to an empty list.
     *
     * Kept for callers that genuinely cannot act on the difference. [InsightsStore.load]
     * is NOT one of them — see decodeOrNull.
     */
    fun decode(json: String): List<ScanRecord> = decodeOrNull(json) ?: emptyList()

    /** A ref without a usable uri is dropped, never guessed. */
    private fun decodePhotoRefs(o: JSONObject?): Map<String, PhotoRef> {
        if (o == null) return emptyMap()
        val out = LinkedHashMap<String, PhotoRef>()
        for (key in o.keys()) {
            val ref = o.optJSONObject(key) ?: continue
            val uri = ref.optString("uri").takeIf { it.startsWith("content://") } ?: continue
            out[key] = PhotoRef(uri, ref.optString("name").ifEmpty { null })
        }
        return out
    }
}

/**
 * Persists scan history across launches, deduplicating findings per folder so
 * rescans only surface genuinely new findings. The Android counterpart to iOS
 * `InsightsStore`; the stat math lives in the pure [InsightsMath] and this class
 * adds file-backed persistence.
 *
 * History is stored as JSON under [Context.noBackupFilesDir] — app-private and
 * excluded from Android backup/restore (and, with `data_extraction_rules.xml`,
 * from device-to-device transfer), matching where the scratch scan mirror lives
 * (SafImporter).
 *
 * What is persisted: masked shapes and counts only — never a raw matched value.
 * The one nuance (A-6): the stored `filePath`/`folderPath`/`folderName` retain the
 * user's original file and folder *names* (e.g. "invoices/john-doe-ssn.pdf"), which
 * a filename alone could reveal something about. This is deliberate — the folder
 * name is shown in Insights and on the Home landing, and folderPath is the dedup
 * identity across rescans — and the exposure is bounded: the data is app-private,
 * in noBackupFilesDir, and excluded from every backup/transfer channel. File and
 * folder CONTENTS (the sensitive values) are never stored, only their shapes.
 */
class InsightsStore(context: Context) {

    private val file = File(context.noBackupFilesDir, "scan_history.json")

    /** The previous good snapshot, kept so [load] can fall back. Same directory, so the
     *  rename in [writeSnapshot] stays on one filesystem and therefore atomic. */
    private val backup = File(context.noBackupFilesDir, "scan_history.json.bak")

    /**
     * The Report level the app is currently DISPLAYING at, as one line beside the history.
     *
     * Exists for the home-screen widget, which renders in a SEPARATE PROCESS and so cannot
     * read the app's DataStore (Preferences DataStore is explicitly not multi-process safe).
     * Without it the widget summed every recorded band while the app showed the level's
     * subset, so a home screen could read "128 findings" next to an app saying 74.
     *
     * A plain file rather than a field inside scan_history.json: that file's shape is load
     * bearing for the atomic-write and corruption-quarantine path, and a display preference
     * has no business being able to invalidate scan history.
     */
    private val levelFile = File(context.noBackupFilesDir, "display_level")

    /**
     * The persisted display level, or [FindingSensitivity.EVERYTHING] when absent or
     * unreadable — permissive on purpose, the same reasoning as `ScanUiState.sensitivity`'s
     * seed: an unknown level must never cause a surface to show FEWER findings than the user
     * asked for.
     */
    fun readDisplayLevel(): FindingSensitivity = runCatching {
        FindingSensitivity.valueOf(levelFile.readText().trim())
    }.getOrDefault(FindingSensitivity.EVERYTHING)

    /** Record the level the app is displaying at, for the widget process. Best-effort. */
    fun writeDisplayLevel(level: FindingSensitivity) {
        runCatching { levelFile.writeText(level.name) }
    }

    /**
     * Bumped every time history is [reset]. A scan captures this when it STARTS and
     * refuses to persist if it has moved by the time it finishes, so "Clear History"
     * cannot be silently undone by a scan that was already running — which used to
     * re-persist the folder path, file paths and masked shapes the user asked to
     * delete. Mirrors iOS `InsightsStore.resetGeneration`.
     *
     * In-memory is sufficient: the store is a single instance held by the ViewModel, and
     * the race it guards is entirely within one process lifetime.
     */
    var resetGeneration: Int = 0
        private set

    /** Loaded once; callers mutate through [recordScan]/[reset], which persist. */
    var records: List<ScanRecord> = load()
        private set

    /**
     * Append a completed scan. [id] and [dateMillis] are supplied by the caller so
     * the underlying math stays pure and testable; the ViewModel stamps them.
     *
     * Updates the in-memory list synchronously (instant) and returns the JSON to
     * persist; the caller writes it off the main thread via [writeSnapshot]. Split
     * this way so scan completion never blocks the UI on disk I/O.
     */
    fun recordScan(
        id: String,
        dateMillis: Long,
        folderPath: String,
        folderName: String,
        totalFiles: Int,
        findingsByPath: Map<String, FileFindings>,
        coverageKey: String = "",
        sessionId: String = "",
        photoRefs: Map<String, PhotoRef> = emptyMap(),
    ): String {
        records = InsightsMath.appended(
            records, id, dateMillis, folderPath, folderName, totalFiles, findingsByPath,
            coverageKey, sessionId,
        ).let { all ->
            if (photoRefs.isEmpty()) all
            // Only refs for rows this record holds, so a ref cannot outlive its finding.
            else all.map { r ->
                if (r.id != id) r
                else r.copy(photoRefs = photoRefs.filterKeys { k -> r.findings.any { it.signature.filePath == k } })
            }
        }
        return InsightsJson.encode(records)
    }

    /** Clear the in-memory history; returns the (empty) JSON snapshot to persist. */
    fun reset(): String {
        records = emptyList()
        resetGeneration++
        return InsightsJson.encode(records)
    }

    /**
     * Rewrite the LATEST record for [folderPath] with AI-adjusted (effective) H/M/L
     * counts, so Insights history matches the dashboard after an on-device AI
     * up-rank/undo (SPEC §2.13). Only the confidence SPLIT changes — the total count,
     * the finding signatures, and the dedup identity are untouched (confidence is
     * excluded from the signature; AI adjusts severity, not existence). Returns the
     * JSON to persist, or null if there's no record for that folder (nothing to sync).
     */
    fun applyEffectiveConfidence(folderPath: String, high: Int, medium: Int, low: Int): String? {
        // The latest record for this folder is the one the dashboard reflects.
        val idx = records.indexOfLast { it.folderPath == folderPath }
        if (idx < 0) return null
        val r = records[idx]
        if (r.highCount == high && r.mediumCount == medium && r.lowCount == low) return null // no change
        val updated = r.copy(highCount = high, mediumCount = medium, lowCount = low)
        records = records.toMutableList().also { it[idx] = updated }
        return InsightsJson.encode(records)
    }

    /**
     * Write a pre-encoded snapshot to disk. Call off the main thread (does I/O).
     * Returns false if the history could not be persisted.
     *
     * Temp file, then rename, rather than `file.writeText(json)`:
     *
     *  - `writeText` TRUNCATES IN PLACE, so a process death mid-write leaves a partial
     *    file. Combined with a load path that read any failure as "no history", the
     *    next successful write then made that loss permanent.
     *  - the home-screen widget reads this same path from ANOTHER PROCESS
     *    ([ScanWidget]), so a truncated file is not only a durability problem — it is a
     *    concurrent reader seeing a torn write. A rename over the target is atomic on
     *    the same filesystem, so that reader always sees a whole file: old or new,
     *    never half.
     *
     * `fd.sync()` before the rename because the rename ordering only guarantees which
     * NAME points where, not that the bytes behind it reached the device.
     *
     * The previous contents are copied to [backup] first, so [load] has something to
     * fall back on if the live file is ever unreadable.
     */
    fun writeSnapshot(json: String): Boolean = runCatching {
        val tmp = File(file.parentFile, file.name + ".tmp")
        FileOutputStream(tmp).use { out ->
            out.write(json.toByteArray(Charsets.UTF_8))
            out.flush()
            out.fd.sync()
        }
        if (file.exists()) runCatching { file.copyTo(backup, overwrite = true) }
        if (!tmp.renameTo(file)) {
            tmp.delete()
            throw java.io.IOException("could not replace ${file.name}")
        }
        true
    }.getOrDefault(false)

    /**
     * Read the history, preferring the live file and falling back to the backup written
     * by the previous successful [writeSnapshot].
     *
     * The old version was `decode(file.readText())` with `.getOrDefault(emptyList())`
     * around it, which swallowed every failure into "no history" — and because the next
     * write persists whatever is in memory, an unreadable file became a deleted one.
     */
    private fun load(): List<ScanRecord> {
        readRecords(file)?.let { return it }

        // The live file is missing or unreadable. Try the previous good snapshot before
        // concluding the history is gone.
        readRecords(backup)?.let { restored ->
            // Put it back as the live file, so the next write is not built on a state
            // the widget (a separate process reading the same path) cannot see.
            runCatching { backup.copyTo(file, overwrite = true) }
            return restored
        }

        // Nothing readable. If a file is present but undecodable, move it aside rather
        // than leaving it to be truncated by the next write — it is the user's history,
        // and a file that can be inspected later is worth more than a clean slate.
        if (file.exists() && file.length() > 0L) {
            runCatching { file.renameTo(File(file.parentFile, file.name + ".corrupt")) }
        }
        return emptyList()
    }

    /** Records from [f], or null when it is absent, unreadable, or not a JSON array. */
    private fun readRecords(f: File): List<ScanRecord>? {
        if (!f.exists()) return null
        val text = runCatching { f.readText() }.getOrNull() ?: return null
        return InsightsJson.decodeOrNull(text)
    }
}
