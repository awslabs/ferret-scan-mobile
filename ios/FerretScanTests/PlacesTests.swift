// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Combine
import XCTest
@testable import FerretScan

/// Places: each common folder allowed once, kept, and re-asked only when the access
/// goes away (issue #78).
///
/// Apple gives an app no way to find Downloads, iCloud Drive, Desktop or Documents by
/// itself; the user confirms each one once and the grant is kept as a bookmark. Apple
/// also says the user can revoke that grant in Settings and the app "must be ready to
/// handle failures". These tests pin what the status engine says in each case:
/// never set up, allowed, access lost (the folder exists but reading is refused),
/// folder missing (the bookmark no longer resolves), and what a re-ask should open.
///
/// Real directories under temp, because a bookmark can only be made for a URL the
/// process can reach, and "access lost" is produced by taking the folder's read
/// permission away, the closest a test can get to a revoked grant.
@MainActor
final class PlacesTests: XCTestCase {

    private var root: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private var lockedFolders: [URL] = []

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("places-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "places-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        // The suite must not depend on whether the host is signed into iCloud; tests
        // that pin the signed-out behavior pass iCloudAvailable explicitly.
        PlaceAvailability.overrideForTesting = true
        // Nor on whether the build that hosts it shares the app's own folder; the test
        // of a build that does not passes sharesAppFolder explicitly.
        PlaceAvailability.appFolderOverrideForTesting = true
    }

