// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A finding paired with the file it came from, so findings from every scanned
/// file can be browsed together in one aggregated list.
struct FlatFinding: Identifiable, Hashable {
    let finding: Finding
    let filePath: String
    let fileName: String
    let fileExt: String

    var id: String { finding.qualifiedID(inFileAt: filePath) }
    var category: FileCategory { FileCategory.from(path: filePath, ext: fileExt) }
}

/// How the aggregated findings list is grouped.
enum FindingGroup: String, CaseIterable, Identifiable {
    case confidence = "How sure we are"
    case type = "Data type"
    case fileType = "File type"
    case file = "File"
    case verdict = "Assessment"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .confidence: return "gauge.with.dots.needle.67percent"
        case .type: return "tag"
        case .fileType: return "folder"
        case .file: return "doc"
        case .verdict: return "checkmark.shield"
        }
    }
}

/// How findings are ordered within each group.
enum FindingSort: String, CaseIterable, Identifiable {
    case confidenceDesc = "Most sure first"
    case type = "Data type"
    case fileName = "File name"
    case line = "Line number"
    var id: String { rawValue }
}

/// A rendered section of the aggregated findings list.
struct FindingSection: Identifiable {
    let title: String
    let icon: String?
    let colorKey: Confidence?   // drives a colored dot when grouping by confidence
    let findings: [FlatFinding]
    /// Unique per section. Deriving from the title alone collided when two
    /// same-named files in different folders had the same finding count (e.g.
    /// "notes.txt · 1"), causing SwiftUI's ForEach to drop one section. Qualify
    /// with the first finding's file-scoped id (FlatFinding.id includes the path).
    var id: String { "\(title)|\(findings.first?.id ?? "")" }
    var count: Int { findings.count }
}

/// Pure, testable flatten + group + sort + filter over all files' findings.
enum FindingsOrganizer {

    /// Flatten every file's findings into one list with file context attached.
    static func flatten(_ documents: [FoundDocument], findings: [String: FileFindings]) -> [FlatFinding] {
        documents.flatMap { doc -> [FlatFinding] in
            guard let f = findings[doc.path] else { return [] }
            return f.findings.map {
                FlatFinding(finding: $0, filePath: doc.path, fileName: doc.name, fileExt: doc.ext)
            }
        }
    }

    static func organize(
        _ flat: [FlatFinding],
        group: FindingGroup,
        sort: FindingSort,
        search: String
    ) -> [FindingSection] {
        // 1. Filter by search — matches data-type title OR file name.
        let query = search.trimmingCharacters(in: .whitespaces)
        let filtered = query.isEmpty ? flat : flat.filter {
            $0.finding.typeTitle.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || $0.fileName.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }

        // 2. Sort within the whole set; grouping preserves this order.
        let sorted = sortFindings(filtered, by: sort)

        // 3. Group.
        switch group {
        case .confidence:
            return orderedSections(sorted, keys: [Confidence.high, .medium, .low],
                                   key: { $0.finding.confidence },
                                   title: { $0.label },
                                   icon: { _ in nil },
                                   color: { $0 })

        case .type:
            let byType = Dictionary(grouping: sorted) { $0.finding.type }
            return byType
                .map { key, vals in
                    FindingSection(title: "\(vals.first!.finding.typeTitle) · \(vals.count)",
                                   icon: vals.first!.finding.icon, colorKey: nil, findings: vals)
                }
                .sorted { $0.findings.count > $1.findings.count }

        case .fileType:
            let byCat = Dictionary(grouping: sorted) { $0.category }
            return byCat
                .sorted { $0.key.order < $1.key.order }
                .map { FindingSection(title: "\($0.key.rawValue) · \($0.value.count)",
                                      icon: $0.key.icon, colorKey: nil, findings: $0.value) }

        case .file:
            let byFile = Dictionary(grouping: sorted) { $0.filePath }
            return byFile
                .map { _, vals in
                    FindingSection(title: "\(vals.first!.fileName) · \(vals.count)",
                                   icon: "doc", colorKey: nil, findings: vals)
                }
                .sorted { $0.findings.count > $1.findings.count }

        case .verdict:
            // Normalize the key so empty AND unknown verdict tokens all fall into
            // the single "uncertain" bucket — otherwise empty-verdict findings
            // would form a second "Uncertain" section and truly-unknown tokens
            // would be dropped from this grouping entirely.
            let order = ["likely_real", "uncertain", "likely_test"]
            return orderedSections(sorted, keys: order,
                                   key: { normalizedVerdict($0.finding.verdict) },
                                   title: { verdictTitle($0) },
                                   icon: { verdictIcon($0) },
                                   color: { _ in nil })
        }
    }

    // MARK: - Helpers

    private static func sortFindings(_ items: [FlatFinding], by sort: FindingSort) -> [FlatFinding] {
        switch sort {
        case .confidenceDesc:
            return items.sorted { $0.finding.confidenceScore > $1.finding.confidenceScore }
        case .type:
            return items.sorted {
                $0.finding.typeTitle.localizedStandardCompare($1.finding.typeTitle) == .orderedAscending
            }
        case .fileName:
            return items.sorted {
                $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
            }
        case .line:
            return items.sorted { ($0.fileName, $0.finding.line) < ($1.fileName, $1.finding.line) }
        }
    }

    /// Build sections in a fixed key order, dropping empties.
    private static func orderedSections<K: Hashable>(
        _ items: [FlatFinding],
        keys: [K],
        key: (FlatFinding) -> K,
        title: (K) -> String,
        icon: (K) -> String?,
        color: (K) -> Confidence?
    ) -> [FindingSection] {
        let grouped = Dictionary(grouping: items, by: key)
        return keys.compactMap { k in
            guard let vals = grouped[k], !vals.isEmpty else { return nil }
            return FindingSection(title: "\(title(k)) · \(vals.count)",
                                  icon: icon(k), colorKey: color(k), findings: vals)
        }
    }

    /// Collapse empty/unrecognized verdict tokens to the canonical "uncertain".
    private static func normalizedVerdict(_ v: String) -> String {
        (v == "likely_real" || v == "likely_test") ? v : "uncertain"
    }

    private static func verdictTitle(_ v: String) -> String {
        // `v` is already normalized (likely_real / likely_test / uncertain), so the
        // shared mapping's empty-token case never applies here.
        Finding.verdictLabel(forToken: v)
    }

    private static func verdictIcon(_ v: String) -> String {
        switch v {
        case "likely_real": return "exclamationmark.triangle.fill"
        case "likely_test": return "testtube.2"
        case "uncertain": return "questionmark.circle"
        default: return "minus.circle"
        }
    }
}
