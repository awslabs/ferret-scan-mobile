// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Cancellation for the photo scan. OCR over a large selection is minutes of
/// work, and until this existed the only way to stop it was quitting the app —
/// the folder scan has always been cancellable.
@MainActor
final class PhotoScanCancelTests: XCTestCase {

    private func findings(_ path: String) -> FileFindings {
        FileFindings(path: path, name: "p", findingCount: 1, high: 0, medium: 1, low: 0,
                     incomplete: false, error: "",
                     findings: [Finding(type: "EMAIL", validator: "email", confidence: .medium,
                                        confidenceScore: 90, line: 1, masked: "•••",
                                        matchText: "", rationale: "", verdict: "")])
    }

    private func photo(_ label: String, text: String) -> PhotoResult {
        PhotoResult(label: label, image: PlatformImage(),
                    findings: findings("photo:\(label)"), ocrText: text, assetIdentifier: nil)
    }

    /// Cancelling clears the in-flight flag and progress so the UI leaves the
    /// scanning state instead of showing a spinner forever.
    func testCancelStopsScanningState() {
        let scanner = PhotoOCRScanner()
        scanner.configure(checks: ["EMAIL"], sensitivity: .everything)
        scanner.results = [photo("P1", text: "a@example.com")]

        // Enter the scanning state the way a real rescan does.
        scanner.rescan()
        XCTAssertTrue(scanner.isScanning, "rescan should enter the scanning state")

        scanner.cancelScan()
        XCTAssertFalse(scanner.isScanning, "cancel must leave the scanning state")
        XCTAssertEqual(scanner.progress, 0, "cancel must reset progress")
    }

    /// Cancel is inert when nothing is running — a stray ⌘. must not clear
    /// progress or fire a cancellation event for a scan that never started.
    func testCancelIsInertWhenIdle() {
        let scanner = PhotoOCRScanner()
        XCTAssertFalse(scanner.isScanning)
        scanner.cancelScan()
        XCTAssertFalse(scanner.isScanning)
    }

    /// A cancelled RESCAN must not replace existing results with the partial
    /// pass. Cancelling mid-rescan would otherwise delete findings still on
    /// screen — the user asked to stop, not to discard.
    func testCancelledRescanKeepsExistingResults() async throws {
        let scanner = PhotoOCRScanner()
        scanner.configure(checks: ["EMAIL"], sensitivity: .everything)
        let originals = [photo("P1", text: "a@example.com"),
                         photo("P2", text: "b@example.com")]
        scanner.results = originals

        scanner.rescan()
        scanner.cancelScan()
        // Give the cancelled task a chance to run its (guarded) completion.
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(scanner.results.count, originals.count,
                       "a cancelled rescan must not drop already-scanned photos")
        XCTAssertEqual(Set(scanner.results.map(\.label)), Set(["P1", "P2"]))
    }
}
