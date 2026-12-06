// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// A folder scan must show a number that moves.
///
/// Found on a real iPhone: Scan My Device over iCloud Drive showed "Scanning iCloud
/// Drive…" beside a spinner for the whole scan, and it looked as if the phone had
/// stopped. Photos already said "12 of 200". A folder scan now says how many files it
/// has seen while it lists them, and "N of M files" with a percentage while it scans
/// them. These tests pin the wording, the arithmetic, and that the counts the app shows
/// are the engine's own.
@MainActor
final class ScanProgressTests: XCTestCase {

    // MARK: - Finding files (the listing)

    func testTheListingLineNamesThePlaceBeingListed() {
        XCTAssertEqual(ScanProgressText.findingTitle(name: "iCloud Drive"),
                       "Finding documents in iCloud Drive…")
    }

    /// "0 files seen so far" reads as a result. Until the first file there is only the
    /// spinner and the place's name.
    func testNoCountIsShownBeforeTheFirstFile() {
        XCTAssertNil(ScanProgressText.findingDetail(ListingProgress()))
    }

    func testTheListingCountsEveryFileSeen() {
        XCTAssertEqual(ScanProgressText.findingDetail(ListingProgress(filesSeen: 1, documents: 1)),
                       "1 file seen so far")
        XCTAssertEqual(ScanProgressText.findingDetail(ListingProgress(filesSeen: 1240, documents: 1240)),
                       "1240 files seen so far")
    }

    /// The scan that follows counts up to the files that CAN be scanned. When that is
    /// fewer than the files seen, the listing says so, or "1240 seen" followed by
    /// "of 1180" reads as 60 files going missing.
    func testTheListingSaysHowManyWillBeScannedWhenThatIsFewer() {
        XCTAssertEqual(ScanProgressText.findingDetail(ListingProgress(filesSeen: 1240, documents: 1180)),
                       "1240 files seen so far · 1180 to scan")
        XCTAssertEqual(ScanProgressText.findingDetail(ListingProgress(filesSeen: 3, documents: 0)),
                       "3 files seen so far · 0 to scan")
    }

    // MARK: - Scanning (the content scan)

    func testTheScanLineIsFilesDoneOfTheTotalAndAPercentage() {
        XCTAssertEqual(ScanProgressText.scanningTitle(name: "iCloud Drive"), "Scanning iCloud Drive")
        XCTAssertEqual(ScanProgressText.scanningDetail(done: 37, total: 1240), "37 of 1240 files · 2%")
        XCTAssertEqual(ScanProgressText.scanningDetail(done: 0, total: 5), "0 of 5 files · 0%")
        XCTAssertEqual(ScanProgressText.scanningDetail(done: 5, total: 5), "5 of 5 files · 100%")
        XCTAssertEqual(ScanProgressText.scanningDetail(done: 1, total: 1), "1 of 1 file · 100%")
    }

    /// 100% must mean finished. Rounding to nearest would show it one file early on any
    /// folder of 200 files or more.
    func testThePercentageReaches100OnlyWhenEveryFileIsDone() {
        XCTAssertEqual(ScanProgressText.percent(done: 1239, total: 1240), 99)
        XCTAssertEqual(ScanProgressText.percent(done: 1240, total: 1240), 100)
        XCTAssertEqual(ScanProgressText.percent(done: 199, total: 200), 99)
    }

    /// 0.29 * 100 is 28.999… in floating point, so a percentage taken from the fraction
    /// reads one low. Every whole percentage of 100 files must come out exact.
    func testThePercentageIsExactForEveryCountOutOfAHundred() {
        for done in 0...100 {
            XCTAssertEqual(ScanProgressText.percent(done: done, total: 100), done)
        }
    }

    func testTheBarFollowsTheCounts() throws {
        XCTAssertEqual(try XCTUnwrap(ScanProgressText.fraction(done: 0, total: 4)), 0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(ScanProgressText.fraction(done: 1, total: 4)), 0.25, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(ScanProgressText.fraction(done: 4, total: 4)), 1, accuracy: 0.0001)
    }

