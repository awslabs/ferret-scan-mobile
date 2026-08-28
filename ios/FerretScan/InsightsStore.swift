// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Deduplication key for a finding across scans. Two findings are "the same" if
/// they match on these fields — even across different scans of the same folder.
struct FindingSignature: Codable, Hashable {
    let filePath: String
    let validator: String
    let type: String
    let line: Int
    let masked: String
    /// Which occurrence this is among findings sharing all the fields above, in the
    /// engine's deterministic order: 0 for the first, 1 for the second, and so on.
    ///
    /// Without it the identity is value-BLIND, because `masked` erases the value's
    /// characters: three DIFFERENT SSNs on one line all mask to `•••-••-••••` and
    /// collapsed into ONE signature, discarding the other two before anything was
    /// persisted. Two user-facing numbers broke as a result — `All-Time Total`
    /// (`totalUniqueFindings`, counts signatures) could display LOWER than
    /// `Active Findings` (`currentExposure.total`, sums raw counts), and
    /// `newFindingsCount` missed a genuinely new value landing on an already-flagged
    /// line. Measured on the reference 10 MB .docx: 75 raw findings, 35 signatures.
    ///
    /// Why an occurrence index and NOT `Finding.ordinal`, which solves the same
    /// collision for list row ids: `ordinal` is the finding's index across the whole
    /// FILE, so deleting one finding shifts every later ordinal and the delta — a
    /// plain set difference — would report untouched findings as new. This index is
    /// scoped to its own same-shape group, so it is stable under unrelated edits.
    /// `InsightsDeltaTests.testDeletingAnEarlierFindingDoesNotMakeSurvivorsLookNew`
    /// is what fails if you reach for `ordinal`.
    ///
    /// MIGRATION: records written before this field decode as 0 — precisely the
    /// identity they were persisted with — so history survives an upgrade and no
    /// existing finding is re-reported as new. Their duplicates were merged before
    /// persisting and cannot be recovered; counts become correct for scans recorded
    /// after this change.
    let occurrence: Int
    /// Confidence band ("HIGH"/"MEDIUM"/"LOW"). Persisted for cumulative H/M/L
    /// stats but DELIBERATELY excluded from identity (Hashable/Equatable) — a
    /// finding whose confidence wobbles between scans must not count as "new".
    var confidence: String = ""

    init(filePath: String, validator: String, type: String, line: Int,
         masked: String, occurrence: Int = 0, confidence: String = "") {
        self.filePath = filePath; self.validator = validator; self.type = type
        self.line = line; self.masked = masked
        self.occurrence = occurrence; self.confidence = confidence
    }

    // Decode tolerant of records written before `confidence` / `occurrence` existed,
    // so upgrading the app never silently drops scan history. A non-optional decode
    // of a missing key throws, and `load()`'s salvage path drops the offending record
    // — history would vanish one record at a time.
    enum CodingKeys: String, CodingKey {
        case filePath, validator, type, line, masked, occurrence, confidence
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filePath = try c.decode(String.self, forKey: .filePath)
        validator = try c.decode(String.self, forKey: .validator)
        type = try c.decode(String.self, forKey: .type)
        line = try c.decode(Int.self, forKey: .line)
        masked = try c.decode(String.self, forKey: .masked)
        occurrence = try c.decodeIfPresent(Int.self, forKey: .occurrence) ?? 0
        confidence = try c.decodeIfPresent(String.self, forKey: .confidence) ?? ""
    }

    static func == (a: FindingSignature, b: FindingSignature) -> Bool {
        a.filePath == b.filePath && a.validator == b.validator &&
        a.type == b.type && a.line == b.line && a.masked == b.masked &&
        a.occurrence == b.occurrence
    }
    func hash(into h: inout Hasher) {
        h.combine(filePath); h.combine(validator); h.combine(type)
        h.combine(line); h.combine(masked); h.combine(occurrence)
    }