    override func tearDownWithError() throws {
        PlaceAvailability.overrideForTesting = nil
        PlaceAvailability.appFolderOverrideForTesting = nil
        for url in lockedFolders { unlock(url) }
        lockedFolders = []
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func folder(_ name: String, under parent: URL? = nil, files: [String] = ["a.txt"]) throws -> URL {
        let dir = (parent ?? root).appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in files {
            try Data("hello \(file)".utf8).write(to: dir.appendingPathComponent(file))
        }
        return dir
    }

    /// Take the folder's permissions away so a read is refused, as a revoked grant is.
    private func lock(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        lockedFolders.append(url)
    }

    private func unlock(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private func row(_ kind: PlaceKind, in settings: ScanSettings, probe: Bool = true) -> ScanPlace? {
        settings.places(probe: probe).first { $0.kind == kind }
    }

    private func samePath(_ a: URL?, _ b: URL?) -> Bool {
        a?.standardizedFileURL.path == b?.standardizedFileURL.path
    }

    // MARK: - The list

    func testEveryOfferedFolderStartsAsNotSetUp() {
        let settings = ScanSettings(defaults: defaults)
        let places = settings.places()
        let offeredFolders = PlaceKind.offered.filter { $0.isFolder }
        #if os(iOS)
        let expected = offeredFolders + [.appFolder]
        #else
        let expected = offeredFolders
        #endif
        XCTAssertEqual(places.map { $0.kind }, expected,
                       "one row per offered folder kind, in order"
                       + " (iOS appends the app's own, grant-free folder)")
        let offered = places.filter { $0.kind != .appFolder }
        XCTAssertTrue(offered.allSatisfy { $0.status == .notSetUp && $0.url == nil })
        XCTAssertFalse(places.contains { $0.kind == .photos }, "Photos is not a folder grant")
        for place in offered {
            XCTAssertEqual(place.name, place.kind.title)
            XCTAssertEqual(place.id, place.kind.rawValue)
        }
    }

    #if os(iOS)
    func testTheAppsOwnFolderIsCoveredWithoutAGrantInABuildThatSharesIt() throws {
        let settings = ScanSettings(defaults: defaults)
        let own = try XCTUnwrap(row(.appFolder, in: settings))
        XCTAssertEqual(own.status, .allowed, "no permission to ask for")
        XCTAssertTrue(samePath(own.url, ScanSettings.appFolderURL))
        XCTAssertNil(own.addedAt, "synthesized, not recorded")
        XCTAssertFalse(PlacesFlow.canRemove(own), "there is no grant to remove")
        XCTAssertNil(PlacesFlow.actionTitle(for: own.status), "nothing to allow")
        // Even with remembering off: the app folder is not a remembered grant.
        settings.rememberLastFolder = false
        XCTAssertEqual(row(.appFolder, in: settings)?.status, .allowed)
        XCTAssertTrue(samePath(ScanSettings.appFolderRoots().first, ScanSettings.appFolderURL),
                      "and a device scan reads it")
        XCTAssertEqual(ScanSettings.appFolderRoots().count, 1)
    }

    /// A released build does not share its Documents folder with the user: the folder is
    /// not in the Files app, and its user can put no file in it. The list named it as a
    /// place all the same ("Ferret Scan's folder", Allowed), counted it in "Scanning N
    /// places", and every device scan read it (seen on an iPhone, 2026-12-11).
    func testTheAppsOwnFolderIsNoPlaceInABuildThatDoesNotShareIt() {
        let settings = ScanSettings(defaults: defaults)
        let places = settings.places(sharesAppFolder: false)
        XCTAssertFalse(places.contains { $0.kind == .appFolder })
        XCTAssertEqual(places.map { $0.kind }, PlaceKind.offered.filter { $0.isFolder },
                       "the offered folders, and nothing else")
        XCTAssertEqual(PlacesFlow.allowedCount(photos: .notAsked, places: places), 0,
                       "so it is not counted either")
        XCTAssertFalse(PlacesFlow.hasAnySource(photosAllowed: false, places: places),
                       "with nothing allowed, Scan My Device opens the places screen")
        XCTAssertEqual(ScanSettings.appFolderRoots(shared: false), [], "and no scan reads it")

        // The default follows the build, here pinned to one that does not share it.
        PlaceAvailability.appFolderOverrideForTesting = false
        XCTAssertNil(row(.appFolder, in: settings))
        XCTAssertEqual(ScanSettings.appFolderRoots(), [])
    }

    /// The model behind the list, with real folders and real grants, so this breaks if
    /// the wiring breaks and not only the rule (PlacesFlowTests has the rule). Once
    /// iCloud Drive and On My iPhone are both allowed whole, Downloads has no row, no
    /// folder is left for "Allow everything", and no line explains a button that is not
    /// there. Switching Include subfolders off brings the row back, and the model says
    /// it changed: that switch is on the same screen as the list.
    func testTheModelLeavesDownloadsOutOnceBothPlacesItCanBeInAreAllowed() throws {
        let settings = ScanSettings(defaults: defaults)
        settings.recursive = true
        let model = PlacesModel(settings: settings)
        func folderSteps() -> [PlaceStep] {
            PlacesFlow.allowEverythingSteps(photos: nil, places: model.listedPlaces, canKeepFolders: true)
        }
        XCTAssertTrue(model.listedPlaces.contains { $0.kind == .downloads }, "nothing is allowed yet")
        XCTAssertEqual(model.hint, PlacesFlow.generalHint)

        // An iCloudDrive record can only come from the real iCloud folder, so the test
        // writes the record the way ScanSettings stores it.
        let data = try XCTUnwrap(PlaceGrantResolver.bookmarkData(for: try folder("Cloud")))
        let cloud = PlaceRecord(kind: .iCloudDrive, grant: .bookmark(data), name: "iCloud Drive", addedAt: Date())
        defaults.set(try JSONEncoder().encode([cloud]), forKey: "scanPlaces")
        model.refresh()
        XCTAssertTrue(model.listedPlaces.contains { $0.kind == .downloads },
                      "On My iPhone is not allowed, and Safari may be saving there")

        settings.saveBookmark(for: try folder(PlacesFlow.fileProviderRootName), kind: .onMyDevice)
        model.refresh()
        XCTAssertEqual(model.listedPlaces.map { $0.kind }, [.iCloudDrive, .onMyDevice, .appFolder])
        XCTAssertTrue(model.listedPlaces.allSatisfy { $0.status == .allowed })
        XCTAssertTrue(model.places.contains { $0.kind == .downloads && $0.status == .notSetUp },
                      "the place is still known, it only has no row")
        XCTAssertEqual(folderSteps(), [], "Allow everything has no folder left to ask for")
        XCTAssertNil(model.hint)

        var changes = 0
        let watching = model.objectWillChange.sink { changes += 1 }
        defer { watching.cancel() }
        settings.recursive = false
        XCTAssertGreaterThan(changes, 0, "the list is drawn again when the setting it depends on changes")
        XCTAssertTrue(model.listedPlaces.contains { $0.kind == .downloads },
                      "without subfolders a scan reads only the top of each place")
        XCTAssertEqual(folderSteps().count, 1)
        XCTAssertEqual(model.hint, PlacesFlow.generalHint)
    }
    #endif

    /// Whether the folder is shared is read from the build's own Info.plist (Apple's
    /// `UIFileSharingEnabled`). The Mac app never has that key.
    func testWhetherTheAppsOwnFolderIsSharedFollowsTheBuild() {
        PlaceAvailability.appFolderOverrideForTesting = nil
        #if os(macOS)
        XCTAssertFalse(PlaceAvailability.sharesAppFolder)
        #else
        let key = Bundle.main.object(forInfoDictionaryKey: "UIFileSharingEnabled") as? Bool
        XCTAssertEqual(PlaceAvailability.sharesAppFolder, key ?? false)
        #endif
        PlaceAvailability.appFolderOverrideForTesting = false
        XCTAssertFalse(PlaceAvailability.sharesAppFolder)
        PlaceAvailability.appFolderOverrideForTesting = true
        XCTAssertTrue(PlaceAvailability.sharesAppFolder)
    }

    func testICloudDriveIsNotOfferedWhileSignedOutButAGrantStaysListed() throws {
        let settings = ScanSettings(defaults: defaults)
        XCTAssertFalse(settings.places(iCloudAvailable: false).contains { $0.kind == .iCloudDrive },
                       "no row for a place that cannot exist on this device")
        XCTAssertTrue(settings.places(iCloudAvailable: true).contains { $0.kind == .iCloudDrive })

        // Grant it, then "sign out": the row must stay, reporting honestly (sign-out
        // turns it into folder missing / access lost), not silently vanish with its
        // grant. An iCloudDrive record can only come from the real iCloud root, so the
        // test writes the record the way ScanSettings stores it.
        let cloud = try folder("Cloud")
        let data = try XCTUnwrap(PlaceGrantResolver.bookmarkData(for: cloud))
        let record = PlaceRecord(kind: .iCloudDrive, grant: .bookmark(data),
                                 name: "iCloud Drive", addedAt: Date())
        defaults.set(try JSONEncoder().encode([record]), forKey: "scanPlaces")
        let kept = settings.places(iCloudAvailable: false)
        let cloudRow = try XCTUnwrap(kept.first { $0.kind == .iCloudDrive },
                                     "an existing grant is always listed")
        XCTAssertEqual(cloudRow.status, .allowed)
    }

    func testTheLocalProviderRootIsRecordedAsOnMyDeviceWhateverRowWasTapped() throws {
        let providerRoot = try folder(PlacesFlow.fileProviderRootName)
        XCTAssertEqual(PlaceKind.infer(from: providerRoot, intended: .downloads), .onMyDevice,
                       "Allow Downloads, Open on the local root: that folder IS On My iPhone, "
                       + "not a custom place named 'File Provider Storage'")
        XCTAssertEqual(PlaceKind.infer(from: providerRoot, intended: nil), .onMyDevice)
        XCTAssertEqual(PlaceKind.infer(from: providerRoot, intended: .iCloudDrive), .onMyDevice)
    }

    #if os(iOS)
    func testDownloadsOffersNoStartingHintWhileICloudIsSignedOut() {
        // iOS only: the Mac's Downloads is a local folder macOS itself asks about, so
        // its hint does not depend on iCloud.
        PlaceAvailability.overrideForTesting = false
        XCTAssertNil(PlaceKind.downloads.startingURL,
                     "a hint the picker cannot honor opens the picker somewhere else "
                     + "with Open enabled; no hint beats a wrong hint")
        PlaceAvailability.overrideForTesting = true
        XCTAssertEqual(PlaceKind.downloads.startingURL?.lastPathComponent, "Downloads")
    }
    #endif

    func testAGrantedFolderIsAllowedAndKeepsTheRowItWasGrantedFor() throws {
        let settings = ScanSettings(defaults: defaults)
        // The local "On My iPhone" provider has no knowable path, so the tapped row is trusted.
        let stuff = try folder("Stuff")
        settings.saveBookmark(for: stuff, kind: .onMyDevice)
        let granted = try XCTUnwrap(row(.onMyDevice, in: settings))
        XCTAssertEqual(granted.status, .allowed)
        XCTAssertEqual(granted.name, "Stuff")
        XCTAssertTrue(samePath(granted.url, stuff))
        XCTAssertEqual(granted.reaskURL, granted.url, "a re-ask for a folder that still resolves opens that folder")
    }

    func testARowOnlyClaimsAFolderThatIsPlausiblyThatPlace() throws {
        let settings = ScanSettings(defaults: defaults)
        let downloads = try folder("Downloads")
        let taxes = try folder("Taxes")
        settings.saveBookmark(for: downloads, kind: .downloads)
        settings.saveBookmark(for: taxes, kind: .downloads)
        let places = settings.places()
        let recorded = try XCTUnwrap(places.first { $0.kind == .downloads })
        XCTAssertEqual(recorded.name, "Downloads", "a folder named Downloads may stand for the Downloads row")
        XCTAssertEqual(recorded.status, .allowed)
        let other = try XCTUnwrap(places.first { $0.kind == .custom })
        XCTAssertEqual(other.name, "Taxes", "a folder that is not Downloads is another folder, whatever row was tapped")
        XCTAssertEqual(places.filter { $0.kind == .downloads }.count, 1)
    }

    func testTheKnownLocationOfAnOfferedPlaceIsRecognisedWithoutARow() {
        for kind in PlaceKind.offered where kind.isFolder {
            guard let url = kind.startingURL else { continue }
            XCTAssertEqual(PlaceKind.infer(from: url), kind, "\(kind) at its own location")
            XCTAssertEqual(PlaceKind.infer(from: url, intended: .custom), kind, "the location wins over the row")
        }
        XCTAssertEqual(PlaceKind.infer(from: root), .custom, "an unknown folder with no row is another folder")
        XCTAssertEqual(PlaceKind.infer(from: root, intended: .photos), .custom, "Photos is never a folder kind")
    }

    func testAllowingAnOfferedPlaceAgainReplacesItsGrant() throws {
        let settings = ScanSettings(defaults: defaults)
        let first = try folder("Downloads", under: try folder("one", files: []))
        let second = try folder("Downloads", under: try folder("two", files: []))
        settings.saveBookmark(for: first, kind: .downloads)
        settings.saveBookmark(for: second, kind: .downloads)
        let places = settings.places().filter { $0.kind == .downloads }
        XCTAssertEqual(places.count, 1, "an offered place holds one grant")
        XCTAssertTrue(samePath(places.first?.url, second))
        XCTAssertEqual(settings.resolveBookmarks().map { $0.standardizedFileURL.path },
                       [second.standardizedFileURL.path], "the replaced grant is gone from the scan roots too")
    }

    // MARK: - Losing access

    func testADeletedFolderReadsAsMissingAndStaysNamedInTheList() throws {
        let settings = ScanSettings(defaults: defaults)
        let gone = try folder("Downloads", under: try folder("was-here", files: []))
        settings.saveBookmark(for: gone, kind: .downloads)
        try FileManager.default.removeItem(at: gone)

        let missing = try XCTUnwrap(row(.downloads, in: settings))
        XCTAssertEqual(missing.status, .folderMissing)
        XCTAssertNil(missing.url)
        XCTAssertEqual(missing.name, "Downloads", "the name from grant time is what the list can still say")
        XCTAssertEqual(missing.reaskURL, PlaceKind.downloads.startingURL,
                       "a re-ask for a missing folder opens the place's usual location")
        XCTAssertTrue(missing.status.needsAttention)
        XCTAssertEqual(settings.resolveBookmarks(), [], "a missing folder is never handed to the scanner")
        XCTAssertEqual(row(.downloads, in: settings)?.status, .folderMissing, "and it is kept, not dropped")
    }

    func testAFolderThatRefusesReadsReadsAsAccessLost() throws {
        let settings = ScanSettings(defaults: defaults)
        let locked = try folder("Locked")
        settings.saveBookmark(for: locked, kind: .onMyDevice)
        try lock(locked)

        let lost = try XCTUnwrap(row(.onMyDevice, in: settings))
        XCTAssertEqual(lost.status, .accessLost, "the folder is there but cannot be read: the grant is gone")
        XCTAssertTrue(samePath(lost.url, locked), "the folder is still known, so a re-ask can open it")
        XCTAssertTrue(lost.status.needsAttention)

        let cheap = try XCTUnwrap(row(.onMyDevice, in: settings, probe: false))
        XCTAssertEqual(cheap.status, .allowed, "without a probe a grant that resolves counts as allowed")

        unlock(locked)
        XCTAssertEqual(row(.onMyDevice, in: settings)?.status, .allowed, "access restored, no re-grant needed")
    }

    func testAnEntitledPlaceIsJudgedByReadingIt() throws {
        // macOS Downloads: no bookmark, the grant lives in System Settings. The model is
        // shared, so the iOS bundle exercises it on a temp folder too.
        let settings = ScanSettings(defaults: defaults)
        let downloads = try folder("Downloads")
        settings.saveEntitledPlace(.downloads, at: downloads)
        XCTAssertEqual(row(.downloads, in: settings)?.status, .allowed)
        XCTAssertEqual(settings.resolveBookmarks().map { $0.standardizedFileURL.path },
                       [downloads.standardizedFileURL.path])

        try lock(downloads)
        XCTAssertEqual(row(.downloads, in: settings)?.status, .accessLost, "turned off in System Settings")
        unlock(downloads)

        try FileManager.default.removeItem(at: downloads)
        XCTAssertEqual(row(.downloads, in: settings)?.status, .folderMissing)
    }

    func testNoSuchFileIsToldApartFromNoPermission() {
        XCTAssertTrue(PlaceStatusEngine.isNoSuchFile(CocoaError(.fileReadNoSuchFile)))
        XCTAssertTrue(PlaceStatusEngine.isNoSuchFile(CocoaError(.fileNoSuchFile)))
        XCTAssertTrue(PlaceStatusEngine.isNoSuchFile(POSIXError(.ENOENT)))
        XCTAssertFalse(PlaceStatusEngine.isNoSuchFile(CocoaError(.fileReadNoPermission)))
        XCTAssertFalse(PlaceStatusEngine.isNoSuchFile(POSIXError(.EPERM)))
        let wrapped = CocoaError(.fileReadUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOENT)])
        XCTAssertTrue(PlaceStatusEngine.isNoSuchFile(wrapped), "the POSIX cause under Cocoa's wrapper decides")
    }

