// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// What closing Settings does to the scan on screen.
///
/// Found on a real iPhone: going from Settings back to Home made the "N clean" count
/// under Review climb by itself. Closing Settings listed and scanned every folder again,
/// whether or not anything had been changed, with no progress row. After a device scan
/// it was also the wrong scan: folders only, so the photos kept the old settings.
///
/// These pin the two rules that replaced it (ScanOptions.swift): only a changed scan
/// setting is a reason to scan again, and a device scan's results are not refreshed in
/// part. Home says the settings changed instead.
@MainActor
final class SettingsRefreshTests: XCTestCase {

    private func freshSettings() -> ScanSettings {
        ScanSettings(defaults: UserDefaults(suiteName: "settings-refresh-\(UUID().uuidString)")!)
    }

    private func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("settings-refresh-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - A look is not a change

    /// The reported case: open Settings, change nothing, close it.
    func testClosingSettingsUnchangedDoesNotScanAgain() {
        let settings = freshSettings()
        let whenOpened = settings.scanOptions

        XCTAssertFalse(SettingsRefresh.shouldRescan(hasResults: true, before: whenOpened,
                                                    after: settings.scanOptions),
                       "closing Settings after a look scanned everything again")
    }

    /// Everything in Settings that is not about what a scan reports.
    func testSettingsThatDoNotChangeAScanAreNotAReasonToScanAgain() {
        let settings = freshSettings()
        let whenOpened = settings.scanOptions

        settings.theme = settings.theme == .dark ? .light : .dark
        settings.reminderEnabled.toggle()
        settings.reminderDays = settings.reminderDays == 30 ? 7 : 30
        settings.clipboardClearSeconds = settings.clipboardClearSeconds == 0 ? 60 : 0
        settings.saveScanHistory.toggle()
        settings.aiSecondOpinionEnabled.toggle()
        settings.rememberLastFolder.toggle()
        settings.showDockBadge.toggle()
        settings.lastScanDate = Date()

        XCTAssertEqual(settings.scanOptions, whenOpened)
        XCTAssertFalse(SettingsRefresh.shouldRescan(hasResults: true, before: whenOpened,
                                                    after: settings.scanOptions))
    }

    // MARK: - A changed scan setting is

    func testEachScanSettingIsAReasonToScanAgain() {
        let changes: [(String, (ScanSettings) -> Void)] = [
            ("subfolders", { $0.recursive.toggle() }),
            ("hidden files", { $0.includeHidden.toggle() }),
            ("report level", { $0.sensitivity = $0.sensitivity == .everything ? .highOnly : .everything }),
            ("one detector off", { $0.disabledChecks = [$0.allChecks[0]] }),
        ]
        for (name, change) in changes {
            let settings = freshSettings()
            XCTAssertFalse(settings.allChecks.isEmpty, "precondition: the engine lists its detectors")
            let whenOpened = settings.scanOptions

            change(settings)

            XCTAssertNotEqual(settings.scanOptions, whenOpened, "\(name) did not change the scan options")
            XCTAssertTrue(SettingsRefresh.shouldRescan(hasResults: true, before: whenOpened,
                                                       after: settings.scanOptions),
                          "\(name) changed and the results were left as they were")
        }
    }

    /// "All detectors off" and "all detectors on" both give the engine an empty list
    /// (ScanSettings.enabledChecks), so the list alone cannot tell them apart.
    func testAllDetectorsOffIsNotTheSameAsAllOn() {
        let settings = freshSettings()
        let allOn = settings.scanOptions
        XCTAssertEqual(allOn.checks, [], "precondition: nothing disabled is the empty list")

        settings.disabledChecks = Set(settings.allChecks)

        XCTAssertEqual(settings.scanOptions.checks, [], "precondition: all disabled is the empty list too")
        XCTAssertNotEqual(settings.scanOptions, allOn)
    }

    /// Changing a setting and changing it back leaves nothing to refresh.
    func testChangingASettingBackIsNotAChange() {
        let settings = freshSettings()
        let whenOpened = settings.scanOptions

        settings.includeHidden.toggle()
        settings.includeHidden.toggle()

        XCTAssertFalse(SettingsRefresh.shouldRescan(hasResults: true, before: whenOpened,
                                                    after: settings.scanOptions))
    }

    // MARK: - The edges

    func testNothingIsScannedAgainWhenThereAreNoResults() {
        let settings = freshSettings()
        let whenOpened = settings.scanOptions
        settings.sensitivity = .everything

        XCTAssertFalse(SettingsRefresh.shouldRescan(hasResults: false, before: whenOpened,
                                                    after: settings.scanOptions))
    }

    /// If the opening of Settings was not seen there is nothing to compare with. Then it
    /// scans again, as it always did: results that disagree with the settings and say
    /// nothing are worse than a pass that was not needed.
    func testAnOpeningThatWasNotSeenStillScansAgain() {
        let settings = freshSettings()

        XCTAssertTrue(SettingsRefresh.shouldRescan(hasResults: true, before: nil,
                                                   after: settings.scanOptions))
    }

    // MARK: - The device scan: Home says so, and scans nothing by itself

    /// How many photos are checked changes a device scan and not a folder scan.
    func testThePhotoLimitChangesADeviceScanOnly() {
        let settings = freshSettings()
        let folderScan = settings.scanOptions
        let deviceScan = settings.deviceScanOptions

        settings.photoScanLimit = settings.photoScanLimit == 500 ? 200 : 500

        XCTAssertEqual(settings.scanOptions, folderScan)
        XCTAssertNotEqual(settings.deviceScanOptions, deviceScan)
    }

    func testHomeSaysNothingBeforeAnyDeviceScan() {
        let settings = freshSettings()

        XCTAssertFalse(SettingsRefresh.changedSinceScan(scannedWith: nil,
                                                        now: settings.deviceScanOptions))
    }

    func testHomeSaysTheSettingsChangedOnlyWhileTheyDiffer() {
        let settings = freshSettings()
        let scannedWith = settings.deviceScanOptions
        XCTAssertFalse(SettingsRefresh.changedSinceScan(scannedWith: scannedWith,
                                                        now: settings.deviceScanOptions))

        settings.sensitivity = .everything
        XCTAssertTrue(SettingsRefresh.changedSinceScan(scannedWith: scannedWith,
                                                       now: settings.deviceScanOptions),
                      "the report level changed and Home did not say so")

        settings.sensitivity = scannedWith.scan.sensitivity
        XCTAssertFalse(SettingsRefresh.changedSinceScan(scannedWith: scannedWith,
                                                        now: settings.deviceScanOptions),
                       "the setting was changed back and Home still said it had changed")

        settings.photoScanLimit = settings.photoScanLimit == 500 ? 200 : 500
        XCTAssertTrue(SettingsRefresh.changedSinceScan(scannedWith: scannedWith,
                                                       now: settings.deviceScanOptions),
                      "the photo limit changed and Home did not say so")
    }

    /// What Home says while they differ: "settings changed" on its details row, and on
    /// the details screen the setting by name, ending with the button that applies it.
    func testHomeSaysTheSettingsChangedAndWhatToDoAboutIt() {
        let settings = freshSettings()
        let scannedWith = settings.deviceScanOptions
        settings.sensitivity = scannedWith.scan.sensitivity == .everything ? .highOnly : .everything
        let details = ScanDetails(scannedWith: scannedWith, settingsNow: settings.deviceScanOptions,
                                  detectorCount: settings.allChecks.count)

        XCTAssertEqual(details.homeGapLine, "Settings changed")
        let note = details.settingsChangeNote ?? ""
        XCTAssertTrue(note.hasPrefix("You changed Report from "), note)
        XCTAssertTrue(note.hasSuffix("\(ScanDetailsText.scanAgain) to apply it."), note)
    }

    /// The real coordinator: a device scan that finishes keeps the settings it started
    /// with, which is what Home compares. Fresh settings hold no folder grant, so the
    /// scan is short: the test host's own Documents folder on iOS, nothing on the Mac.
    func testAFinishedDeviceScanKeepsTheSettingsItRanWith() async {
        let settings = freshSettings()
        settings.saveScanHistory = false
        let coordinator = DeviceScanCoordinator()
        XCTAssertNil(coordinator.scannedWith, "nothing has been scanned yet")
        let atStart = settings.deviceScanOptions

        await coordinator.runDeviceScan(vm: ScanViewModel(), photos: PhotoOCRScanner(),
                                        settings: settings,
                                        insightsStore: InsightsStore(directory: tempDir()))

        XCTAssertEqual(coordinator.phase, .finished)
        XCTAssertEqual(coordinator.scannedWith, atStart)
        XCTAssertFalse(SettingsRefresh.changedSinceScan(scannedWith: coordinator.scannedWith,
                                                        now: settings.deviceScanOptions))

        settings.includeHidden.toggle()
        XCTAssertTrue(SettingsRefresh.changedSinceScan(scannedWith: coordinator.scannedWith,
                                                       now: settings.deviceScanOptions))
    }
}
