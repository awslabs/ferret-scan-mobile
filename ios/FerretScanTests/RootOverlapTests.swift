// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Overlapping scan roots are listed once.
///
/// Reported as: "if I pick duplicate folders, or a higher level for one option where
/// another has a lower-level folder, the scan duplicates findings". Picking On My iPhone
/// and On My iPhone > Downloads walked Downloads twice, and every finding in it was
/// reported twice. The rules (RootOverlap) are pinned first; then the real Go walker
/// runs over real folders, because "listed once" is only true if it is true of what
/// the finder actually returns.
final class RootOverlapTests: XCTestCase {

    // MARK: - The rules

    func testCoverageFollowsHowTheFinderWalks() {
        XCTAssertTrue(RootOverlap.covers("/a", "/a", recursive: false, includeHidden: false),
                      "the same folder always covers itself")
        XCTAssertTrue(RootOverlap.covers("/a", "/a/b/c", recursive: true, includeHidden: false))
        XCTAssertFalse(RootOverlap.covers("/a", "/a/b", recursive: false, includeHidden: false),
                       "a non-recursive walk stops at the folder's own files")
        XCTAssertFalse(RootOverlap.covers("/a/b", "/a", recursive: true, includeHidden: false),
                       "a subfolder never covers its parent")
        XCTAssertFalse(RootOverlap.covers("/a/Down", "/a/Downloads", recursive: true, includeHidden: false),
                       "whole path components, never a string prefix")
        XCTAssertFalse(RootOverlap.covers("/a", "/a/.private/Taxes", recursive: true, includeHidden: false),
                       "the walk never enters a hidden folder, so a root chosen in one is walked itself")
        XCTAssertTrue(RootOverlap.covers("/a", "/a/.private/Taxes", recursive: true, includeHidden: true))
        XCTAssertTrue(RootOverlap.covers("/", "/a", recursive: true, includeHidden: false))
    }

    func testOneFolderSpelledTwoWaysIsOneFolder() throws {
        let dir = try temporaryFolder()
        let viaDots = URL(fileURLWithPath: dir.path + "/sub/..", isDirectory: true)
        let withSlash = URL(fileURLWithPath: dir.path + "/", isDirectory: true)
        XCTAssertEqual(RootOverlap.canonicalPath(viaDots), RootOverlap.canonicalPath(dir))
        XCTAssertEqual(RootOverlap.canonicalPath(withSlash), RootOverlap.canonicalPath(dir))
    }

    func testAncestorsAreWalkedFirstAndOtherwiseTheOrderIsKept() {
        let deep = URL(fileURLWithPath: "/x/y/z")
        let top = URL(fileURLWithPath: "/x")
        let other = URL(fileURLWithPath: "/q")
        XCTAssertEqual(RootOverlap.walkOrder([deep, top, other]).map(\.path), ["/x", "/q", "/x/y/z"])
    }

    // MARK: - The real walk

    func testAFolderAndItsOwnSubfolderListEachFileOnce() async throws {
        let parent = try temporaryFolder()
        let child = try makeFolder("Downloads", in: parent, files: ["secrets.txt", "notes.txt"])
        try write("top.txt", in: parent)

        for roots in [[parent, child], [child, parent]] {
            let result = await ScanViewModel.findDocuments(in: roots, recursive: true, includeHidden: false)
            XCTAssertEqual(Set(result.documents.map(\.name)), ["top.txt", "secrets.txt", "notes.txt"])
            XCTAssertEqual(result.documents.count, 3,
                           "every file once, whichever order the places were chosen in")
            XCTAssertEqual(result.totalFiles, 3, "the totals count each file once too")
            XCTAssertNil(result.fatalError)
        }
    }

    func testTheSameFolderChosenTwiceIsListedOnce() async throws {
        let dir = try temporaryFolder()
        try write("a.txt", in: dir)
        let again = URL(fileURLWithPath: dir.path + "/", isDirectory: true)
        let result = await ScanViewModel.findDocuments(in: [dir, again], recursive: true, includeHidden: false)
        XCTAssertEqual(result.documents.map(\.name), ["a.txt"])
        XCTAssertEqual(result.totalFiles, 1)
    }

