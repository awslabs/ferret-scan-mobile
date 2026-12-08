// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Three small things found after 0.5.0 was on a phone, pinned at the view model:
///
/// - the clean headline and a report's own line say the level the results were scanned
///   at (`resultsSensitivity`), not the level the next scan will run at;
/// - Home's finished-scan card is shown only while the results on screen are the device
///   scan's (`showsFinishedDeviceScan`);
/// - the view model counts its cancels (`cancelCount`), which is how a device scan tells
///   that the Scan tab's Cancel stopped the files it was waiting on.
@MainActor
final class ResultsPolishTests: XCTestCase {

    private func ran(_ sensitivity: FindingSensitivity) -> DetectionOptions {
        DetectionOptions(checks: [], allDetectorsDisabled: false, sensitivity: sensitivity)
    }

    private func deviceScan(_ sensitivity: FindingSensitivity) -> DeviceScanOptions {
        DeviceScanOptions(scan: ScanOptions(recursive: true, includeHidden: false, checks: [],
                                            allDetectorsDisabled: false, sensitivity: sensitivity),
                          photoScanLimit: 200)
    }

    private func photo(_ hash: String) -> FileFindings {
        let finding = Finding(type: "SSN", validator: "ssn", confidence: .high,
                              confidenceScore: 95, line: 1, masked: "•••-••-••••",
                              matchText: "", rationale: "", verdict: "match", ordinal: 0)
        return FileFindings(path: "photo:\(hash)", name: "Photo", incomplete: false,
                            error: "", findings: [finding])
    }

    private func apply(_ sensitivity: FindingSensitivity, to vm: ScanViewModel) {
        vm.applySettings(recursive: true, includeHidden: false, checks: [],
                         sensitivity: sensitivity, allDetectorsDisabled: false)
    }

    // MARK: - The level the results were scanned at

    func testBeforeAnyScanTheResultsLevelIsTheAppliedLevel() {
        let vm = ScanViewModel()
        apply(.balanced, to: vm)
        XCTAssertNil(vm.scannedWith)
        XCTAssertEqual(vm.resultsSensitivity, .balanced)
    }

    /// The reported case: results scanned at High risk only, then Report set to
    /// Everything. The headline and the report must go on saying High risk only until a
    /// scan runs at the new level.
    func testTheResultsLevelStaysWhereTheScanRanWhenTheSettingMovesOn() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos", results: [photo("aaa")],
                               scannedWith: ran(.highOnly))
        apply(.everything, to: vm)

        XCTAssertEqual(vm.sensitivity, .everything, "the next scan runs at the new level")
        XCTAssertEqual(vm.resultsSensitivity, .highOnly,
                       "the results were scanned at High risk only and said Everything")
    }

    func testTheResultsLevelFollowsANewScan() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos", results: [photo("aaa")],
                               scannedWith: ran(.highOnly))
        vm.loadExternalResults(sourceName: "Photos", results: [photo("bbb")],
                               scannedWith: ran(.everything))
        XCTAssertEqual(vm.resultsSensitivity, .everything)
    }

    // MARK: - Home's card

    func testNothingScannedShowsNoFinishedDeviceScan() {
        let vm = ScanViewModel()
        XCTAssertFalse(vm.showsFinishedDeviceScan)
        vm.noteDeviceScanFinished(with: deviceScan(.highOnly))
        XCTAssertFalse(vm.showsFinishedDeviceScan, "no results are on screen to be its results")
    }

    func testADeviceScansResultsShowTheFinishedCard() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos", results: [photo("aaa")],
                               scannedWith: ran(.highOnly))
        vm.noteDeviceScanFinished(with: deviceScan(.highOnly))
        XCTAssertTrue(vm.showsFinishedDeviceScan)
    }

    /// A scan of its own on the Scan tab replaces the results. Home then goes back to
    /// offering Scan My Device and stops describing a scan the results did not come from.
    func testOtherResultsEndTheFinishedCard() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos", results: [photo("aaa")],
                               scannedWith: ran(.highOnly))
        vm.noteDeviceScanFinished(with: deviceScan(.highOnly))

        vm.loadExternalResults(sourceName: "Photos", results: [photo("bbb")],
                               scannedWith: ran(.highOnly))

        XCTAssertTrue(vm.hasScanned)
        XCTAssertFalse(vm.showsFinishedDeviceScan)
    }

    func testResettingTheSessionEndsTheFinishedCard() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos", results: [photo("aaa")],
                               scannedWith: ran(.highOnly))
        vm.noteDeviceScanFinished(with: deviceScan(.highOnly))

        vm.resetScan()

        XCTAssertFalse(vm.showsFinishedDeviceScan)
    }

    // MARK: - Cancels are counted

    func testEveryCancelIsCounted() {
        let vm = ScanViewModel()
        XCTAssertEqual(vm.cancelCount, 0)
        vm.cancelScan()
        XCTAssertEqual(vm.cancelCount, 1, "a cancel with nothing running still counts: the device scan compares counts")
        vm.cancelScan()
        XCTAssertEqual(vm.cancelCount, 2)
    }

    func testResettingTheSessionCountsAsACancel() {
        let vm = ScanViewModel()
        vm.resetScan()
        XCTAssertEqual(vm.cancelCount, 1, "a reset stops a scan, and a device scan waiting on it must see that")
    }

    func testListingAFolderIsNotACancel() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("results-polish-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "x".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let vm = ScanViewModel()

        vm.selectFolders([dir])

        XCTAssertEqual(vm.cancelCount, 0,
                       "the device scan lists the folders through this and would stop itself")
        vm.cancelScan()
    }
}
