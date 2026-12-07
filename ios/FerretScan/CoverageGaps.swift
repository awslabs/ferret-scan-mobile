// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

// Which files a scan could not check completely, and why.
//
// The app already knew, per file: the engine states a cause (FileFindings.notExamined),
// and the file's own screen shows it. What was missing was a way to get there. Home said
// "2 files not fully examined" as a phrase in a grey line, and the dashboard drew a
// yellow tier in File Health, and neither could be opened: the user was told there was a
// gap and had to hunt through the file list for the rows it meant.
//
// These are the rules the two entry points share (the row on the scan details screen
// that Home leads to, and the dashboard's tier), so they list the same files in the same
// order with the same words. Free of SwiftUI, so
// the unit suite pins them in the iOS bundle and in the Mac bundle alike.

extension FileFindings {
    /// Why this file was not fully examined, in one line for a list row; nil when it was.
    ///
    /// The same words the file's own screen shows, so a list of these files and the file
    /// they lead to cannot disagree: the engine's cause mapped to a sentence (or its
    /// prose line when it stated no cause) for a scan that stopped short, else the read
    /// error, else a plain statement. Never an empty string: a row that says a file was
    /// not fully examined and then says nothing is the dead end this replaces.
    var coverageGapReason: String? {
        guard notFullyExamined else { return nil }
        if incomplete, let explanation = coverageExplanation, !explanation.isEmpty {
            return explanation
        }
        if !error.isEmpty { return error }
        return CoverageGapText.unknownReason
    }
}

enum CoverageGapText {
    /// The engine's own fallback sentence for a cause it did not state.
    static let unknownReason = NotExaminedInfo(cause: "", detail: "").sentence

    /// The title of the list, on Home's sheet and on the dashboard's drill-down.
    static let title = "Not Fully Examined"

    /// The line that opens the list: a row under "Not checked" on the scan details
    /// screen, which Home's row leads to. It was a line under Review on Home itself,
    /// hence the name. It says what tapping it shows.
    static func homeLine(count: Int) -> String {
        "\(pluralized(count, "file")) not fully examined. Tap to see which, and why."
    }

    /// Under the list. A file here may still have findings: what it must not be taken
    /// for is clean.
    static let listFooter = "Ferret Scan could not check all of the contents of these files, "
        + "so none of them counts as clean. Anything it did find in them is in your results."

    /// The files a scan could not check completely, by name. `withoutFindingsOnly` is
    /// the dashboard's yellow tier, which counts only the files that would otherwise
    /// pass for clean (a file with findings is drawn in the red or orange tier).
    static func files(in findingsByPath: [String: FileFindings],
                      withoutFindingsOnly: Bool = false) -> [FileFindings] {
        findingsByPath.values
            .filter { $0.notFullyExamined && (!withoutFindingsOnly || $0.findingCount == 0) }
            .sorted { lhs, rhs in
                let order = lhs.name.localizedStandardCompare(rhs.name)
                // Two files can share a name in different folders; the path settles it,
                // so the list does not reorder between two looks at it.
                return order == .orderedSame ? lhs.path < rhs.path : order == .orderedAscending
            }
    }
}
