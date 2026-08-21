// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The two ways the "All Findings" page lists results: individual findings, or
/// the files they came from. Mirrors Android's ResultsMode.
enum ResultsMode: String, CaseIterable, Identifiable {
    case findings = "Findings"
    case files = "Files"
    var id: String { rawValue }
}

/// File-health filter for the Files view. Mirrors Android's FileHealthFilter.
enum FileHealthFilter: String, CaseIterable, Identifiable {
    case all = "All files"
    case withFindings = "With findings"
    case cleanOnly = "Clean only"
    case highRisk = "High-risk"
    var id: String { rawValue }
}

/// Pure filtering helpers for the All Findings page.
/// Mirrors Android's ResultsFilterer.
enum ResultsFilterer {

    /// Apply finding-level narrowing (confidence / type / verdict) to a flat list.
    static func filterFindings(
        _ flat: [FlatFinding],
        confidence: Confidence?,
        type: String?,
        verdict: String?
    ) -> [FlatFinding] {
        flat.filter { ff in
            (confidence == nil || ff.finding.confidence == confidence) &&
            (type == nil || ff.finding.type == type) &&
            (verdict == nil || ff.finding.verdict == verdict)
        }
    }

    /// Build file rows for the Files view, applying health filtering.
    static func fileRows(
        documents: [FoundDocument],
        findingsByPath: [String: FileFindings],
        health: FileHealthFilter,
        search: String
    ) -> [(doc: FoundDocument, findings: FileFindings?)] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let rows: [(doc: FoundDocument, findings: FileFindings?)] = documents.map { doc in
            (doc: doc, findings: findingsByPath[doc.path])
        }
        let healthFiltered = rows.filter { row in
            switch health {
            case .all: return true
            case .withFindings: return (row.findings?.findingCount ?? 0) > 0
            // isVerifiedClean, not findingCount == 0: filtering to "Clean only"
            // must not quietly include files the engine could not read.
            case .cleanOnly: return row.findings?.isVerifiedClean == true
            case .highRisk: return (row.findings?.high ?? 0) > 0
            }
        }
        let searched = query.isEmpty ? healthFiltered : healthFiltered.filter {
            $0.doc.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return searched.sorted {
            let lh = $0.findings?.high ?? 0, rh = $1.findings?.high ?? 0
            if lh != rh { return lh > rh }
            let lf = $0.findings?.findingCount ?? 0, rf = $1.findings?.findingCount ?? 0
            if lf != rf { return lf > rf }
            return $0.doc.name.localizedStandardCompare($1.doc.name) == .orderedAscending
        }
    }
}