    // MARK: - Forgetting

    func testAMissingPlaceCanStillBeForgotten() throws {
        let settings = ScanSettings(defaults: defaults)
        let gone = try folder("Gone")
        settings.saveBookmark(for: gone)   // no row: another folder
        try FileManager.default.removeItem(at: gone)
        let missing = try XCTUnwrap(settings.places().first { $0.kind == .custom })
        XCTAssertEqual(missing.status, .folderMissing)
        XCTAssertTrue(missing.id.hasPrefix("custom:Gone:"), "identified by its own grant, not by a URL it no longer has")

        settings.forgetPlace(missing)
        XCTAssertFalse(settings.places().contains { $0.kind == .custom })
        XCTAssertNil(defaults.object(forKey: ScanSettings.Keys.scanPlaces), "the last grant removed clears the key")
    }

    func testAllowingAMissingFolderAgainReplacesItsDeadGrant() throws {
        let settings = ScanSettings(defaults: defaults)
        let old = try folder("old", files: [])
        settings.saveBookmark(for: try folder("Taxes", under: old))   // another folder
        try FileManager.default.removeItem(at: old)
        XCTAssertEqual(settings.places().first { $0.kind == .custom }?.status, .folderMissing)

        let moved = try folder("Taxes", under: try folder("new", files: []))
        settings.saveBookmark(for: moved)
        let rows = settings.places().filter { $0.kind == .custom }
        XCTAssertEqual(rows.map { $0.name }, ["Taxes"], "one row, not a missing one beside an allowed one")
        XCTAssertEqual(rows.first?.status, .allowed)
        XCTAssertTrue(samePath(rows.first?.url, moved))
    }

