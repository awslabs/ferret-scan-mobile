// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Combine
import XCTest
@testable import FerretScan

/// The dashboard shows a scan's progress while the scan runs, and its numbers once.
///
/// Reported: "going to the dashboard shows ... clean files increasing and making the
/// findings by type flicker. is that being scanned on open the first time?" The
/// dashboard read the results as they were, and a scan publishes them file by file, so
/// opened during a scan it counted up for as long as the scan took and said nothing
/// about a scan. And types with the same count swapped rows as results arrived.
///
/// These pin what the dashboard shows instead (DashboardProgress), that a device scan
/// counts as one scan from its first step to its last, and the order of the type rows.
@MainActor
final class DashboardDuringScanTests: XCTestCase {

    private func freshSettings() -> ScanSettings {
        ScanSettings(defaults: UserDefaults(suiteName: "dashboard-scan-\(UUID().uuidString)")!)
    }

    private func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dashboard-scan-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func file(_ name: String, types: [String]) -> FileFindings {
        let findings = types.enumerated().map { index, type in
            Finding(type: type, validator: type, confidence: .high, confidenceScore: 90,
                    line: index + 1, masked: "•••", matchText: "", rationale: "", verdict: "")
        }
        return FileFindings(path: "/sample/\(name)", name: name, incomplete: false,
                            error: "", findings: findings)
    }

    private func progress(listing: Bool = false, scanningFiles: Bool = false,
                          done: Int = 0, total: Int = 0,
                          moreResultsComing: Bool = false) -> DashboardProgress? {
        DashboardProgress.current(listing: listing, listingName: "Downloads",
                                  listingProgress: ListingProgress(filesSeen: 40, documents: 38),
                                  scanningFiles: scanningFiles, done: done, total: total,
                                  moreResultsComing: moreResultsComing)
    }

    // MARK: - What the dashboard shows

    func testWithNoScanRunningTheDashboardShowsTheResults() {
        XCTAssertNil(progress())
    }

    /// The reported case: the files are being scanned while the dashboard is open.
    func testAContentScanIsShownAsProgressNotAsNumbers() {
        XCTAssertEqual(progress(scanningFiles: true, done: 412, total: 1423),
                       .scanningFiles(done: 412, total: 1423))
    }

    /// The app lists the remembered folders at launch and scans nothing until asked,
    /// and a refresh lists before it scans. Neither changes the results on screen, so
    /// neither may hide them.
    func testAListingAloneIsNotAScan() {
        XCTAssertNil(progress(listing: true),
                     "a listing with no scan behind it hid the results")
    }

    /// A device scan lists, scans the files, then reads the photos and merges them in.
    /// The view model's own flags are false between those steps and during the photos;
    /// the dashboard must not show half a result in the gaps.
    func testADeviceScanIsOneScanFromItsFirstStepToItsLast() {
        XCTAssertEqual(progress(listing: true, moreResultsComing: true),
                       .findingFiles(name: "Downloads",
                                     progress: ListingProgress(filesSeen: 40, documents: 38)))
        XCTAssertEqual(progress(scanningFiles: true, done: 3, total: 38, moreResultsComing: true),
                       .scanningFiles(done: 3, total: 38))
        XCTAssertEqual(progress(moreResultsComing: true), .stillScanning,
                       "between the files and the photos the dashboard showed the files as the result")
    }

    func testTheViewModelReportsNoScanAtRestAndOneWhileResultsAreComing() {
        let vm = ScanViewModel()
        XCTAssertNil(vm.dashboardProgress)

        vm.resultsStillComing = true
        XCTAssertEqual(vm.dashboardProgress, .stillScanning)

        vm.resultsStillComing = false
        XCTAssertNil(vm.dashboardProgress)
    }

    // MARK: - The device scan sets and clears it