    /// With no total there is nothing to be a fraction of: no bar (a spinner is drawn
    /// instead), no percentage, no "0 of 0 files".
    func testWithNothingToCountThereIsNoBarAndNoLine() {
        XCTAssertNil(ScanProgressText.fraction(done: 0, total: 0))
        XCTAssertNil(ScanProgressText.percent(done: 0, total: 0))
        XCTAssertNil(ScanProgressText.scanningDetail(done: 0, total: 0))
    }

    /// A count outside 0…total would draw a bar past its end or a negative percentage.
    func testCountsAreHeldWithinTheTotal() throws {
        XCTAssertEqual(try XCTUnwrap(ScanProgressText.fraction(done: 9, total: 4)), 1, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(ScanProgressText.fraction(done: -1, total: 4)), 0, accuracy: 0.0001)
        XCTAssertEqual(ScanProgressText.scanningDetail(done: 9, total: 4), "4 of 4 files · 100%")
        XCTAssertEqual(ScanProgressText.scanningDetail(done: -1, total: 4), "0 of 4 files · 0%")
    }

    // MARK: - The box the engine writes to

    func testTheBoxHoldsTheLatestReading() {
        let box = ListingProgressBox()
        XCTAssertEqual(box.get(), ListingProgress())
        box.set(ListingProgress(filesSeen: 3, documents: 2))
        box.set(ListingProgress(filesSeen: 7, documents: 5))
        XCTAssertEqual(box.get(), ListingProgress(filesSeen: 7, documents: 5))
    }

    /// The engine writes from its own thread while the main actor reads. Every reading
    /// must be one that was written whole, never half of one and half of another.
    func testTheBoxIsSafeToWriteAndReadFromDifferentThreads() {
        let box = ListingProgressBox()
        let lock = NSLock()
        var torn = 0
        DispatchQueue.concurrentPerform(iterations: 2000) { i in
            if i.isMultiple(of: 2) {
                box.set(ListingProgress(filesSeen: i, documents: i))
            } else {
                let reading = box.get()
                if reading.filesSeen != reading.documents {
                    lock.lock()
                    torn += 1
                    lock.unlock()
                }
            }
        }
        XCTAssertEqual(torn, 0, "a reading mixed two writes")
    }