    func testAPlaceAtItsKnownLocationIsNamedAsTheUserKnowsIt() {
        XCTAssertEqual(ScanViewModel.folderName(for: [PlaceKind.cloudDocs]), "iCloud Drive",
                       "not the folder's own name, com~apple~CloudDocs")
        let taxes = URL(fileURLWithPath: "/tmp/Taxes", isDirectory: true)
        XCTAssertEqual(ScanViewModel.folderName(for: [taxes]), "Taxes")
        XCTAssertEqual(ScanViewModel.folderName(for: [PlaceKind.cloudDocs, taxes]), "iCloud Drive and Taxes")
    }

    func testForgettingAnOfferedPlaceRemovesItsGrantOnly() throws {
        let settings = ScanSettings(defaults: defaults)
        settings.saveBookmark(for: try folder("Downloads"), kind: .downloads)
        settings.saveBookmark(for: try folder("Other"))
        let downloads = try XCTUnwrap(row(.downloads, in: settings))
        settings.forgetPlace(downloads)
        XCTAssertEqual(row(.downloads, in: settings)?.status, .notSetUp)
        XCTAssertEqual(settings.places().first { $0.kind == .custom }?.name, "Other")
    }

    // MARK: - Settings and migration

    func testRememberOffReadsEveryFolderAsNotSetUp() throws {
        let settings = ScanSettings(defaults: defaults)
        settings.saveBookmark(for: try folder("Downloads"), kind: .downloads)
        settings.rememberLastFolder = false
        XCTAssertTrue(settings.places().allSatisfy { $0.status == .notSetUp || $0.kind == .appFolder },
                      "every REMEMBERED folder reads as not set up; the app's own folder "
                      + "is not a remembered grant and stays covered")
        XCTAssertEqual(settings.resolveBookmarks(), [])
        settings.rememberLastFolder = true
        XCTAssertEqual(row(.downloads, in: settings)?.status, .allowed, "the grants were kept, only hidden")
    }

