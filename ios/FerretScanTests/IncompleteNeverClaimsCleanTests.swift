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
///
/// That view was then found to be the ONLY one of nine surfaces checking all three
/// conditions; the rest keyed off `findingCount == 0` alone. The rule now lives in
/// `FileFindings.isVerifiedClean` and this suite guards the *plumbing* — that the
/// predicate still encodes all three conditions, and that the surfaces route through
/// it instead of re-deriving it. The behaviour of the predicate itself, and of the
/// list/filter/count surfaces, is covered by `CleanDefinitionTests`.
@MainActor
final class IncompleteNeverClaimsCleanTests: XCTestCase {

    private func file(incomplete: Bool, findings: [Finding] = [], error: String = "") -> FileFindings {
        FileFindings(path: "/tmp/partial.docx", name: "partial.docx",
                     findingCount: findings.count,
                     high: 0, medium: 0, low: 0,
                     incomplete: incomplete, error: error, findings: findings)
    }

    // MARK: - The rule

    // Asserted through the shipping predicate, NOT a copy of it. This suite used to
    // re-state the condition in a local `claimsClean` helper, which meant the test
    // could keep passing while the view drifted — the same duplication that let eight
    // other surfaces disagree in the first place.

    func testIncompleteFileWithNoFindingsIsNotClaimedClean() {
        XCTAssertFalse(file(incomplete: true).isVerifiedClean,
                       "an incomplete scan with 0 findings must not be presented as clean")
    }

    func testCompleteFileWithNoFindingsIsClaimedClean() {
        XCTAssertTrue(file(incomplete: false).isVerifiedClean,
                      "a complete scan with 0 findings is genuinely clean")
    }

    func testErroredFileIsNotClaimedClean() {
        XCTAssertFalse(file(incomplete: false, error: "unreadable").isVerifiedClean,
                       "a file that errored must not be presented as clean")
    }

    // MARK: - The plumbing

    private func source(_ relativePath: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // FerretScanTests
            .deletingLastPathComponent()      // ios
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// The predicate must still require all three conditions. Without this, pointing
    /// every surface at `isVerifiedClean` would be worthless the moment the predicate
    /// itself lost a term — one edit could then re-break all nine at once, which is
    /// the risk you take on by centralizing.
    func testThePredicateStillRequiresAllThreeConditions() throws {
        let s = try source("FerretScan/ScanModels.swift")
        XCTAssertTrue(s.contains("var isVerifiedClean: Bool { findingCount == 0 && error.isEmpty && !incomplete }"),
                      "isVerifiedClean must require no findings AND no error AND a complete scan")
    }

    /// Each surface that renders a clean claim must go through the predicate. These
    /// are source checks because the claims live inside SwiftUI view builders that a
    /// unit test cannot evaluate.
    func testTheCleanClaimSurfacesRouteThroughThePredicate() throws {
        for (path, what) in [
            ("FerretScan/FileFindingsView.swift", "the file-detail green seal"),
            ("FerretScan/ResultsFilter.swift", "the Clean-only filter"),
            ("FerretScan/DashboardView.swift", "the Clean Files drill-down"),
            ("FerretScan/ContentView.swift", "the per-row Clean label"),
            ("../macos/FerretScanMac/MacScanView.swift", "the macOS row labels"),
        ] {
            XCTAssertTrue(try source(path).contains("isVerifiedClean"),
                          "\(what) (\(path)) must use isVerifiedClean, not findingCount == 0")
        }
    }

    /// The dashboard must not go back to inferring clean by subtraction: that counted
    /// every unreadable and partially-read file as clean, because arithmetic cannot
    /// tell "nothing to find" from "could not look".
    func testTheDashboardDoesNotInferCleanBySubtraction() throws {
        let s = try source("FerretScan/DashboardView.swift")
        XCTAssertFalse(s.contains("vm.documents.count - vm.filesWithHits"),
                       "clean must be COUNTED (vm.filesVerifiedClean), never derived by subtraction")
    }
}