    // MARK: - The counts are the engine's own

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret-progress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A folder under the test root holding `files`. A `.zip` is a file the engine sees
    /// but cannot scan, which is what makes "seen" and "to scan" differ.
    private func folder(_ name: String, files: [String]) throws -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in files {
            let text = file.hasSuffix(".zip") ? "PK\u{03}\u{04}binary" : "nothing sensitive here"
            try text.data(using: .utf8)!.write(to: dir.appendingPathComponent(file))
        }
        return dir
    }

    /// The finder reports while it walks, and the last report is the result's own
    /// totals: the number the user watched go up is the number the listing then shows.
    func testTheFinderReportsWhileItWalksAndEndsOnItsTotals() throws {
        let dir = try folder("A", files: ["a.txt", "b.csv", "c.yaml", "d.zip"])

        let collected = Readings()
        let result = DocumentFinder.find(in: dir, recursive: true) { filesSeen, documents in
            collected.add(ListingProgress(filesSeen: filesSeen, documents: documents))
        }
        let readings = collected.all

        XCTAssertNil(result.fatalError)
        XCTAssertEqual(result.totalFiles, 4)
        XCTAssertEqual(result.documents.count, 3)
        XCTAssertFalse(readings.isEmpty, "the walk reported nothing")
        XCTAssertEqual(readings.last, ListingProgress(filesSeen: 4, documents: 3))
        XCTAssertEqual(readings.map(\.filesSeen), readings.map(\.filesSeen).sorted(),
                       "the count must only go up")
        for reading in readings {
            XCTAssertLessThanOrEqual(reading.documents, reading.filesSeen)
        }
    }

    /// Asking for progress must not change what is found.
    func testAskingForProgressDoesNotChangeTheListing() throws {
        let dir = try folder("A", files: ["a.txt", "b.csv", "d.zip"])
        let plain = DocumentFinder.find(in: dir, recursive: true)
        let watched = DocumentFinder.find(in: dir, recursive: true) { _, _ in }

        XCTAssertEqual(Set(watched.documents), Set(plain.documents))
        XCTAssertEqual(Set(watched.skippedFiles), Set(plain.skippedFiles))
        XCTAssertEqual(watched.totalFiles, plain.totalFiles)
        XCTAssertEqual(watched.skipped, plain.skipped)
        XCTAssertEqual(watched.truncated, plain.truncated)
    }

    /// Scan My Device lists several places in one go. The count carries on from one
    /// folder into the next instead of starting again at each.
    func testTheCountCarriesOnAcrossFolders() async throws {
        let a = try folder("A", files: ["a1.txt", "a2.txt", "a3.zip"])
        let b = try folder("B", files: ["b1.txt", "b2.txt"])

        let box = ListingProgressBox()
        let result = await ScanViewModel.findDocuments(in: [a, b], recursive: true,
                                                       includeHidden: false, progress: box)

        XCTAssertEqual(result.totalFiles, 5)
        XCTAssertEqual(box.get(), ListingProgress(filesSeen: 5, documents: 4),
                       "the last reading is both folders together, not the last folder alone")
    }

    // MARK: - The view model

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

    /// The listing's count ends on the listing's own totals, and a content scan counts
    /// every file it was given.
    func testTheViewModelPublishesTheListingTotalsThenTheScanCounts() async throws {
        let dir = try folder("A", files: ["a.txt", "b.csv", "c.yaml", "d.zip"])
        let vm = ScanViewModel()
        vm.applySettings(recursive: true, includeHidden: false, checks: [], sensitivity: .everything)

        vm.selectFolder(dir)
        XCTAssertEqual(vm.listingProgress, ListingProgress(), "a listing starts its count at zero")
        await waitForListing(vm)
        XCTAssertFalse(vm.isScanning, "the listing did not settle in time")
        XCTAssertEqual(vm.listingProgress, ListingProgress(filesSeen: 4, documents: 3))
        XCTAssertEqual(vm.listingProgress.filesSeen, vm.totalFiles)
        XCTAssertEqual(vm.listingProgress.documents, vm.documents.count)

        vm.scanContents()
        XCTAssertTrue(vm.isDetecting, "the content scan did not start")
        XCTAssertEqual(vm.detectTotal, 3, "the total is known as soon as the scan starts")
        XCTAssertEqual(vm.detectDone, 0)
        await waitForContentScan(vm)
        XCTAssertFalse(vm.isDetecting, "the content scan did not settle in time")
        XCTAssertEqual(vm.detectDone, 3)
        XCTAssertEqual(vm.detectTotal, 3)
        XCTAssertEqual(vm.detectProgress, 1, accuracy: 0.0001)
    }

    /// Listing again must not start from the previous listing's total: the count would
    /// sit at the old number until the new walk passed it.
    func testListingAgainStartsTheCountFromZero() async throws {
        let dir = try folder("A", files: ["a.txt", "b.csv"])
        let vm = ScanViewModel()
        vm.applySettings(recursive: true, includeHidden: false, checks: [], sensitivity: .everything)
        vm.selectFolder(dir)
        await waitForListing(vm)
        XCTAssertEqual(vm.listingProgress.filesSeen, 2)

        vm.scan()
        XCTAssertTrue(vm.isScanning)
        XCTAssertEqual(vm.listingProgress, ListingProgress())
        await waitForListing(vm)
        XCTAssertEqual(vm.listingProgress.filesSeen, 2)
    }

    /// A cancelled scan must not leave "3 of 3 files" behind for the next one to show.
    func testCancellingClearsTheScanCounts() async throws {
        let dir = try folder("A", files: ["a.txt", "b.csv"])
        let vm = ScanViewModel()
        vm.applySettings(recursive: true, includeHidden: false, checks: [], sensitivity: .everything)
        vm.selectFolder(dir)
        await waitForListing(vm)
        vm.scanContents()
        await waitForContentScan(vm)
        XCTAssertEqual(vm.detectTotal, 2)

        vm.cancelScan()
        XCTAssertEqual(vm.detectDone, 0)
        XCTAssertEqual(vm.detectTotal, 0)
    }
}

/// Collects what the finder reports. The engine calls back on its own thread, not the
/// test's, so the readings are kept under a lock.
private final class Readings: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ListingProgress] = []

    func add(_ reading: ListingProgress) {
        lock.lock()
        items.append(reading)
        lock.unlock()
    }

    var all: [ListingProgress] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}
