// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Guards the sensitive-data-lifecycle re-mask: once the user hides values or
/// leaves the detail screen, revealed raw `matchText` must be dropped from the
/// shared store so a secret is not retained in memory for the rest of the session.
/// (iOS parity with Android's `maskValues`; see
/// docs/ios-sensitive-data-lifecycle-parity.md recommendation #4.)
@MainActor
final class MaskValuesTests: XCTestCase {

    private func revealed(_ path: String) -> FileFindings {
        let f = Finding(type: "EMAIL", validator: "email", confidence: .medium,
                        confidenceScore: 75, line: 1, masked: "j••••@e••••.com",
                        matchText: "jordan@example.com", rationale: "looks like an email",
                        verdict: "likely_real", ordinal: 0)
        return FileFindings(path: path, name: (path as NSString).lastPathComponent,
                            findingCount: 1, high: 0, medium: 1, low: 0,
                            incomplete: false, error: "", findings: [f])
    }

    func testMaskValuesDropsRawMatchTextButKeepsShape() {
        let vm = ScanViewModel()
        let path = "/tmp/leak.txt"
        vm.findingsByPath[path] = revealed(path)

        vm.maskValues(for: path)

        let after = try? XCTUnwrap(vm.findingsByPath[path])
        let finding = after?.findings.first
        XCTAssertEqual(finding?.matchText, "", "revealed raw value must be dropped")
        XCTAssertEqual(finding?.masked, "j••••@e••••.com", "masked shape must be preserved")
        XCTAssertEqual(finding?.confidence, .medium, "other fields must be untouched")
        XCTAssertEqual(after?.findingCount, 1, "the finding must still render (count unchanged)")
    }

    func testMaskValuesIsNoOpWhenNothingRevealed() {
        let vm = ScanViewModel()
        let path = "/tmp/leak.txt"
        // Already masked (matchText empty) — maskValues must not disturb it.
        var alreadyMasked = revealed(path)
        alreadyMasked = FileFindings(
            path: path, name: alreadyMasked.name, findingCount: 1, high: 0, medium: 1, low: 0,
            incomplete: false, error: "",
            findings: alreadyMasked.findings.map {
                Finding(type: $0.type, validator: $0.validator, confidence: $0.confidence,
                        confidenceScore: $0.confidenceScore, line: $0.line, masked: $0.masked,
                        matchText: "", rationale: $0.rationale, verdict: $0.verdict, ordinal: $0.ordinal)
            })
        vm.findingsByPath[path] = alreadyMasked

        vm.maskValues(for: path)

        XCTAssertEqual(vm.findingsByPath[path]?.findings.first?.matchText, "")
    }

    func testMaskValuesUnknownPathDoesNotCrash() {
        let vm = ScanViewModel()
        vm.maskValues(for: "/tmp/never-scanned.txt")  // no entry — must be a safe no-op
        XCTAssertNil(vm.findingsByPath["/tmp/never-scanned.txt"])
    }

    /// The authoritative background re-mask. `maskAllRevealed()` is what the
    /// app-lifecycle observer (willResignActive) calls, so it must drop raw values
    /// across EVERY revealed file at once — the fix for revealed secrets surviving
    /// a background from a covering surface (e.g. the All Findings sheet) where a
    /// single view-level scenePhase observer didn't fire.
    func testMaskAllRevealedDropsEveryFilesRawValues() {
        let vm = ScanViewModel()
        let a = "/tmp/a.txt", b = "/tmp/b.txt"
        vm.findingsByPath[a] = revealed(a)
        vm.findingsByPath[b] = revealed(b)
        XCTAssertFalse(vm.findingsByPath[a]!.findings.first!.matchText.isEmpty)
        XCTAssertFalse(vm.findingsByPath[b]!.findings.first!.matchText.isEmpty)

        vm.maskAllRevealed()

        XCTAssertEqual(vm.findingsByPath[a]?.findings.first?.matchText, "",
                       "file A raw value must be dropped on background re-mask")
        XCTAssertEqual(vm.findingsByPath[b]?.findings.first?.matchText, "",
                       "file B raw value must be dropped on background re-mask")
        // Masked shape preserved so rows still render after re-mask.
        XCTAssertEqual(vm.findingsByPath[a]?.findings.first?.masked, "j••••@e••••.com")
    }
}
