// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Results remember the settings they were scanned with.
///
/// Asked from a real iPhone: "where is the scanned with line?" The line under a verdict
/// ("Scanned with high-risk findings only") was written from the settings as they are
/// now. A setting can change without the results being scanned again: a device scan's
/// results wait for the next device scan, and a scan with every detector off is
/// refused. The line then described a scan that had not run, and results scanned at
/// High risk only lost it the moment the level was set to Everything.
///
/// These pin what the results keep (`ScanViewModel.scannedWith`), that a pass which
/// cannot read photos never leaves one result at two levels, and that a device scan's
/// results say they are one (`ScanViewModel.deviceScanOptions`) and are not listed
/// again in part. The words of the line are pinned by `DetectionOptionsTests`.
@MainActor
final class ScannedWithTests: XCTestCase {

    private func freshSettings() -> ScanSettings {
        ScanSettings(defaults: UserDefaults(suiteName: "scanned-with-\(UUID().uuidString)")!)
    }

    private func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scanned-with-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func ran(_ sensitivity: FindingSensitivity, checks: [String] = []) -> DetectionOptions {
        DetectionOptions(checks: checks, allDetectorsDisabled: false, sensitivity: sensitivity)
    }

    private func deviceScan(_ sensitivity: FindingSensitivity) -> DeviceScanOptions {
        DeviceScanOptions(scan: ScanOptions(recursive: true, includeHidden: false, checks: [],
                                            allDetectorsDisabled: false, sensitivity: sensitivity),
                          photoScanLimit: 200)
    }

    private func apply(_ sensitivity: FindingSensitivity, checks: [String] = [],
                       allOff: Bool = false, to vm: ScanViewModel) {
        vm.applySettings(recursive: true, includeHidden: false, checks: checks,
                         sensitivity: sensitivity, allDetectorsDisabled: allOff)
    }

    private func photo(_ hash: String) -> FileFindings {
        let finding = Finding(type: "SSN", validator: "ssn", confidence: .high,
                              confidenceScore: 95, line: 1, masked: "•••-••-••••",
                              matchText: "", rationale: "", verdict: "match", ordinal: 0)
        return FileFindings(path: "photo:\(hash)", name: "Photo", incomplete: false,
                            error: "", findings: [finding])
    }

    private func document(_ name: String) -> FileFindings {
        FileFindings(path: "/sample/\(name)", name: name, incomplete: false, error: "", findings: [])
    }

