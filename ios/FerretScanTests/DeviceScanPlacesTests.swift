// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// A device scan that could not read a place must say so, and must never read as clean
/// (issue #78, part 2).
///
/// Scan My Device leaves out a place whose access was lost or whose folder is missing,
/// rather than walking it and failing. What the user then sees has to carry that: the
/// skipped list names the place and the reason, and the result is marked partial through
/// the same flag a cut-short folder listing uses, which is what turns the results bar's
/// clean headline into "results are partial" and puts the gap in the exported report.
@MainActor
final class DeviceScanPlacesTests: XCTestCase {

    private func missing(_ kind: PlaceKind) -> ScanPlace {
        ScanPlace(kind: kind, url: nil, name: kind.title, status: .folderMissing,
                  addedAt: Date(timeIntervalSince1970: 1))
    }

    /// A clean photo-only result: two photos read, no findings.
    private func cleanPhotoResult() -> ScanViewModel {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos", results: [], totalScanned: 2)
        return vm
    }

    func testASkippedPlaceIsListedAndMakesTheResultPartial() {
        let vm = cleanPhotoResult()
        XCTAssertFalse(vm.listingTruncated, "precondition: nothing marks this result partial yet")
        XCTAssertEqual(vm.totalFindings, 0)

        DeviceScanCoordinator.recordSkipped([missing(.downloads)], in: vm)

        let entry = vm.skippedFiles.first { PlacesFlow.isPlaceEntry($0) }
        XCTAssertEqual(entry?.name, "Downloads", "the skipped list names the place")
        XCTAssertEqual(entry?.reason, PlacesFlow.skipReason(for: .folderMissing), "and says why")
        XCTAssertEqual(vm.skipped, 1, "counted in the skipped total the results header shows")
        XCTAssertTrue(vm.listingTruncated,
                      "zero findings with a place left out is partial, never clean")
        XCTAssertNotNil(vm.listingTruncatedNotice, "the exported report states the gap too")
    }

    func testRecordingTheSamePlaceTwiceListsItOnce() {
        let vm = cleanPhotoResult()
        DeviceScanCoordinator.recordSkipped([missing(.downloads)], in: vm)
        DeviceScanCoordinator.recordSkipped([missing(.downloads)], in: vm)
        XCTAssertEqual(vm.skippedFiles.filter { PlacesFlow.isPlaceEntry($0) }.count, 1)
        XCTAssertEqual(vm.skipped, 1)
    }

    func testAScanThatSkippedNothingIsLeftAlone() {
        let vm = cleanPhotoResult()
        let allowed = ScanPlace(kind: .downloads, url: URL(fileURLWithPath: "/tmp", isDirectory: true),
                                name: "Downloads", status: .allowed, addedAt: Date(timeIntervalSince1970: 1))
        let neverAllowed = ScanPlace(kind: .iCloudDrive, url: nil, name: "iCloud Drive",
                                     status: .notSetUp, addedAt: nil)
        DeviceScanCoordinator.recordSkipped([allowed, neverAllowed], in: vm)
        XCTAssertFalse(vm.listingTruncated, "a place that was read, or never allowed, was not skipped")
        XCTAssertTrue(vm.skippedFiles.isEmpty)
        XCTAssertEqual(vm.skipped, 0)
    }

    /// The real coordinator: a finished scan keeps what the details screen says about
    /// it, which is when it finished, the places it read by name, and whether it was
    /// stopped. Fresh settings hold no folder grant, so the scan is short: the test
    /// host's own Documents folder on iOS, nothing on the Mac.
    func testAFinishedScanKeepsWhatTheDetailsScreenSaysAboutIt() async throws {
        // A build that shares the app's own folder, whatever build hosts this suite.
        PlaceAvailability.appFolderOverrideForTesting = true
        defer { PlaceAvailability.appFolderOverrideForTesting = nil }
        let settings = ScanSettings(
            defaults: UserDefaults(suiteName: "device-scan-places-\(UUID().uuidString)")!)
        settings.saveScanHistory = false
        let history = FileManager.default.temporaryDirectory
            .appendingPathComponent("device-scan-places-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        let coordinator = DeviceScanCoordinator()
        XCTAssertNil(coordinator.finishedAt, "nothing has finished yet")
        XCTAssertEqual(coordinator.scannedPlaces, [])
        let started = Date()

        await coordinator.runDeviceScan(vm: ScanViewModel(), photos: PhotoOCRScanner(),
                                        settings: settings,
                                        insightsStore: InsightsStore(directory: history))

        XCTAssertEqual(coordinator.phase, .finished)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(coordinator.finishedAt), started)
        XCTAssertFalse(coordinator.stoppedEarly, "nobody stopped it")
        #if os(iOS)
        XCTAssertEqual(coordinator.scannedPlaces, [PlaceKind.appFolder.title],
                       "the app's own folder, by the name its place has")
        #else
        XCTAssertEqual(coordinator.scannedPlaces, [], "no folder is read without a grant")
        #endif
    }

    /// A released build does not share the app's own folder with the user, who can put
    /// nothing in it, and the list has no row for it. The device scan read it all the
    /// same and named it among the places it had scanned. With no grant it now reads no
    /// folder.
    func testADeviceScanReadsNoFolderOfItsOwnInABuildThatDoesNotShareOne() async throws {
        PlaceAvailability.appFolderOverrideForTesting = false
        defer { PlaceAvailability.appFolderOverrideForTesting = nil }
        let settings = ScanSettings(
            defaults: UserDefaults(suiteName: "device-scan-places-\(UUID().uuidString)")!)
        settings.saveScanHistory = false
        let history = FileManager.default.temporaryDirectory
            .appendingPathComponent("device-scan-places-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        let coordinator = DeviceScanCoordinator()

        await coordinator.runDeviceScan(vm: ScanViewModel(), photos: PhotoOCRScanner(),
                                        settings: settings,
                                        insightsStore: InsightsStore(directory: history))

        XCTAssertEqual(coordinator.phase, .finished)
        XCTAssertEqual(coordinator.scannedPlaces, [], "no folder is read without a grant")
    }
}
