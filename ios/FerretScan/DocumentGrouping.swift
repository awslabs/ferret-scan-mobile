// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Friendly file categories used to group a large folder into digestible
/// sections. Derived from the file extension.
enum FileCategory: String, CaseIterable {
    case documents = "Documents"
    case spreadsheets = "Spreadsheets"
    case presentations = "Presentations"
    case images = "Images"
    case audio = "Audio"
    case code = "Code"
    case data = "Data & Config"
    case other = "Other"

    var icon: String {
        switch self {
        case .documents: return "doc.text"
        case .spreadsheets: return "tablecells"
        case .presentations: return "rectangle.on.rectangle"
        case .images: return "photo"
        case .audio: return "waveform"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .data: return "curlybraces"
        case .other: return "doc"
        }
    }

    /// Stable display order for sections.
    var order: Int { FileCategory.allCases.firstIndex(of: self) ?? 99 }

    /// Category for a scanned item, given both its path and extension.
    ///
    /// Photo-library rows carry a synthetic `photo:<hash>` path and NO extension, so
    /// `from(ext:)` alone put them in `.other` — a document icon on a screenshot, which is
    /// how a merged device scan ended up looking like a list of unnamed files.
    static func from(path: String, ext: String) -> FileCategory {
        if path.hasPrefix("photo:") { return .images }
        return from(ext: ext)
    }

    static func from(ext: String) -> FileCategory {
        let e = ext.lowercased().hasPrefix(".") ? String(ext.lowercased().dropFirst()) : ext.lowercased()
        if docExts.contains(e) { return .documents }
        if sheetExts.contains(e) { return .spreadsheets }
        if slideExts.contains(e) { return .presentations }
        if imageExts.contains(e) { return .images }
        if audioExts.contains(e) { return .audio }
        if codeExts.contains(e) { return .code }
        if dataExts.contains(e) { return .data }
        return .other
    }

    private static let docExts: Set<String> = ["pdf", "doc", "docx", "odt", "rtf", "txt", "text", "md", "markdown", "rst"]
    private static let sheetExts: Set<String> = ["xls", "xlsx", "ods", "csv", "tsv"]
    private static let slideExts: Set<String> = ["ppt", "pptx", "odp"]
    private static let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "heic", "heif", "webp", "raw", "cr2", "nef", "arw"]
    private static let audioExts: Set<String> = ["mp3", "wav", "flac", "aac", "m4a", "ogg", "opus", "wma"]
    private static let codeExts: Set<String> = ["go", "py", "js", "ts", "java", "c", "cpp", "h", "hpp", "rb", "rs", "cs", "php", "sh", "bash", "zsh", "sql", "html", "htm", "css", "scss", "sass", "less"]
    private static let dataExts: Set<String> = ["json", "jsonl", "ndjson", "yaml", "yml", "toml", "xml", "ini", "conf", "config", "env", "log"]
}

/// How the document list is grouped.
enum GroupMode: String, CaseIterable, Identifiable {
    case none = "None"
    case type = "File type"
    case findings = "Findings"   // only meaningful after a content scan
    var id: String { rawValue }
}

/// How documents are ordered within each group (and overall when ungrouped).
enum SortMode: String, CaseIterable, Identifiable {
    case name = "Name"
    case sizeDesc = "Largest first"
    case findingsDesc = "Most findings"
    var id: String { rawValue }
}

/// A rendered section of the document list.
struct DocumentSection: Identifiable {
    let title: String
    let icon: String?
    let documents: [FoundDocument]
    var id: String { title }
    var count: Int { documents.count }
}

/// Pure, testable grouping/sorting/filtering of the document list.
enum DocumentOrganizer {
    /// Findings-risk buckets, worst first.
    private static let findingsBuckets = ["Needs review", "Low confidence", "Not fully examined", "Clean", "Not scanned"]

    static func organize(
        _ documents: [FoundDocument],
        findings: [String: FileFindings],
        group: GroupMode,
        sort: SortMode,
        search: String
    ) -> [DocumentSection] {
        // 1. Filter by search (case/diacritic-insensitive substring on name).
        let query = search.trimmingCharacters(in: .whitespaces)
        let filtered = query.isEmpty
            ? documents
            : documents.filter { $0.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }

        // 2. Sort within the whole set first; grouping preserves this order.
        let sorted = sortDocuments(filtered, by: sort, findings: findings)

        // 3. Group.
        switch group {
        case .none:
            return sorted.isEmpty ? [] : [DocumentSection(title: sectionTitle(count: sorted.count), icon: nil, documents: sorted)]

        case .type:
            let byCat = Dictionary(grouping: sorted) { FileCategory.from(path: $0.path, ext: $0.ext) }
            return byCat
                .sorted { $0.key.order < $1.key.order }
                .map { DocumentSection(title: "\($0.key.rawValue) · \($0.value.count)", icon: $0.key.icon, documents: $0.value) }

        case .findings:
            let byBucket = Dictionary(grouping: sorted) { bucket(for: $0, findings: findings) }
            return findingsBuckets.compactMap { name in
                guard let docs = byBucket[name], !docs.isEmpty else { return nil }
                return DocumentSection(title: "\(name) · \(docs.count)", icon: bucketIcon(name), documents: docs)
            }
        }
    }

    private static func sectionTitle(count: Int) -> String {
        pluralized(count, "document")
    }

    private static func sortDocuments(_ docs: [FoundDocument], by sort: SortMode, findings: [String: FileFindings]) -> [FoundDocument] {
        switch sort {
        case .name:
            return docs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .sizeDesc:
            return docs.sorted { $0.size > $1.size }
        case .findingsDesc:
            // Rank by (high, medium, low, total); ties fall back to name.
            return docs.sorted { a, b in
                let fa = findings[a.path], fb = findings[b.path]
                let ka = (fa?.high ?? 0, fa?.medium ?? 0, fa?.findingCount ?? 0)
                let kb = (fb?.high ?? 0, fb?.medium ?? 0, fb?.findingCount ?? 0)
                if ka != kb { return ka > kb }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    /// Which findings bucket a document falls into.
    private static func bucket(for doc: FoundDocument, findings: [String: FileFindings]) -> String {
        guard let f = findings[doc.path] else { return "Not scanned" }
        if f.high > 0 || f.medium > 0 { return "Needs review" }
        if f.low > 0 { return "Low confidence" }
        // A file with no findings is NOT automatically clean: a failed extraction
        // also yields zero findings, with an EMPTY error, so nothing else in the
        // payload distinguishes it. Checked after the findings tiers on purpose — a
        // partial scan can still have surfaced real matches, and those matter more
        // to the user than the caveat. See FileFindings.isVerifiedClean.
        if f.notFullyExamined { return "Not fully examined" }
        return "Clean"
    }

    private static func bucketIcon(_ name: String) -> String {
        switch name {
        case "Needs review": return "exclamationmark.triangle.fill"
        case "Low confidence": return "questionmark.circle"
        case "Not fully examined": return "clock.badge.exclamationmark"
        case "Clean": return "checkmark.seal.fill"
        default: return "magnifyingglass"
        }
    }
}