    /// The real coordinator. Fresh settings hold no folder grant, so the scan is short:
    /// the test host's own Documents folder on iOS, nothing on the Mac.
    func testADeviceScanSaysResultsAreComingForItsWholeRunAndThenStops() async {
        let settings = freshSettings()
        settings.saveScanHistory = false
        let vm = ScanViewModel()
        var seen: [Bool] = []
        let watching = vm.$resultsStillComing.sink { seen.append($0) }
        defer { watching.cancel() }

        let coordinator = DeviceScanCoordinator()
        await coordinator.runDeviceScan(vm: vm, photos: PhotoOCRScanner(), settings: settings,
                                        insightsStore: InsightsStore(directory: tempDir()))

        XCTAssertEqual(coordinator.phase, .finished)
        XCTAssertEqual(seen, [false, true, false],
                       "the scan should raise the flag once and lower it once it has finished")
        XCTAssertNil(vm.dashboardProgress, "the scan finished and the dashboard still shows it running")
    }

    /// A scan that is turned away started nothing, so it has nothing to announce.
    func testADeviceScanThatCannotStartLeavesTheFlagAlone() async {
        let settings = freshSettings()
        settings.saveScanHistory = false
        settings.disableAll()
        XCTAssertTrue(settings.allDetectorsDisabled, "this test needs every detector off")
        let vm = ScanViewModel()
        var seen: [Bool] = []
        let watching = vm.$resultsStillComing.sink { seen.append($0) }
        defer { watching.cancel() }

        let coordinator = DeviceScanCoordinator()
        await coordinator.runDeviceScan(vm: vm, photos: PhotoOCRScanner(), settings: settings,
                                        insightsStore: InsightsStore(directory: tempDir()))

        XCTAssertNotNil(coordinator.blockedMessage)
        XCTAssertEqual(seen, [false])
    }

    // MARK: - The words

    func testTheWordsOnTheDashboardWhileAScanRuns() {
        XCTAssertEqual(ScanProgressText.dashboardTitle, "Scan in progress")
        XCTAssertEqual(ScanProgressText.dashboardStillScanning, "Still scanning…")
        XCTAssertEqual(ScanProgressText.dashboardNote,
                       "The results appear here when the scan finishes.")
    }

    // MARK: - Findings by Type keeps its order

    func testTypesAreOrderedByCountThenByName() {
        let files = [
            file("a.txt", types: ["SSN", "EMAIL", "SECRETS"]),
            file("b.txt", types: ["CREDIT_CARD", "SECRETS", "SSN"]),
            file("c.txt", types: ["EMAIL", "CREDIT_CARD", "SECRETS", "PHONE"]),
        ]
        XCTAssertEqual(FindingTypeCount.ordered(in: files), [
            FindingTypeCount(type: "SECRETS", count: 3),
            // Two each: by the name the row shows.
            FindingTypeCount(type: "CREDIT_CARD", count: 2),      // Credit Card
            FindingTypeCount(type: "EMAIL", count: 2),            // Email Address
            FindingTypeCount(type: "SSN", count: 2),              // Social Security Number
            FindingTypeCount(type: "PHONE", count: 1),
        ])
    }

    /// The flicker: the same findings, arriving in another order, must give the same rows.
    func testTheOrderDoesNotDependOnTheOrderTheFilesArrivedIn() {
        let files = (1...40).map { index in
            file("f\(index).txt", types: ["SSN", "EMAIL", "CREDIT_CARD", "PHONE", "IP_ADDRESS", "SECRETS"])
        }
        let expected = FindingTypeCount.ordered(in: files)
        XCTAssertEqual(expected.map(\.count), Array(repeating: 40, count: 6))

        for _ in 0..<20 {
            XCTAssertEqual(FindingTypeCount.ordered(in: files.shuffled()), expected)
        }
        // As the dashboard reads them: out of a dictionary keyed by path.
        var byPath: [String: FileFindings] = [:]
        for file in files {
            byPath[file.path] = file
            XCTAssertEqual(FindingTypeCount.ordered(in: byPath.values).map(\.type),
                           expected.map(\.type),
                           "the rows changed places after \(byPath.count) files")
        }
    }

    func testNoFindingsMeansNoRows() {
        XCTAssertEqual(FindingTypeCount.ordered(in: [file("clean.txt", types: [])]), [])
    }
}