    func testANonRecursiveWalkStillListsTheChosenSubfolder() async throws {
        // Not recursive: the parent's walk lists only its own files, so the subfolder
        // the user ALSO chose must still be walked — and nothing is doubled.
        let parent = try temporaryFolder()
        let child = try makeFolder("Downloads", in: parent, files: ["secrets.txt"])
        try write("top.txt", in: parent)
        let result = await ScanViewModel.findDocuments(in: [parent, child], recursive: false, includeHidden: false)
        XCTAssertEqual(Set(result.documents.map(\.name)), ["top.txt", "secrets.txt"])
        XCTAssertEqual(result.documents.count, 2)
    }

    func testAFolderChosenInsideAHiddenFolderIsStillListed() async throws {
        let parent = try temporaryFolder()
        let hidden = try makeFolder(".private", in: parent, files: [])
        let taxes = try makeFolder("Taxes", in: hidden, files: ["return.txt"])
        try write("top.txt", in: parent)
        let result = await ScanViewModel.findDocuments(in: [parent, taxes], recursive: true, includeHidden: false)
        XCTAssertEqual(Set(result.documents.map(\.name)), ["top.txt", "return.txt"],
                       "the parent's walk skips .private, so Taxes is walked on its own")
    }

    // MARK: - The places list says so

    func testACoveredPlaceSaysWhichPlaceCoversIt() {
        let onMyDevice = place(.onMyDevice, "/p/File Provider Storage")
        let downloads = place(.downloads, "/p/File Provider Storage/Downloads")
        let elsewhere = place(.custom, "/q/Taxes", name: "Taxes")
        let places = [downloads, onMyDevice, elsewhere]
        func note(_ p: ScanPlace) -> String? {
            PlacesFlow.overlapNote(for: p, in: places, recursive: true, includeHidden: false)
        }
        // The device word is the platform's ("On My iPhone", "On My Mac" in the Mac bundle).
        XCTAssertEqual(note(downloads),
                       "Inside \(PlaceKind.onMyDevice.title), which is already allowed. Its files are scanned once.")
        XCTAssertNil(note(onMyDevice), "the outer place is the one scanned; it needs no note")
        XCTAssertNil(note(elsewhere))
        XCTAssertNil(PlacesFlow.overlapNote(for: downloads, in: places, recursive: false, includeHidden: false),
                     "not recursive: nothing is covered, so nothing is claimed")
    }

    func testOfTwoPlacesForTheSameFolderOnlyTheLaterOneCarriesTheNote() {
        let own = place(.appFolder, "/c/Documents")
        let picked = place(.custom, "/c/Documents", name: "Ferret Scan")
        let places = [own, picked]
        XCTAssertNil(PlacesFlow.overlapNote(for: own, in: places, recursive: true, includeHidden: false))
        XCTAssertEqual(PlacesFlow.overlapNote(for: picked, in: places, recursive: true, includeHidden: false),
                       "Same folder as Ferret Scan's folder. Its files are scanned once.")
    }

    func testAPlaceThatIsNotAllowedNeitherCoversNorIsCovered() {
        let lost = ScanPlace(kind: .onMyDevice, url: URL(fileURLWithPath: "/p"), name: "On My iPhone",
                             status: .accessLost, addedAt: Date())
        let downloads = place(.downloads, "/p/Downloads")
        XCTAssertNil(PlacesFlow.overlapNote(for: downloads, in: [lost, downloads],
                                            recursive: true, includeHidden: false),
                     "a place the scan cannot read covers nothing: Downloads is walked itself")
    }

    // MARK: - Said at Allow time

    func testGrantingACoveredFolderSaysSoAtAllowTime() {
        let onMyDevice = place(.onMyDevice, "/p/File Provider Storage")
        let downloads = place(.downloads, "/p/File Provider Storage/Downloads")
        let note = PlacesFlow.grantOverlapNotice(for: downloads, in: [onMyDevice, downloads],
                                                 recursive: true, includeHidden: false)
        XCTAssertEqual(note, "Inside \(PlaceKind.onMyDevice.title), which is already allowed. "
                       + "Its files are scanned once.")
    }

