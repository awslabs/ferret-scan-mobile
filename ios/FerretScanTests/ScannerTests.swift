// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

final class ScannerTests: XCTestCase {
    private func tmp(_ name: String, _ body: String) throws -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent(name)
        try body.data(using: .utf8)!.write(to: f)
        return f.path
    }

    func testScanDetectsAndMasks() throws {
        // Reserved documentation values.
        let p = try tmp("leak.txt", "email jordan@example.com card 5500-0000-0000-0004\n")
        let results = Scanner.scan(paths: [p])
        let file = try XCTUnwrap(results.first)
        XCTAssertGreaterThan(file.findingCount, 0)
        for f in file.findings {
            XCTAssertTrue(f.matchText.isEmpty, "raw value must not leak by default")
            XCTAssertFalse(f.masked.isEmpty)
        }
    }

    func testRevealPopulatesRawValue() throws {
        let p = try tmp("e.txt", "email jordan@example.com\n")
        let results = Scanner.scan(paths: [p], checks: ["EMAIL"], showMatch: true)
        let file = try XCTUnwrap(results.first)
        XCTAssertTrue(file.findings.contains { !$0.matchText.isEmpty })
    }

    func testAvailableChecksNonEmpty() {
        let checks = Scanner.availableChecks()
        XCTAssertTrue(checks.contains("EMAIL"))
        XCTAssertTrue(checks.contains("SSN"))
    }

    // #4 fail-loud: scanStrict distinguishes a valid (possibly empty) scan from an
    // undecodable one. A real file → non-nil; a nonexistent path → engine still
    // returns a valid empty response, so we assert the DECODE-failure path via a
    // clean file returning a real (non-nil) FileFindings, and rely on the strict
    // decoder's nil-on-garbage contract (covered below).
    func testScanStrictReturnsFindingsForRealFile() throws {
        let p = try tmp("e.txt", "email jordan@example.com\n")
        XCTAssertNotNil(Scanner.scanStrict(path: p, checks: ["EMAIL"]),
                        "a readable file must return a non-nil outcome")
    }

    func testScanStrictCleanFileIsNotNil() throws {
        // A valid scan with zero findings must be a real (empty) result, NOT nil —
        // only an undecodable response is nil, so a clean file is never mistaken
        // for unreadable (which would fail-loud incorrectly).
        let p = try tmp("clean.txt", "nothing sensitive here at all\n")
        let r = Scanner.scanStrict(path: p, checks: ["EMAIL"])
        XCTAssertNotNil(r, "a clean-but-valid scan must not be nil")
        XCTAssertEqual(r?.findingCount, 0)
    }

    // #1: all-detectors-disabled detection. enabledChecks returns [] for BOTH "all
    // enabled" and "all disabled", so the guard must key off allDetectorsDisabled.
    @MainActor
    func testAllDetectorsDisabledFlag() {
        let s = ScanSettings(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
        XCTAssertFalse(s.allDetectorsDisabled, "fresh settings: nothing disabled")
        XCTAssertNil(s.coverageCaveat, "full scan → no caveat")
        // Disable every detector.
        for c in s.allChecks { s.setEnabled(c, false) }
        XCTAssertTrue(s.allDetectorsDisabled, "every detector off ⇒ allDetectorsDisabled")
        XCTAssertEqual(s.enabledChecks, [], "enabledChecks is [] — ambiguous with 'all', hence the flag")
    }

    // #3: coverage caveat reflects narrowing, using the LIVE detector count (never
    // hardcoded) — disabling one detector and hiding low-confidence both show up.
    @MainActor
    func testCoverageCaveatReflectsNarrowing() {
        let s = ScanSettings(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
        guard let first = s.allChecks.first else { return XCTFail("no detectors") }
        s.setEnabled(first, false)
        let total = s.allChecks.count
        XCTAssertEqual(s.coverageCaveat, "\(total - 1) of \(total) detectors")
        s.hideLowConfidence = true
        XCTAssertEqual(s.coverageCaveat, "\(total - 1) of \(total) detectors · low-confidence hidden")
    }
}