    private func waitForListing(_ vm: ScanViewModel) async {
        let deadline = Date().addingTimeInterval(30)
        while vm.isScanning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func waitForContentScan(_ vm: ScanViewModel) async {
        let deadline = Date().addingTimeInterval(60)
        while vm.isDetecting && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// A view model with a real folder of two small files listed and nothing scanned.
    private func listedFolder() async throws -> ScanViewModel {
        let dir = tempDir()
        for name in ["a.txt", "b.txt"] {
            try "nothing sensitive here\n".data(using: .utf8)!
                .write(to: dir.appendingPathComponent(name))
        }
        let vm = ScanViewModel()
        vm.selectFolder(dir)
        await waitForListing(vm)
        XCTAssertEqual(vm.documents.count, 2, "this test needs the two files listed")
        return vm
    }

    /// The same, scanned to the end with `sensitivity`.
    private func scannedFolder(_ sensitivity: FindingSensitivity,
                               checks: [String] = []) async throws -> ScanViewModel {
        let vm = try await listedFolder()
        apply(sensitivity, checks: checks, to: vm)
        vm.scanContents()
        XCTAssertTrue(vm.isDetecting, "this test needs the content scan to start")
        await waitForContentScan(vm)
        XCTAssertFalse(vm.isDetecting, "the content scan did not settle in time")
        return vm
    }

    // MARK: - A scan keeps what it ran with

    func testNothingIsScannedWithAnythingUntilAScanStarts() async throws {
        let fresh = ScanViewModel()
        XCTAssertNil(fresh.scannedWith)
        XCTAssertNil(fresh.coverageCaveat(detectorCount: 12))
        XCTAssertNil(fresh.deviceScanOptions)

        // A listing reads no file, whatever the settings are.
        let listed = try await listedFolder()
        apply(.highOnly, to: listed)
        XCTAssertNil(listed.scannedWith, "a folder was listed and the results said they were scanned")
    }

    func testAContentScanIsScannedWithTheSettingsItStartedWith() async throws {
        let vm = try await listedFolder()
        apply(.balanced, checks: ["EMAIL", "SSN"], to: vm)

        vm.scanContents()

        XCTAssertEqual(vm.scannedWith, ran(.balanced, checks: ["EMAIL", "SSN"]))
        XCTAssertEqual(vm.coverageCaveat(detectorCount: 12), "2 of 12 detectors · low-confidence hidden")
        await waitForContentScan(vm)
    }

    /// The reported case. The level is changed after the scan and nothing is scanned
    /// again: the line must go on describing the scan that ran.
    func testTheResultsKeepWhatTheyWereScannedWithWhenTheSettingsMoveOn() async throws {
        let vm = try await scannedFolder(.highOnly)
        XCTAssertEqual(vm.coverageCaveat(detectorCount: 12), "high-risk findings only")

        apply(.everything, to: vm)

        XCTAssertEqual(vm.scannedWith, ran(.highOnly),
                       "the settings changed and so did what the results say they were scanned with")
        XCTAssertEqual(vm.coverageCaveat(detectorCount: 12), "high-risk findings only",
                       "results scanned at High risk only read as a full scan once the level was changed")
    }

    /// A scan with every detector off is refused, and the results on screen stay. They
    /// were scanned with detectors on, and must not start saying "0 of 12 detectors".
    func testARefusedScanLeavesWhatTheResultsWereScannedWith() async throws {
        let vm = try await scannedFolder(.highOnly)

        apply(.everything, allOff: true, to: vm)
        vm.scanContents()

        XCTAssertTrue(vm.showDetectorsDisabledAlert, "this test needs the scan to be refused")
        XCTAssertFalse(vm.isDetecting)
        XCTAssertEqual(vm.scannedWith, ran(.highOnly))
    }

    func testScanningAFolderAgainWithNewSettingsIsScannedWithThem() async throws {
        let vm = try await scannedFolder(.highOnly)

        apply(.everything, to: vm)
        vm.scanContents()

        XCTAssertEqual(vm.scannedWith, ran(.everything))
        XCTAssertNil(vm.coverageCaveat(detectorCount: 12))
        await waitForContentScan(vm)
    }

    func testResultsThatAreClearedOrReplacedForgetIt() async throws {
        let cleared = ScanViewModel()
        cleared.loadExternalResults(sourceName: "Photos", results: [photo("aaa")],
                                    scannedWith: ran(.highOnly))
        cleared.noteDeviceScanFinished(with: deviceScan(.highOnly))
        cleared.resetScan()
        XCTAssertNil(cleared.scannedWith)
        XCTAssertNil(cleared.deviceScanOptions)

        // A folder picked in the Scan tab: the listing is not the scan that was on screen.
        let replaced = try await scannedFolder(.highOnly)
        replaced.noteDeviceScanFinished(with: deviceScan(.highOnly))
        replaced.selectFolder(tempDir())
        XCTAssertNil(replaced.scannedWith)
        XCTAssertNil(replaced.deviceScanOptions)
        await waitForListing(replaced)
    }

    // MARK: - Results loaded from another scanner

    /// The photo scanner hands over what it ran with, and the level still reaches the
    /// clean headline as it always did.
    func testPhotoResultsKeepWhatThePhotoScannerRanWith() {
        let vm = ScanViewModel()
        apply(.everything, to: vm)

        vm.loadExternalResults(sourceName: "Photos", results: [photo("aaa")], totalScanned: 2,
                               scannedWith: ran(.balanced, checks: ["EMAIL", "SSN"]))

        XCTAssertEqual(vm.scannedWith, ran(.balanced, checks: ["EMAIL", "SSN"]))
        XCTAssertEqual(vm.sensitivity, .balanced)
        XCTAssertEqual(vm.coverageCaveat(detectorCount: 12), "2 of 12 detectors · low-confidence hidden")
    }

    /// A caller that names nothing is taken to have scanned with the applied settings,
    /// never with nothing: results with no record would read as a full scan.
    func testALoadThatNamesNothingIsTakenToUseTheAppliedSettings() {
        let vm = ScanViewModel()
        apply(.highOnly, checks: ["EMAIL"], to: vm)

        vm.loadExternalResults(sourceName: "Photos", results: [photo("aaa")])

        XCTAssertEqual(vm.scannedWith, ran(.highOnly, checks: ["EMAIL"]))
    }

    func testPhotosMergedIntoFileResultsKeepWhatTheyWereScannedWith() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Documents", results: [document("a.txt")],
                               scannedWith: ran(.highOnly))
        XCTAssertFalse(vm.isPhotoOnlyResults, "this test needs file rows to merge into")

        vm.appendExternalResults(sourceName: "Photos", results: [photo("aaa")],
                                 scannedWith: ran(.highOnly))

        XCTAssertNotNil(vm.findingsByPath["photo:aaa"], "this test needs the photo merged in")
        XCTAssertNotNil(vm.findingsByPath["/sample/a.txt"])
        XCTAssertEqual(vm.scannedWith, ran(.highOnly))
    }