    /// The canonical identity string used to key a finding's *effective confidence
    /// band* when the AI overlay pushes adjustments into an Insights record
    /// (`applyEffectiveConfidence`). The writers (ScanViewModel / PhotoOCRScanner,
    /// which hold a `Finding` + its file path) and the reader (InsightsStore, which
    /// holds a `FindingSignature`) must build it identically — a divergence here
    /// silently stops band rewrites. Do NOT confuse with `Finding.id` (which uses
    /// `ordinal` and omits filePath, on purpose) or the AI-verdict key `path#id`.
    ///
    /// DELIBERATELY value-blind: it omits both `confidence` and `occurrence`, so it
    /// addresses a same-shape GROUP rather than one member of it. That is intentional —
    /// the writers hold a `Finding`, which has no occurrence index, so requiring one
    /// here would make the key unbuildable on the writer side. The consequence is that
    /// an AI adjustment applies to every occurrence in its group; acceptable because
    /// the values share a line, a type and a mask, so a band judgement on one is a
    /// reasonable judgement on its siblings. Identity (`==`/`hash`) is the narrower
    /// notion and DOES include `occurrence`; these two keys are not interchangeable.
    static func bandKey(filePath: String, validator: String, type: String,
                        line: Int, masked: String) -> String {
        "\(filePath)|\(validator)|\(type)|\(line)|\(masked)"
    }

    /// This signature's band key (reader side).
    var bandKey: String {
        Self.bandKey(filePath: filePath, validator: validator, type: type,
                     line: line, masked: masked)
    }
}

/// One completed scan event, stored persistently.
struct ScanRecord: Codable, Identifiable {
    let id: UUID
    let date: Date
    let folderPath: String
    let folderName: String
    let totalFiles: Int
    let totalFindings: Int
    let highCount: Int
    let mediumCount: Int
    let lowCount: Int
    let findings: [FindingSignature]
    let newFindingsCount: Int
}

/// Aggregated data point for the trend chart.
struct TrendPoint: Identifiable {
    let id: UUID
    let date: Date
    /// New (not-seen-before) findings surfaced by this scan (the bars).
    let newCount: Int
    /// Total ACTIVE findings across all locations as of this scan — i.e. the
    /// running "Overall / active findings" number at this point in time. Rises
    /// when a new/worse location is scanned; falls when a location is re-scanned
    /// and comes back cleaner. This is the honest risk-over-time line.
    let activeExposure: Int
}

/// Persists scan history across launches; deduplicates findings per folder.
@MainActor
final class InsightsStore: ObservableObject {
    @Published private(set) var records: [ScanRecord] = []

    // A generous cap so "all-time" figures are effectively lifetime for any
    // realistic usage (a scan record is a few KB). Oldest records are dropped
    // past this; the cumulative/"all-time" surfaces are over retained records.
    private static let maxRecords = 1000
    private let fileURL: URL

