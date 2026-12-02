// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Several remembered folders instead of one (issue #78).
///
/// The app kept a single bookmark, so granting a second folder silently replaced the
/// first and "Scan My Device" covered only the last pick. iOS cannot discover folders,
/// so the only way to cover more of the device is to keep every grant. These tests pin
/// the storage contract: order, dedupe, the legacy key's migration, removal, and the
/// single-folder accessor the Mac still uses.
///
/// Real directories under temp, because a bookmark can only be made for a URL the
/// process can reach, and the view model must list the files under every root.
@MainActor
final class FolderBookmarksTests: XCTestCase {

    private var root: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bookmarks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "folder-bookmarks-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        // Row composition must not depend on the host's iCloud sign-in state.
        PlaceAvailability.overrideForTesting = true
    }

    override func tearDownWithError() throws {
        PlaceAvailability.overrideForTesting = nil
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func folder(_ name: String, files: [String] = []) throws -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in files {
            try Data("hello \(file)".utf8).write(to: dir.appendingPathComponent(file))
        }
        return dir
    }

    private func names(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent) }

    // MARK: - Storage

    func testEveryGrantedFolderIsKeptOldestFirst() throws {
        let settings = ScanSettings(defaults: defaults)
        settings.saveBookmark(for: try folder("A"))
        settings.saveBookmark(for: try folder("B"))
        settings.saveBookmark(for: try folder("C"))
        XCTAssertEqual(names(settings.resolveBookmarks()), ["A", "B", "C"])
        // A second instance over the same defaults reads the same list: it is persisted.
        XCTAssertEqual(names(ScanSettings(defaults: defaults).resolveBookmarks()), ["A", "B", "C"])
    }

    /// Granting a folder again must not list it twice; it becomes the most recent.
    func testRegrantingAFolderMovesItToTheEndWithoutDuplicating() throws {
        let settings = ScanSettings(defaults: defaults)
        let a = try folder("A")
        settings.saveBookmark(for: a)
        settings.saveBookmark(for: try folder("B"))
        settings.saveBookmark(for: a)
        XCTAssertEqual(names(settings.resolveBookmarks()), ["B", "A"])
    }

    /// The Mac restore and the quick-action check still mean ONE folder: the most recent.
    func testSingleFolderAccessorReturnsTheMostRecent() throws {
        let settings = ScanSettings(defaults: defaults)
        settings.saveBookmark(for: try folder("A"))
        settings.saveBookmark(for: try folder("B"))
        XCTAssertEqual(settings.resolveBookmark()?.lastPathComponent, "B")
    }

    /// A user who had one remembered folder under the old key keeps it, once, and the
    /// old key is not left behind to be migrated again after a removal.
    func testLegacySingleBookmarkIsMigrated() throws {
        let legacy = try folder("Legacy")
        let data = try legacy.bookmarkData(options: Self.creationOptions,
                                           includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: ScanSettings.Keys.folderBookmark)

        let settings = ScanSettings(defaults: defaults)
        XCTAssertEqual(names(settings.resolveBookmarks()), ["Legacy"])
        XCTAssertNil(defaults.data(forKey: ScanSettings.Keys.folderBookmark),
                     "the legacy key is consumed by the migration")

        settings.forgetBookmark(for: legacy)
        XCTAssertEqual(settings.resolveBookmarks(), [], "removed, and not resurrected from the old key")
    }

    func testForgettingOneFolderLeavesTheOthers() throws {
        let settings = ScanSettings(defaults: defaults)
        let b = try folder("B")
        settings.saveBookmark(for: try folder("A"))
        settings.saveBookmark(for: b)
        settings.saveBookmark(for: try folder("C"))
        settings.forgetBookmark(for: b)
        XCTAssertEqual(names(settings.resolveBookmarks()), ["A", "C"])
    }

    func testForgettingAllClearsEverything() throws {
        let settings = ScanSettings(defaults: defaults)
        settings.saveBookmark(for: try folder("A"))
        settings.saveBookmark(for: try folder("B"))
        settings.forgetBookmark()
        XCTAssertEqual(settings.resolveBookmarks(), [])
        XCTAssertNil(settings.resolveBookmark())
        XCTAssertNil(defaults.object(forKey: ScanSettings.Keys.folderBookmarks))
    }

    /// A folder that no longer exists is never handed to the scanner, and the folders
    /// beside it are unaffected. The grant itself is KEPT, named, so the places list
    /// can say "folder missing" and offer Allow again (PlacesTests); it used to be
    /// dropped silently, which made a vanished folder indistinguishable from one the
    /// user never granted.
    func testDeadBookmarkIsSkippedByTheScanRootsAndKeptAsAPlace() throws {
        let settings = ScanSettings(defaults: defaults)
        let gone = try folder("Gone")
        settings.saveBookmark(for: try folder("A"))
        settings.saveBookmark(for: gone)
        settings.saveBookmark(for: try folder("C"))
        try FileManager.default.removeItem(at: gone)
        XCTAssertEqual(names(settings.resolveBookmarks()), ["A", "C"])
        XCTAssertEqual(names(settings.resolveBookmarks()), ["A", "C"], "and it stays out of the roots")
        let missing = settings.places().filter { $0.status == .folderMissing }
        XCTAssertEqual(missing.map(\.name), ["Gone"], "but the list still names it")
    }

    func testRememberOffHidesTheFoldersWithoutScanningThem() throws {
        let settings = ScanSettings(defaults: defaults)
        settings.saveBookmark(for: try folder("A"))
        settings.rememberLastFolder = false
        XCTAssertEqual(settings.resolveBookmarks(), [])
        XCTAssertNil(settings.resolveBookmark())
    }

    private static var creationOptions: URL.BookmarkCreationOptions {
        #if os(macOS)
        return [.withSecurityScope]
        #else
        return [.minimalBookmark]
        #endif
    }

    // MARK: - The view model over several roots

    private func waitForEnumeration(_ vm: ScanViewModel) async {
        let deadline = Date().addingTimeInterval(20)
        while vm.isScanning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// One enumeration over every root: the listing holds both folders' files, keyed by
    /// absolute path, and the counts add up.
    func testSelectFoldersListsFilesFromEveryRoot() async throws {
        let a = try folder("A", files: ["a1.txt", "a2.txt"])
        let b = try folder("B", files: ["b1.txt"])
        let vm = ScanViewModel()
        vm.applySettings(recursive: true, includeHidden: false, checks: [], sensitivity: .everything)
        vm.selectFolders([a, b])
        XCTAssertEqual(vm.folders, [a, b])
        XCTAssertEqual(vm.folder, a, "the single-folder view is the first root")
        await waitForEnumeration(vm)

        XCTAssertFalse(vm.isScanning, "enumeration did not settle in time")
        XCTAssertNil(vm.errorMessage, "both roots are readable")
        XCTAssertEqual(Set(vm.documents.map(\.name)), ["a1.txt", "a2.txt", "b1.txt"])
        XCTAssertEqual(vm.totalFiles, 3)
        XCTAssertTrue(vm.documents.allSatisfy { $0.path.hasPrefix(a.path) || $0.path.hasPrefix(b.path) },
                      "every listed path lies under one of the roots")
    }

    /// One unreadable root among readable ones must neither hide the others' results nor
    /// pass in silence: the readable root's files are listed, the unreadable one is named
    /// in the skipped list, and the "Couldn't read that folder" alert stays down.
    func testOneUnreadableRootIsReportedNotFatal() async throws {
        let a = try folder("A", files: ["a1.txt"])
        let missing = root.appendingPathComponent("Missing", isDirectory: true)
        let vm = ScanViewModel()
        vm.applySettings(recursive: true, includeHidden: false, checks: [], sensitivity: .everything)
        vm.selectFolders([a, missing])
        await waitForEnumeration(vm)

        XCTAssertFalse(vm.isScanning, "enumeration did not settle in time")
        XCTAssertEqual(vm.documents.map(\.name), ["a1.txt"], "the readable root is listed")
        XCTAssertNil(vm.errorMessage, "an alert that offers to pick another folder would discard A's listing")
        XCTAssertTrue(vm.skippedFiles.contains { $0.path == missing.path },
                      "the unreadable folder is named in the skipped list; got \(vm.skippedFiles.map(\.name))")
        XCTAssertEqual(vm.skipped, 1)
    }

    /// When EVERY root is unreadable there is nothing to show, and the alert is the truth.
    func testAllRootsUnreadableIsFatal() async throws {
        let m1 = root.appendingPathComponent("M1", isDirectory: true)
        let m2 = root.appendingPathComponent("M2", isDirectory: true)
        let vm = ScanViewModel()
        vm.applySettings(recursive: true, includeHidden: false, checks: [], sensitivity: .everything)
        vm.selectFolders([m1, m2])
        await waitForEnumeration(vm)

        XCTAssertFalse(vm.isScanning, "enumeration did not settle in time")
        XCTAssertTrue(vm.documents.isEmpty)
        XCTAssertNotNil(vm.errorMessage, "nothing could be read, so the folder-read alert applies")
    }

    /// A single unreadable folder keeps its old behavior exactly: fatal, no skipped row.
    func testSingleUnreadableFolderBehavesAsBefore() async throws {
        let missing = root.appendingPathComponent("Missing", isDirectory: true)
        let vm = ScanViewModel()
        vm.applySettings(recursive: true, includeHidden: false, checks: [], sensitivity: .everything)
        vm.selectFolder(missing)
        await waitForEnumeration(vm)

        XCTAssertFalse(vm.isScanning, "enumeration did not settle in time")
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertTrue(vm.skippedFiles.isEmpty, "a lone root is reported by the alert, not the skipped list")
    }

    // MARK: - Labels and the Insights location

    func testFolderNameNamesUpToTwoFoldersThenCounts() {
        let u = { (n: String) in URL(fileURLWithPath: "/tmp/\(n)", isDirectory: true) }
        XCTAssertEqual(ScanViewModel.folderName(for: []), "No folder selected")
        XCTAssertEqual(ScanViewModel.folderName(for: [u("Downloads")]), "Downloads")
        XCTAssertEqual(ScanViewModel.folderName(for: [u("Downloads"), u("Docs")]), "Downloads and Docs")
        XCTAssertEqual(ScanViewModel.folderName(for: [u("A"), u("B"), u("C")]), "A and 2 more folders")
    }

    /// The location key must not depend on the order the folders were granted in, and a
    /// single folder's key is its path, exactly as before, so existing history still matches.
    func testRecordLocationIsStableAcrossFolderOrder() {
        let a = URL(fileURLWithPath: "/tmp/A", isDirectory: true)
        let b = URL(fileURLWithPath: "/tmp/B", isDirectory: true)
        let one = ScanViewModel()
        one.folders = [a]
        XCTAssertEqual(one.recordLocationPath, a.path)

        let ab = ScanViewModel()
        ab.folders = [a, b]
        let ba = ScanViewModel()
        ba.folders = [b, a]
        XCTAssertEqual(ab.recordLocationPath, ba.recordLocationPath)
        XCTAssertNotEqual(ab.recordLocationPath, a.path,
                          "a scan of A alone must not share a location with a scan of A and B")
        XCTAssertNil(ScanViewModel().recordLocationPath)
    }

    /// Setting the single-folder view replaces the list; a photos-only load relies on it.
    func testSettingFolderReplacesTheList() {
        let vm = ScanViewModel()
        vm.folders = [URL(fileURLWithPath: "/tmp/A"), URL(fileURLWithPath: "/tmp/B")]
        vm.folder = URL(fileURLWithPath: "/Photos")
        XCTAssertEqual(vm.folders, [URL(fileURLWithPath: "/Photos")])
        vm.folder = nil
        XCTAssertFalse(vm.hasFolder)
    }
}
