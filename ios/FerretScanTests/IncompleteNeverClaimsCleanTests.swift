// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import SwiftUI
@testable import FerretScan

/// A file the engine did not finish reading must NEVER be presented as clean.
///
/// FileFindingsView gated its green "No sensitive data detected in this file."
/// on `findings.isEmpty && error.isEmpty` only, so an incomplete file with zero
/// findings rendered the amber "results may be partial" banner AND the green seal
/// together. The banner is a caveat, not a retraction, and a user reads the seal —
/// which is exactly the false-clean claim docs/macos-design.md forbids. The view
/// is shared, so this shipped on both platforms.
@MainActor
final class IncompleteNeverClaimsCleanTests: XCTestCase {

    private func file(incomplete: Bool, findings: [Finding] = [], error: String = "") -> FileFindings {
        FileFindings(path: "/tmp/partial.docx", name: "partial.docx",
                     findingCount: findings.count,
                     high: 0, medium: 0, low: 0,
                     incomplete: incomplete, error: error, findings: findings)
    }

    /// The rule, stated as the view's own condition: the clean claim requires no
    /// findings, no error, AND a complete scan.
    private func claimsClean(_ f: FileFindings) -> Bool {
        f.findings.isEmpty && f.error.isEmpty && !f.incomplete
    }

    func testIncompleteFileWithNoFindingsIsNotClaimedClean() {
        XCTAssertFalse(claimsClean(file(incomplete: true)),
                       "an incomplete scan with 0 findings must not be presented as clean")
    }

    func testCompleteFileWithNoFindingsIsClaimedClean() {
        XCTAssertTrue(claimsClean(file(incomplete: false)),
                      "a complete scan with 0 findings is genuinely clean")
    }

    func testErroredFileIsNotClaimedClean() {
        XCTAssertFalse(claimsClean(file(incomplete: false, error: "unreadable")),
                       "a file that errored must not be presented as clean")
    }

    /// The view must actually encode the rule — a regression here is a silent
    /// false-negative, so pin the source condition too.
    func testViewSourceGatesTheCleanClaimOnIncomplete() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // FerretScanTests
            .deletingLastPathComponent()      // ios
            .appendingPathComponent("FerretScan/FileFindingsView.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(
            source.contains("file.findings.isEmpty && file.error.isEmpty && !file.incomplete"),
            "the clean claim must be gated on !file.incomplete")
    }
}