    func testTheOldBookmarkListBecomesPlacesOnce() throws {
        let a = try folder("A")
        let downloads = try folder("Downloads")
        let legacy = try [a, downloads].map {
            try $0.bookmarkData(options: Self.creationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        defaults.set(legacy, forKey: ScanSettings.Keys.folderBookmarks)

        let settings = ScanSettings(defaults: defaults)
        let places = settings.places()
        XCTAssertEqual(places.filter { $0.kind == .custom }.map { $0.name }, ["A", "Downloads"],
                       "old grants carried no row: both are other folders, and a folder merely named Downloads is not assumed to be the Downloads place")
        XCTAssertEqual(places.first { $0.kind == .downloads }?.status, .notSetUp)
        XCTAssertTrue(places.filter { $0.kind == .custom }.allSatisfy { $0.status == .allowed })
        XCTAssertNil(defaults.object(forKey: ScanSettings.Keys.folderBookmarks), "the old key is consumed")
        XCTAssertNotNil(defaults.data(forKey: ScanSettings.Keys.scanPlaces))
        XCTAssertEqual(settings.resolveBookmarks().map { $0.lastPathComponent }, ["A", "Downloads"],
                       "the scan roots are unchanged by the migration")
    }

    func testPlaceRecordsRoundTripThroughJSON() throws {
        let records = [
            PlaceRecord(kind: .downloads, grant: .bookmark(Data([1, 2, 3])), name: "Downloads",
                        addedAt: Date(timeIntervalSince1970: 1)),
            PlaceRecord(kind: .downloads, grant: .entitledPath("/Users/me/Downloads"), name: "Downloads",
                        addedAt: Date(timeIntervalSince1970: 2)),
            PlaceRecord(kind: .custom, grant: .bookmark(Data()), name: "Taxes",
                        addedAt: Date(timeIntervalSince1970: 3)),
        ]
        let data = try JSONEncoder().encode(records)
        XCTAssertEqual(try JSONDecoder().decode([PlaceRecord].self, from: data), records)
    }

    private static var creationOptions: URL.BookmarkCreationOptions {
        #if os(macOS)
        return [.withSecurityScope]
        #else
        return [.minimalBookmark]
        #endif
    }
}