    func testGrantingAFolderThatContainsExistingPlacesNamesThem() {
        let downloads = place(.downloads, "/p/File Provider Storage/Downloads")
        let taxes = place(.custom, "/p/File Provider Storage/Taxes", name: "Taxes")
        let onMyDevice = place(.onMyDevice, "/p/File Provider Storage")
        let note = PlacesFlow.grantOverlapNotice(for: onMyDevice, in: [downloads, taxes, onMyDevice],
                                                 recursive: true, includeHidden: false)
        XCTAssertEqual(note, "This folder already contains Downloads and Taxes. "
                       + "Shared files are scanned once.")
        XCTAssertNil(PlacesFlow.grantOverlapNotice(for: onMyDevice, in: [onMyDevice],
                                                   recursive: true, includeHidden: false),
                     "no overlap, nothing to say")
    }

    #if os(iOS)
    // PlacesModel drives the iOS places screens; the Mac pane is MacPlaces.
    @MainActor
    func testTheModelRaisesTheNoticeWhenAPickOverlaps() throws {
        // Through the real pick path (pickerFinished → keep), with real folders and a
        // real grant, so this breaks if the wiring — not just the wording — breaks.
        let suite = "overlap-model-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        PlaceAvailability.overrideForTesting = true
        defer { PlaceAvailability.overrideForTesting = nil }

        let parent = try temporaryFolder()
        let child = try makeFolder("Downloads", in: parent, files: ["a.txt"])
        let settings = ScanSettings(defaults: defaults)
        settings.recursive = true
        settings.saveBookmark(for: parent, kind: .onMyDevice)

        let model = PlacesModel(settings: settings)
        model.pickerFinished(child, for: PlacePickerRequest(kind: nil, start: nil, replacing: nil))
        let notice = try XCTUnwrap(model.notice, "an overlapping pick should say so at once")
        XCTAssertTrue(notice.contains("already allowed"), "got: \(notice)")
        XCTAssertNotNil(settings.places().first { $0.kind == .custom && $0.name == "Downloads" },
                        "the grant is still kept: it costs nothing and survives removing the parent")

        // "Don't keep it" takes the pick back: the grant is forgotten, the notice gone.
        XCTAssertEqual(model.noticedPlace?.name, "Downloads")
        model.removeNoticedPick()
        XCTAssertNil(model.notice)
        XCTAssertNil(model.noticedPlace)
        XCTAssertNil(settings.places().first { $0.kind == .custom && $0.name == "Downloads" },
                     "Don't keep it must forget the overlapping grant "
                     + "(the offered Downloads row stays, Not set up)")

        // A pick with no overlap stays quiet.
        let elsewhere = try temporaryFolder()
        model.pickerFinished(elsewhere, for: PlacePickerRequest(kind: nil, start: nil, replacing: nil))
        XCTAssertNil(model.notice)
        XCTAssertNil(model.noticedPlace)
    }
    #endif

    // MARK: - Helpers

    private var made: [URL] = []

    override func tearDownWithError() throws {
        for url in made { try? FileManager.default.removeItem(at: url) }
        made = []
    }

    private func temporaryFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("overlap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        made.append(dir)
        return dir
    }

    @discardableResult
    private func makeFolder(_ name: String, in parent: URL, files: [String]) throws -> URL {
        let dir = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in files { try write(file, in: dir) }
        return dir
    }

    private func write(_ name: String, in dir: URL) throws {
        try Data("contact jordan@example.com\n".utf8).write(to: dir.appendingPathComponent(name))
    }

    private func place(_ kind: PlaceKind, _ path: String, name: String? = nil) -> ScanPlace {
        ScanPlace(kind: kind, url: URL(fileURLWithPath: path, isDirectory: true),
                  name: name ?? kind.title, status: .allowed, addedAt: Date(timeIntervalSince1970: 1_000))
    }
}