    /// - Parameter directory: override the storage directory (used by tests).
    ///   Defaults to Application Support/FerretScan.
    init(directory: URL? = nil) {
        let dir: URL
        if let directory {
            dir = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            dir = appSupport.appendingPathComponent("FerretScan", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("scan_history.json")
        let loaded = Self.load(from: fileURL)
        self.records = loaded.records
        self.loadedSchemaVersion = loaded.version
    }

    // MARK: - Public API

    func recordScan(folderPath: String, folderName: String, totalFiles: Int,
                    findingsByPath: [String: FileFindings]) {
        let signatures = Self.extractSignatures(from: findingsByPath)
        let knownForFolder = knownSignatures(for: folderPath)
        let newSigs = signatures.subtracting(knownForFolder)

        let allFindings = findingsByPath.values.flatMap(\.findings)
        let record = ScanRecord(
            id: UUID(),
            date: Date(),
            folderPath: folderPath,
            folderName: folderName,
            totalFiles: totalFiles,
            totalFindings: allFindings.count,
            highCount: allFindings.filter { $0.confidence == .high }.count,
            mediumCount: allFindings.filter { $0.confidence == .medium }.count,
            lowCount: allFindings.filter { $0.confidence == .low }.count,
            findings: Array(signatures),
            newFindingsCount: newSigs.count
        )

        records.append(record)
        if records.count > Self.maxRecords { records.removeFirst(records.count - Self.maxRecords) }
        save()
    }

    /// Re-express the latest recorded scan for `folderPath` using AI-adjusted
    /// (effective) confidence so Insights stays consistent with the dashboard.
    /// The finding COUNT is unchanged (AI adjusts severity, not existence) — only
    /// the H/M/L split and per-signature bands move. Passing the engine's own
    /// numbers (on undo) reverts it. Persisted, so it survives relaunch.
    ///
    /// `bandBySignatureKey` maps `FindingSignature.bandKey` → "HIGH"/"MEDIUM"/"LOW".
    /// The key includes filePath (see `bandKey`) so two files that share a
    /// validator/type/line/masked tuple don't cross-tag each other. Confidence is
    /// excluded from signature identity, so rewriting it never disturbs the
    /// cross-scan "new findings" dedup.
    func applyEffectiveConfidence(folderPath: String, high: Int, medium: Int, low: Int,
                                  bandBySignatureKey: [String: String]) {
        // Latest record for this folder (max date), matching latestPerLocation.
        guard let idx = latestRecordIndex(for: folderPath) else { return }
        let old = records[idx]
        let newSigs = old.findings.map { sig -> FindingSignature in
            guard let band = bandBySignatureKey[sig.bandKey], band != sig.confidence else { return sig }
            // `occurrence` MUST be carried over: it is part of identity, so dropping it
            // here would rewrite every signature in a same-shape group to occurrence 0
            // and silently re-collapse the set that extractSignatures just separated —
            // undoing the fix on the first AI band adjustment.
            return FindingSignature(filePath: sig.filePath, validator: sig.validator,
                                    type: sig.type, line: sig.line, masked: sig.masked,
                                    occurrence: sig.occurrence, confidence: band)
        }
        records[idx] = ScanRecord(
            id: old.id, date: old.date, folderPath: old.folderPath, folderName: old.folderName,
            totalFiles: old.totalFiles, totalFindings: old.totalFindings,
            highCount: high, mediumCount: medium, lowCount: low,
            findings: newSigs, newFindingsCount: old.newFindingsCount)
        save()
    }

    private func latestRecordIndex(for folderPath: String) -> Int? {
        var best: (idx: Int, date: Date)?
        let wanted = Self.locationKey(forPath: folderPath)
        for (i, r) in records.enumerated() where Self.locationKey(forPath: r.folderPath) == wanted {
            if best == nil || r.date > best!.date { best = (i, r.date) }
        }
        return best?.idx
    }

    /// Bumped on every reset. A scan that began before a reset captures the old
    /// value; its completion handler compares and skips recording if they differ,
    /// so "Clear History" during an in-flight scan isn't silently undone.
    private(set) var resetGeneration = 0

    func reset() {
        records = []
        resetGeneration += 1
        save()
    }

    // MARK: - Computed stats

    var totalUniqueFindings: Int { allUniqueSignatures.count }

    var allUniqueSignatures: Set<FindingSignature> {
        var sigs = Set<FindingSignature>()
        for r in records { sigs.formUnion(r.findings) }
        return sigs
    }

    var totalScans: Int { records.count }

    /// Raw finding counts, summed across the LATEST scan of each distinct
    /// location — "current exposure across everything you've scanned." Uses the
    /// engine's actual finding counts (not the cross-scan dedup, which is only
    /// meaningful for the "new since last scan" trend), so it matches the scan
    /// screen and the per-scan rows.
    struct Breakdown { let total, high, medium, low: Int }

    private var latestPerLocation: [ScanRecord] {
        var latest: [String: ScanRecord] = [:]
        for r in records {
            let key = Self.locationKey(forPath: r.folderPath)
            if let cur = latest[key], cur.date >= r.date { continue }
            latest[key] = r
        }
        return Array(latest.values)
    }

    var currentExposure: Breakdown {
        let rs = latestPerLocation
        return Breakdown(
            total: rs.reduce(0) { $0 + $1.totalFindings },
            high: rs.reduce(0) { $0 + $1.highCount },
            medium: rs.reduce(0) { $0 + $1.mediumCount },
            low: rs.reduce(0) { $0 + $1.lowCount })
    }

    /// Distinct locations currently contributing to exposure (latest scan each).
    var currentLocationCount: Int { latestPerLocation.count }

    /// Top finding types across the latest scan of each location (for the widget).
    func currentTopTypes(limit: Int = 5) -> [(type: String, count: Int)] {
        var counts: [String: Int] = [:]
        for r in latestPerLocation {
            for s in r.findings { counts[s.type, default: 0] += 1 }
        }
        return counts.sorted { $0.value > $1.value }.prefix(limit).map { (type: $0.key, count: $0.value) }
    }

    /// Build the widget snapshot from current exposure — the single source of truth
    /// shared by the app-icon badge, Home's "Overall" card, and the widget,
    /// so all three always show the same numbers.
    func makeWidgetData() -> WidgetData {
        let ex = currentExposure
        let threat = ThreatLevel.from(hasScanned: !records.isEmpty,
                                      high: ex.high, medium: ex.medium, low: ex.low)
        let locations = currentLocationCount
        return WidgetData(
            totalFindings: ex.total, highCount: ex.high,
            mediumCount: ex.medium, lowCount: ex.low,
            filesScanned: locations,
            lastScanDate: records.last?.date,
            folderName: locations == 1 ? "1 location" : "\(locations) locations",
            threatLevel: threat.widgetKey,
            topTypes: currentTopTypes().map { .init(type: $0.type, count: $0.count) })
    }

    var lastScanNewFindings: Int { records.last?.newFindingsCount ?? 0 }

    func trendData() -> [TrendPoint] {
        // Walk in DATE order (not array order) so the running active total uses the
        // same "latest scan per location wins" rule as currentExposure — the final
        // point then always equals currentExposure.total, even if a record ever
        // landed out of order (e.g. a clock adjustment between scans).
        let ordered = records.sorted { $0.date < $1.date }
        var cumulative = Set<FindingSignature>()
        var latestByLocation: [String: Int] = [:]
        return ordered.map { record in
            let before = cumulative.count
            cumulative.formUnion(record.findings)
            let newCount = cumulative.count - before

            latestByLocation[Self.locationKey(forPath: record.folderPath)] = record.totalFindings
            let activeExposure = latestByLocation.values.reduce(0, +)

            return TrendPoint(
                id: record.id,
                date: record.date,
                newCount: newCount,
                activeExposure: activeExposure
            )
        }
    }

    /// How the "All-Time" breakdown groups the deduplicated finding set.
    enum BreakdownDimension: String, CaseIterable, Identifiable {
        case type = "Type"
        case risk = "Risk"
        case location = "Location"
        var id: String { rawValue }
    }

    /// One row of the all-time breakdown: a grouping key + its count. `key` is the
    /// stable value (e.g. a type id like "SSN" or a risk band "HIGH"); the caller
    /// formats it for display.
    struct BreakdownRow: Identifiable { let key: String; let count: Int; var id: String { key } }

    /// All-time deduplicated findings grouped by the chosen dimension, most-common
    /// first. Risk is ordered High→Medium→Low instead of by count.
    func uniqueFindings(by dimension: BreakdownDimension) -> [BreakdownRow] {
        // Location groups by each SCAN's stable folderName (not the finding's
        // absolute file path, which is unstable across launches on iOS and would
        // split one folder into many rows). Dedup stays per-location so counts
        // still reflect distinct findings. Type/Risk work off the flat unique set.
        if dimension == .location {
            var perLocation: [String: Set<FindingSignature>] = [:]
            for r in records {
                let key = r.folderPath.hasPrefix("photos://") ? "Photos" : r.folderName
                perLocation[key, default: []].formUnion(r.findings)
            }
            return perLocation
                .map { BreakdownRow(key: $0.key, count: $0.value.count) }
                .sorted { $0.count > $1.count }
        }

        var counts: [String: Int] = [:]
        for sig in allUniqueSignatures {
            let key = dimension == .type ? sig.type : (sig.confidence.isEmpty ? "LOW" : sig.confidence)
            counts[key, default: 0] += 1
        }
        let rows = counts.map { BreakdownRow(key: $0.key, count: $0.value) }
        if dimension == .risk {
            let order = ["HIGH": 0, "MEDIUM": 1, "LOW": 2]
            return rows.sorted { (order[$0.key] ?? 3, -$0.count) < (order[$1.key] ?? 3, -$1.count) }
        }
        return rows.sorted { $0.count > $1.count }
    }

    func uniqueFindingsByType() -> [(type: String, count: Int)] {
        uniqueFindings(by: .type).map { (type: $0.key, count: $0.count) }
    }

    func findingsForRecord(_ id: UUID) -> ScanRecord? { records.first { $0.id == id } }

    // MARK: - Private

    /// A stable identity for a scanned location.
    ///
    /// iOS app-container paths embed a UUID that CHANGES on every reinstall (and on some
    /// updates), so `/…/Application/<UUID>/Documents/Notes` named the same folder
    /// differently over time. Matching records on the raw path therefore made a reinstall
    /// look like a brand-new location: nothing was "known", so every pre-existing finding
    /// was reported as newly discovered, and the previous scan of that folder could no
    /// longer be found to adjust.
    ///
    /// Only the UUID segments are replaced — the rest of the path is kept, so two
    /// different folders never collapse into one key. Collapsing them would be worse than
    /// the original bug: one folder's findings would count as "already known" for another,
    /// silently SUPPRESSING a new-finding alert rather than over-reporting one.
    ///
    /// Computed from the stored path rather than persisted, so existing history benefits
    /// without a migration.
    /// `nonisolated` because it is pure — it derives a key from a string and touches no
    /// store state, so callers (and tests) need not hop to the main actor for it.
    nonisolated static func locationKey(forPath path: String) -> String {
        if path.hasPrefix("photos://") { return "Photos" }
        guard let re = containerRegex else { return path }
        return re.stringByReplacingMatches(
            in: path, range: NSRange(path.startIndex..., in: path),
            withTemplate: "$1<container>")
    }

    /// Matches a UUID ONLY where iOS puts an app-container identifier.
    ///
    /// Anchored to the container prefixes on purpose. Replacing every UUID-shaped segment
    /// anywhere in the path also collapsed two genuinely different folders that happened to
    /// differ only by a UUID segment (provider and iCloud paths contain them), and that
    /// direction of error is the dangerous one: two folders sharing a key means one folder's
    /// findings count as "already known" for the other, SUPPRESSING a new-finding alert.
    /// Over-reporting a reinstall is recoverable; a suppressed alert is not.
    nonisolated private static let containerRegex = try? NSRegularExpression(
        pattern: "(/Containers/(?:Data/Application|Shared/AppGroup)/)"
               + "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")

    private func knownSignatures(for folderPath: String) -> Set<FindingSignature> {
        let key = Self.locationKey(forPath: folderPath)
        var sigs = Set<FindingSignature>()
        for r in records where Self.locationKey(forPath: r.folderPath) == key {
            sigs.formUnion(r.findings)
        }
        return sigs
    }


    /// One signature per finding the engine reported, distinguished by a per-group
    /// `occurrence` index so that several DIFFERENT values sharing a masked shape on
    /// one line no longer collapse into a single entry.
    ///
    /// Files are visited in a STABLE order (sorted by path) and findings within a file
    /// in the engine's own deterministic order, so an unchanged scan always produces
    /// the same occurrence numbers. That reproducibility is what lets `newFindingsCount`
    /// be a plain set difference — with unordered dictionary iteration the numbers
    /// would shuffle between runs and every re-scan would report spurious new findings.
    private static func extractSignatures(from findingsByPath: [String: FileFindings]) -> Set<FindingSignature> {
        var sigs = Set<FindingSignature>()
        var nextInGroup: [FindingSignature: Int] = [:]
        for path in findingsByPath.keys.sorted() {
            guard let file = findingsByPath[path] else { continue }
            for f in file.findings {
                // The group key is the value-blind identity (occurrence 0); the counter
                // it maps to is the next free occurrence within that group.
                let group = FindingSignature(filePath: path, validator: f.validator,
                                             type: f.type, line: f.line, masked: f.masked)
                let n = nextInGroup[group] ?? 0
                nextInGroup[group] = n + 1
                sigs.insert(FindingSignature(
                    filePath: path, validator: f.validator,
                    type: f.type, line: f.line, masked: f.masked,
                    occurrence: n, confidence: f.confidence.rawValue))
            }
        }
        return sigs
    }

    /// On-disk format version for `scan_history.json`.
    ///
    /// The file was an unversioned bare `[ScanRecord]` array. That is fine until the shape
    /// has to change: without a version there is no way to tell a v1 file from a corrupt
    /// one, so a migration has to guess, and any exported history inherits the same
    /// ambiguity. Written from now on; absent means v1, which is the only thing an older
    /// file can be.
    ///
    /// Bump this ONLY for a change the decoder cannot absorb. Adding an optional field does
    /// not qualify — `FailableRecord` salvage already tolerates that.
    static let currentSchemaVersion = 2

    /// What `load` found on disk, so a caller can tell "this history predates versioning"
    /// from "this history is current". Read-only; nothing branches on it yet.
    private(set) var loadedSchemaVersion = currentSchemaVersion

    /// The versioned envelope. Encoding always writes this; decoding accepts either it or a
    /// bare array (v1).
    private struct HistoryFile: Codable {
        let schemaVersion: Int
        let records: [ScanRecord]
    }

    /// The envelope with per-record salvage, so ONE bad record inside a current-format file
    /// drops only itself.
    ///
    /// Needed because the salvage path decodes the whole file. When the format was a bare
    /// array, `[FailableRecord]` could be tried against the file directly; against an
    /// envelope that decode fails outright and the entire history is lost — which is what a
    /// test caught the moment versioning went in.
    private struct FailableHistoryFile: Decodable {
        let schemaVersion: Int
        let records: [FailableRecord]
    }

    private func save() {
        let data = try? JSONEncoder().encode(
            HistoryFile(schemaVersion: Self.currentSchemaVersion, records: records))
        try? data?.write(to: fileURL, options: .atomic)
        // The scan history is a persistent index of where sensitive data lives
        // (folder paths, per-finding file paths, types, lines, masked shapes).
        // Keep it out of device backups and encrypted at rest — an atomic write
        // replaces the file, so re-harden after every save.
        FileProtection.hardenPersistent(file: fileURL)
    }

    private static func load(from url: URL) -> (records: [ScanRecord], version: Int) {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return ([], currentSchemaVersion)
        }

        // Versioned envelope (v2+).
        if let file = try? JSONDecoder().decode(HistoryFile.self, from: data) {
            return (file.records, file.schemaVersion)
        }

        // v1: a bare array, written before the file carried a version. Not an error —
        // it is the only thing an unversioned file can be, and the next save() rewrites
        // it in the current format.
        if let records = try? JSONDecoder().decode([ScanRecord].self, from: data) {
            return (records, 1)
        }

        // Lenient path: decode record-by-record so one bad entry drops only itself
        // instead of wiping the whole history. If ANY record was dropped, back the
        // original up first — the next save() will rewrite the salvaged subset, so
        // the dropped records would otherwise be unrecoverable.
        //
        // Envelope form first, then the bare-array form, mirroring the strict attempts
        // above. Both are needed: a current-format file with one bad record, and a v1 file
        // with one bad record, are different shapes and each must salvage.
        if let file = try? JSONDecoder().decode(FailableHistoryFile.self, from: data) {
            let records = file.records.compactMap(\.value)
            if !records.isEmpty {
                if records.count < file.records.count { backup(url) }
                return (records, file.schemaVersion)
            }
        }
        if let salvaged = try? JSONDecoder().decode([FailableRecord].self, from: data) {
            let records = salvaged.compactMap(\.value)
            if !records.isEmpty {
                if records.count < salvaged.count { backup(url) }
                // Salvage runs on a bare array, so this is a v1 file by definition.
                return (records, 1)
            }
        }

        // Hard failure (corrupt / unreadable): DO NOT return [] silently — that
        // would let the next save() overwrite recoverable data. Back the file up
        // first so it's diagnosable and recoverable, then start fresh.
        backup(url)
        return ([], currentSchemaVersion)
    }

    /// Preserve the on-disk history at `scan_history.corrupt.json` before we
    /// return a reduced/empty set, so nothing that was on disk is lost to the
    /// next save().
    private static func backup(_ url: URL) {
        let backup = url.deletingPathExtension().appendingPathExtension("corrupt.json")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: url, to: backup)
        // The salvage copy holds the same sensitive metadata as the history
        // file, so it gets the same at-rest protection and backup exclusion.
        FileProtection.hardenPersistent(file: backup)
    }

    /// Wrapper that decodes a ScanRecord or yields nil instead of throwing, so a
    /// single malformed record can't take the whole array down with it.
    private struct FailableRecord: Decodable {
        let value: ScanRecord?
        init(from decoder: Decoder) throws {
            value = try? ScanRecord(from: decoder)
        }
    }
}