    func testAMergeThatNamesNothingLeavesWhatTheFilesWereScannedWith() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Documents", results: [document("a.txt")],
                               scannedWith: ran(.balanced))
        apply(.everything, to: vm)

        vm.appendExternalResults(sourceName: "Photos", results: [photo("aaa")])

        XCTAssertEqual(vm.scannedWith, ran(.balanced))
    }

    // MARK: - One result, one set of settings

    /// The pass from the Scan tab reads files and no photos, and keeps the photo rows.
    /// With a changed setting it used to leave the files at the new level beside photos
    /// at the old one. The files follow the photos they sit beside.
    func testFilesBesidePhotosAreScannedWithWhatThePhotosWereScannedWith() async throws {
        let vm = try await scannedFolder(.highOnly)
        vm.appendExternalResults(sourceName: "Photos", results: [photo("aaa")],
                                 scannedWith: ran(.highOnly))
        XCTAssertNotNil(vm.findingsByPath["photo:aaa"], "this test needs a photo row beside the files")

        apply(.everything, to: vm)
        vm.scanContents()

        XCTAssertTrue(vm.isDetecting, "the files should still be scanned again")
        XCTAssertEqual(vm.scannedWith, ran(.highOnly),
                       "the files were scanned at a level the photos beside them were not")
        XCTAssertEqual(vm.sensitivity, .highOnly,
                       "the clean headline reads this level, and it must be the level of the scan")
        await waitForContentScan(vm)
        XCTAssertNotNil(vm.findingsByPath["photo:aaa"], "the photo row did not survive the pass")
    }

    // MARK: - A device scan's results

    /// What the Scan tab asks before it scans or lists anything itself. A device scan
    /// that is still running counts: a pass from the Scan tab in the middle of one would
    /// scan the files with other settings than the photos get.
    func testResultsAreADeviceScansWhileItRunsAndOnceItHasFinished() {
        let vm = ScanViewModel()
        XCTAssertFalse(vm.holdsDeviceScan)

        vm.resultsStillComing = true
        XCTAssertTrue(vm.holdsDeviceScan, "a device scan is running and the Scan tab was not told")
        vm.resultsStillComing = false
        XCTAssertFalse(vm.holdsDeviceScan)

        vm.loadExternalResults(sourceName: "Photos", results: [photo("aaa")],
                               scannedWith: ran(.highOnly))
        XCTAssertFalse(vm.holdsDeviceScan, "Scan Photos is not a device scan")
        vm.noteDeviceScanFinished(with: deviceScan(.highOnly))
        XCTAssertTrue(vm.holdsDeviceScan)
    }

    /// A device scan's results keep its settings through a pass from the Scan tab even
    /// when it found no photo: Home goes on describing them as that scan.
    func testADeviceScansResultsKeepItsSettingsThroughAContentScan() async throws {
        let vm = try await scannedFolder(.highOnly)
        vm.noteDeviceScanFinished(with: deviceScan(.highOnly))

        apply(.everything, to: vm)
        vm.scanContents()

        XCTAssertEqual(vm.scannedWith, ran(.highOnly))
        XCTAssertEqual(vm.sensitivity, .highOnly)
        XCTAssertEqual(vm.deviceScanOptions, deviceScan(.highOnly))
        await waitForContentScan(vm)
    }

    /// Listing the folders again replaces the rows: the photo rows left the list while
    /// their findings stayed in the totals. A device scan's results are not listed again
    /// in part.
    func testADeviceScansResultsAreNotListedAgainInPart() async throws {
        let vm = try await scannedFolder(.highOnly)
        vm.appendExternalResults(sourceName: "Photos", results: [photo("aaa")], totalScanned: 2,
                                 scannedWith: ran(.highOnly))
        vm.noteDeviceScanFinished(with: deviceScan(.highOnly))
        let rows = vm.documents.map(\.path)
        XCTAssertTrue(rows.contains("photo:aaa"), "this test needs a photo row in the list")

        vm.scan()

        XCTAssertFalse(vm.isScanning, "a device scan's results were listed again by a folder refresh")
        XCTAssertEqual(vm.documents.map(\.path), rows)
        XCTAssertEqual(vm.deviceScanOptions, deviceScan(.highOnly))
    }

    /// The same refresh still lists a folder scan's results again.
    func testAFolderScansResultsAreStillListedAgain() async throws {
        let vm = try await scannedFolder(.highOnly)

        vm.scan()

        XCTAssertTrue(vm.isScanning, "a folder scan's results were not listed again")
        await waitForListing(vm)
    }

    /// Scan Photos, or anything else that loads other results, ends them being a device
    /// scan's.
    func testOtherResultsLoadedOverADeviceScanAreNotADeviceScans() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos", results: [photo("aaa")],
                               scannedWith: ran(.highOnly))
        vm.noteDeviceScanFinished(with: deviceScan(.highOnly))
        XCTAssertEqual(vm.deviceScanOptions, deviceScan(.highOnly))

        vm.loadExternalResults(sourceName: "Photos", results: [photo("bbb")],
                               scannedWith: ran(.everything))

        XCTAssertNil(vm.deviceScanOptions)
        XCTAssertEqual(vm.scannedWith, ran(.everything))
    }

    /// The real coordinator. On iOS it reads the test host's own Documents folder, which
    /// gets one file here so there is something to scan. On the Mac fresh settings hold
    /// no folder, so nothing is scanned, and a scan that scanned nothing must not claim
    /// whatever results were on screen.
    func testADeviceScanLeavesItsSettingsWithItsResults() async throws {
        let settings = freshSettings()
        settings.saveScanHistory = false
        #if os(iOS)
        // That folder is read only in a build that shares it with the user, so the test
        // says which build it is, whatever build hosts the suite.
        PlaceAvailability.appFolderOverrideForTesting = true
        defer { PlaceAvailability.appFolderOverrideForTesting = nil }
        let sample = ScanSettings.appFolderURL
            .appendingPathComponent("scanned-with-\(UUID().uuidString).txt")
        try FileManager.default.createDirectory(at: ScanSettings.appFolderURL,
                                                withIntermediateDirectories: true)
        try "nothing sensitive here\n".data(using: .utf8)!.write(to: sample)
        defer { try? FileManager.default.removeItem(at: sample) }
        #endif
        let vm = ScanViewModel()
        let atStart = settings.deviceScanOptions

        await DeviceScanCoordinator().runDeviceScan(vm: vm, photos: PhotoOCRScanner(),
                                                    settings: settings,
                                                    insightsStore: InsightsStore(directory: tempDir()))

        #if os(iOS)
        XCTAssertEqual(vm.deviceScanOptions, atStart,
                       "the results of a device scan did not say which scan they came from")
        XCTAssertEqual(vm.scannedWith, atStart.scan.detection)
        // The setting is changed afterwards: the results still say what they ran with.
        settings.sensitivity = atStart.scan.sensitivity == .everything ? .highOnly : .everything
        XCTAssertEqual(vm.scannedWith, atStart.scan.detection)
        XCTAssertTrue(SettingsRefresh.changedSinceScan(scannedWith: vm.deviceScanOptions,
                                                       now: settings.deviceScanOptions))
        #else
        XCTAssertNil(vm.deviceScanOptions, "a scan that scanned nothing claimed results")
        XCTAssertFalse(SettingsRefresh.changedSinceScan(scannedWith: vm.deviceScanOptions, now: atStart),
                       "with no device scan on screen there is nothing for the settings to differ from")
        #endif
    }

    #if DEBUG
    /// The sample scan the UI tests see ran at High risk only, whatever the settings
    /// are. With Everything as the setting, the settings alone have no line to write.
    func testTheSampleDeviceScanSaysWhatItRanWithNotWhatTheSettingsAre() {
        let settings = freshSettings()
        settings.sensitivity = .everything
        let vm = ScanViewModel()
        let coordinator = DeviceScanCoordinator()

        coordinator.seedFinishedScan(vm: vm, settings: settings)

        XCTAssertNil(settings.coverageCaveat, "this test needs settings that withhold nothing")
        XCTAssertEqual(vm.coverageCaveat(detectorCount: settings.allChecks.count),
                       "high-risk findings only")
        XCTAssertEqual(vm.deviceScanOptions, coordinator.scannedWith)
        XCTAssertTrue(SettingsRefresh.changedSinceScan(scannedWith: vm.deviceScanOptions,
                                                       now: settings.deviceScanOptions))
    }
    #endif
}
