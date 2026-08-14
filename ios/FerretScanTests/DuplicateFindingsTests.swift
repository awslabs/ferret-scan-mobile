// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Regression: multiple findings that share validator/type/line/masked (e.g.
/// several SSNs on the same line) must ALL survive — a stable-but-non-unique id
/// previously collapsed them into a single row.
final class DuplicateFindingsTests: XCTestCase {

    func testSameShapeFindingsGetUniqueIDs() {
        // Six SSNs on the same line all mask identically.
        let findings = (0..<6).map { i in
            Finding(type: "SSN", validator: "ssn", confidence: .high, confidenceScore: 100,
                    line: 5, masked: "•••-••-••••", matchText: "", rationale: "", verdict: "likely_real",
                    ordinal: i)
        }
        let ids = Set(findings.map(\.id))
        XCTAssertEqual(ids.count, 6, "each same-shape finding must have a unique id")
    }

    func testScannerKeepsAllRepeatedFindings() throws {
        // A file with the same SSN repeated on one line should yield multiple
        // findings, none dropped by id collision.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("ssns.txt")
        // Reserved-style test SSNs, several on one line.
        // Distinct, plausible SSNs on one line (123-45-6789 is rejected as a test number).
        try "SSNs: 856-45-6789 274-98-1234 529-11-4477\n".data(using: .utf8)!.write(to: f)

        let results = Scanner.scan(paths: [f.path], checks: ["SSN"])
        let file = try XCTUnwrap(results.first)
        // Whatever the engine returns, the count of rows (unique ids) must equal
        // the finding count — no collapsing.
        let uniqueIDs = Set(file.findings.map(\.id))
        XCTAssertEqual(uniqueIDs.count, file.findings.count,
                       "findings collapsed by duplicate id: \(file.findings.count) findings but \(uniqueIDs.count) ids")
        XCTAssertGreaterThan(file.findings.count, 1, "expected multiple SSN findings on one line")
    }

    /// Regression for the "tap the eye twice" bug: a finding's id must be IDENTICAL
    /// between the masked scan (showMatch:false) and the reveal re-scan
    /// (showMatch:true). id embeds `ordinal`; if ordinal came from the engine's
    /// non-deterministic emission order, the id would change when a reveal landed,
    /// silently reverting the row to masked (and mis-keying AI verdicts). Scanner
    /// now assigns a deterministic content-key ordinal, so the id sets must match.
    func testFindingIDsStableAcrossRevealRescan() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("stable-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("mixed.txt")
        // A spread of types across lines, so multiple validators emit findings and
        // any goroutine-completion-order shuffle would perturb a raw-index ordinal.
        try ("email: jordan@example.com\n" +
             "ssn: 856-45-6789\n" +
             "card: 4111 1111 1111 1111\n" +
             "phone: 206-555-0123\n" +
             "ssn2: 274-98-1234\n").data(using: .utf8)!.write(to: f)
        let checks = ["EMAIL", "SSN", "CREDIT_CARD", "PHONE"]

        let masked = try XCTUnwrap(Scanner.scan(paths: [f.path], checks: checks).first)
        let revealed = try XCTUnwrap(Scanner.scan(paths: [f.path], checks: checks, showMatch: true).first)

        XCTAssertGreaterThan(masked.findings.count, 1)
        XCTAssertEqual(masked.findings.count, revealed.findings.count,
                       "same file must yield the same finding count masked vs revealed")
        XCTAssertEqual(Set(masked.findings.map(\.id)), Set(revealed.findings.map(\.id)),
                       "finding ids must be identical across a reveal re-scan (else the row reverts to masked → the double-tap bug)")
    }
}
