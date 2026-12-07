// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// The rules the Places screens follow (issue #78, part 2), proven without a view.
///
/// Every row offers exactly one button, and which one follows from the status the engine
/// reports; "Allow everything" asks for Photos first and then walks every folder that is
/// not allowed; Home's banner says what happened to a place in plain words; a device scan
/// leaves out a place it cannot read and names it, rather than failing the whole folder
/// walk; and the first-launch screen is offered once, never over a screen a launch asked
/// for. Places are built directly here (the status engine is PlacesTests' subject), so
/// this suite needs no file system and runs in the Mac bundle too.
final class PlacesFlowTests: XCTestCase {

    private let home = URL(fileURLWithPath: "/tmp/places-flow", isDirectory: true)

    /// A place as `ScanSettings.places()` reports it: a grant that still resolves (allowed,
    /// access lost) has a URL; one never set up, or whose folder is missing, has none.
    private func place(_ kind: PlaceKind, _ status: PlaceStatus,
                       name: String? = nil, at path: String? = nil) -> ScanPlace {
        let title = name ?? kind.title
        let resolves = status == .allowed || status == .accessLost
        let url = resolves
            ? URL(fileURLWithPath: path ?? home.appendingPathComponent(title).path, isDirectory: true)
            : nil
        return ScanPlace(kind: kind, url: url, name: title, status: status,
                         addedAt: status == .notSetUp ? nil : Date(timeIntervalSince1970: 1_000))
    }

    // MARK: - The app's own folder

    func testTheAppsOwnFolderRowOffersNothingToDoAndRaisesNoBanner() {
        let own = place(.appFolder, .allowed)
        XCTAssertFalse(PlacesFlow.canRemove(own), "no grant to remove")
        XCTAssertNil(PlacesFlow.attentionMessage(for: place(.appFolder, .accessLost)),
                     "no Allow again could fix the app's own container")
        let steps = PlacesFlow.allowEverythingSteps(photos: nil,
                                                    places: [place(.appFolder, .accessLost)],
                                                    canKeepFolders: true)
        XCTAssertTrue(steps.isEmpty, "Allow everything never walks the app's own folder")
    }

    // MARK: - First launch

    func testTheFirstLaunchScreenIsOfferedOnceAndNeverOverAScreenTheLaunchAskedFor() {
        XCTAssertTrue(PlacesFlow.shouldOfferSetup(alreadyShown: false, forced: false, suppressed: false),
                      "a first-time user is asked where to look")
        XCTAssertFalse(PlacesFlow.shouldOfferSetup(alreadyShown: true, forced: false, suppressed: false),
                       "once shown, never again by itself")
        XCTAssertFalse(PlacesFlow.shouldOfferSetup(alreadyShown: false, forced: false, suppressed: true),
                       "a launch that asked for another screen lands on it")
        XCTAssertTrue(PlacesFlow.shouldOfferSetup(alreadyShown: true, forced: true, suppressed: true),
                      "the UI-test hook reaches the screen whatever else is true")
    }

    func testTheShownFlagIsKeptInUserDefaults() throws {
        let suite = "places-flow-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(PlacesFlow.shouldOfferSetup(defaults: defaults, forced: false, suppressed: false))
        PlacesFlow.markSetupShown(defaults: defaults)
        XCTAssertTrue(defaults.bool(forKey: PlacesFlow.setupShownKey))
        XCTAssertFalse(PlacesFlow.shouldOfferSetup(defaults: defaults, forced: false, suppressed: false))
    }

    // MARK: - Rows

    func testEachRowOffersTheOneButtonItsStatusNeeds() {
        XCTAssertEqual(PlacesFlow.actionTitle(for: .notSetUp), "Allow")
        XCTAssertEqual(PlacesFlow.actionTitle(for: .accessLost), "Allow again")
        XCTAssertEqual(PlacesFlow.actionTitle(for: .folderMissing), "Allow again")
        XCTAssertNil(PlacesFlow.actionTitle(for: .allowed), "an allowed row needs no button")

        XCTAssertEqual(PlacesFlow.photosActionTitle(.notAsked), "Allow")
        XCTAssertEqual(PlacesFlow.photosActionTitle(.denied), "Open Settings",
                       "iOS does not ask twice, so a refused permission is changed in Settings")
        XCTAssertNil(PlacesFlow.photosActionTitle(.allowed))
        XCTAssertEqual(PlacesFlow.photosStatusLabel(.allowed), "Allowed")
        XCTAssertEqual(PlacesFlow.photosStatusLabel(.notAsked), "Not set up")
        XCTAssertEqual(PlacesFlow.photosStatusLabel(.denied), "Not allowed")
    }

    func testRemoveIsOfferedOnlyWhereAGrantExists() {
        XCTAssertTrue(PlacesFlow.canRemove(place(.downloads, .allowed)))
        XCTAssertTrue(PlacesFlow.canRemove(place(.downloads, .accessLost)))
        XCTAssertTrue(PlacesFlow.canRemove(place(.downloads, .folderMissing)),
                      "a dead grant can still be removed, though it has no URL")
        XCTAssertFalse(PlacesFlow.canRemove(place(.downloads, .notSetUp)))
    }

    func testRowsAreTitledByThePlaceAndAnotherFolderByItsOwnName() {
        let cloud = place(.iCloudDrive, .allowed, name: "com~apple~CloudDocs")
        XCTAssertEqual(PlacesFlow.title(of: cloud), "iCloud Drive",
                       "never the folder name iOS gives the iCloud Drive root")
        let taxes = place(.custom, .allowed, name: "Taxes")
        XCTAssertEqual(PlacesFlow.title(of: taxes), "Taxes")
        XCTAssertEqual(PlacesFlow.detail(of: taxes), "A folder you chose")
        XCTAssertEqual(PlacesFlow.detail(of: place(.downloads, .notSetUp)), PlaceKind.downloads.detail)
    }

    func testOnMyDeviceNamesTheOpenedFolderButNeverTheProviderRoot() {
        XCTAssertEqual(PlacesFlow.detail(of: place(.onMyDevice, .allowed, name: "Stuff")), "Stuff")
        XCTAssertEqual(PlacesFlow.detail(of: place(.onMyDevice, .folderMissing, name: "Stuff")), "Stuff",
                       "a missing folder is still named, so the user knows which one went")
        XCTAssertEqual(PlacesFlow.detail(of: place(.onMyDevice, .allowed, name: PlacesFlow.fileProviderRootName)),
                       PlacesFlow.onMyDeviceDetail)
        XCTAssertEqual(PlacesFlow.detail(of: place(.onMyDevice, .notSetUp)), PlacesFlow.onMyDeviceDetail)
        XCTAssertTrue(PlacesFlow.onMyDeviceDetail.hasSuffix(PlaceKind.deviceWord),
                      "the device word keeps Apple's capitalisation")
    }

    func testTheHintFollowsTheRowWhoseAllowWasPressed() {
        XCTAssertEqual(PlacesFlow.hint(focus: nil), PlacesFlow.generalHint)
        XCTAssertEqual(PlacesFlow.hint(focus: .downloads), PlaceKind.downloads.hint)
        XCTAssertEqual(PlacesFlow.hint(focus: .custom), PlaceKind.custom.hint)
    }

    // MARK: - Allow everything

    func testAllowEverythingAsksForPhotosFirstThenEveryFolderNotAllowedInListOrder() {
        let places = [place(.downloads, .notSetUp), place(.iCloudDrive, .allowed),
                      place(.onMyDevice, .accessLost), place(.custom, .folderMissing, name: "Taxes")]
        let steps = PlacesFlow.allowEverythingSteps(photos: .notAsked, places: places, canKeepFolders: true)
        XCTAssertEqual(steps, [.photos, .folder(places[0]), .folder(places[2]), .folder(places[3])],
                       "the allowed row is skipped; lost and missing rows are re-asked")
    }

    func testAllowEverythingLeavesOutWhatItCannotAsk() {
        let downloads = place(.downloads, .notSetUp)
        XCTAssertEqual(PlacesFlow.allowEverythingSteps(photos: .denied, places: [downloads], canKeepFolders: true),
                       [.folder(downloads)], "a refused Photos permission is fixed in Settings, not by a prompt")
        XCTAssertEqual(PlacesFlow.allowEverythingSteps(photos: .notAsked, places: [downloads], canKeepFolders: false),
                       [.photos], "no folder prompt while Ferret Scan may not keep the folder")
        XCTAssertEqual(PlacesFlow.allowEverythingSteps(photos: .allowed, places: [place(.downloads, .allowed)],
                                                       canKeepFolders: true),
                       [], "nothing left to ask")
        XCTAssertEqual(PlacesFlow.allowEverythingSteps(photos: nil, places: [downloads], canKeepFolders: true),
                       [.folder(downloads)], "no Photos step on a platform without a Photos row")
    }

    // MARK: - Home banner

    func testTheBannerSaysWhatHappenedToThePlace() {
        XCTAssertEqual(PlacesFlow.attentionMessage(for: place(.downloads, .accessLost)),
                       "Ferret Scan lost access to Downloads")
        XCTAssertEqual(PlacesFlow.attentionMessage(for: place(.downloads, .folderMissing)),
                       "The Downloads folder is missing")
        XCTAssertEqual(PlacesFlow.attentionMessage(for: place(.custom, .folderMissing, name: "Taxes")),
                       "The Taxes folder is missing")
        XCTAssertNil(PlacesFlow.attentionMessage(for: place(.downloads, .allowed)))
        XCTAssertNil(PlacesFlow.attentionMessage(for: place(.downloads, .notSetUp)),
                     "a place that was never allowed was not lost")
    }

    func testTheBannerListsPhotosFirstWithTheFixEachNeeds() {
        let lost = place(.downloads, .accessLost)
        let items = PlacesFlow.attention(photos: .denied, places: [place(.iCloudDrive, .allowed), lost])
        XCTAssertEqual(items.map { $0.id }, ["photos", lost.id])
        XCTAssertEqual(items.first?.fix, .openSettings)
        XCTAssertEqual(items.first?.buttonTitle, "Open Settings")
        XCTAssertEqual(items.last?.fix, .allowAgain(lost))
        XCTAssertEqual(items.last?.buttonTitle, "Allow again")
        XCTAssertTrue(PlacesFlow.attention(photos: .notAsked, places: [place(.downloads, .notSetUp)]).isEmpty,
                      "nothing was lost, so there is no banner")
    }

    // MARK: - Places card

    func testTheCardCountsAllowedFoldersAndPhotos() {
        let places = [place(.downloads, .allowed), place(.iCloudDrive, .allowed), place(.onMyDevice, .accessLost)]
        XCTAssertEqual(PlacesFlow.allowedCount(photos: .allowed, places: places), 3,
                       "a place that needs attention is not being scanned, so it is not counted")
        XCTAssertEqual(PlacesFlow.allowedCount(photos: .denied, places: places), 2)
        XCTAssertEqual(PlacesFlow.cardTitle(allowedCount: 3), "Scanning 3 places")
        XCTAssertEqual(PlacesFlow.cardTitle(allowedCount: 1), "Scanning 1 place")
        XCTAssertEqual(PlacesFlow.cardTitle(allowedCount: 0), "No places allowed yet")

        XCTAssertEqual(PlacesFlow.allowedNames(photos: .allowed, photoLimit: 200, places: places),
                       "Your 200 most recent photos, Downloads and iCloud Drive",
                       "the photo bound is part of the claim")
        XCTAssertEqual(PlacesFlow.allowedNames(photos: .allowed, photoLimit: nil, places: []), "All your photos")
        XCTAssertEqual(PlacesFlow.allowedNames(photos: .denied, photoLimit: 200, places: [places[0]]), "Downloads")
        XCTAssertNil(PlacesFlow.allowedNames(photos: .notAsked, photoLimit: 200, places: [place(.downloads, .notSetUp)]))
    }

    func testNamesAreJoinedTheWayASentenceJoinsThem() {
        XCTAssertEqual(PlacesFlow.joined([]), "")
        XCTAssertEqual(PlacesFlow.joined(["A"]), "A")
        XCTAssertEqual(PlacesFlow.joined(["A", "B"]), "A and B")
        XCTAssertEqual(PlacesFlow.joined(["A", "B", "C"]), "A, B and C")
    }

    // MARK: - Device scan

    func testAPlaceThatNeedsAttentionIsNotASource() {
        XCTAssertFalse(PlacesFlow.hasAnySource(photosAllowed: false,
                                               places: [place(.downloads, .accessLost),
                                                        place(.iCloudDrive, .folderMissing),
                                                        place(.onMyDevice, .notSetUp)]),
                       "Scan My Device must open the places screen, not start a scan that reads nothing")
        XCTAssertTrue(PlacesFlow.hasAnySource(photosAllowed: false, places: [place(.downloads, .allowed)]))
        XCTAssertTrue(PlacesFlow.hasAnySource(photosAllowed: true, places: []))
    }

    func testTheScanLeavesOutAFolderWhoseAccessWasLost() {
        let a = home.appendingPathComponent("A", isDirectory: true)
        let b = home.appendingPathComponent("B", isDirectory: true)
        let c = home.appendingPathComponent("C", isDirectory: true)
        let places = [place(.custom, .allowed, name: "A", at: a.path),
                      place(.custom, .accessLost, name: "B", at: b.path),
                      place(.custom, .allowed, name: "C", at: c.path)]
        XCTAssertEqual(PlacesFlow.scanRoots([a, b, c], places: places).map { $0.lastPathComponent }, ["A", "C"],
                       "the folder that refuses reads is reported, not walked")
        XCTAssertEqual(PlacesFlow.scanRoots([a, c], places: places).count, 2)
    }

    func testTheProgressLineNamesPlacesNotFolders() {
        let root = home.appendingPathComponent("com~apple~CloudDocs", isDirectory: true)
        let cloud = place(.iCloudDrive, .allowed, name: "com~apple~CloudDocs", at: root.path)
        XCTAssertEqual(PlacesFlow.scanningName(roots: [root], places: [cloud]), "iCloud Drive")
        let taxes = home.appendingPathComponent("Taxes", isDirectory: true)
        XCTAssertEqual(PlacesFlow.scanningName(roots: [root, taxes], places: [cloud]), "iCloud Drive and Taxes",
                       "a root no place names falls back to its folder's name")
        let notes = home.appendingPathComponent("Notes", isDirectory: true)
        XCTAssertEqual(PlacesFlow.scanningName(roots: [root, taxes, notes], places: [cloud]),
                       "iCloud Drive and 2 more places")
        // The scan details screen lists every one of them, by the same names.
        XCTAssertEqual(PlacesFlow.scanningNames(roots: [root, taxes, notes], places: [cloud]),
                       ["iCloud Drive", "Taxes", "Notes"])
        XCTAssertEqual(PlacesFlow.scanningNames(roots: [], places: [cloud]), [])
    }

    func testASkippedPlaceIsNamedWithItsReason() throws {
        let entry = try XCTUnwrap(PlacesFlow.skippedEntry(for: place(.downloads, .accessLost)))
        XCTAssertEqual(entry.name, "Downloads")
        XCTAssertEqual(entry.reason, "Access lost. Tap Allow again on Home to scan it.")
        XCTAssertTrue(PlacesFlow.isPlaceEntry(entry))
        let missing = try XCTUnwrap(PlacesFlow.skippedEntry(for: place(.iCloudDrive, .folderMissing)))
        XCTAssertEqual(missing.reason, "Folder missing. Tap Allow again on Home to scan it.")
        XCTAssertNil(PlacesFlow.skippedEntry(for: place(.downloads, .allowed)))
        XCTAssertNil(PlacesFlow.skippedEntry(for: place(.downloads, .notSetUp)),
                     "a place that was never allowed was not skipped")
        let file = SkippedFile(path: "/tmp/a.zip", name: "a.zip", ext: ".zip", size: 1,
                               sizeHuman: "1 B", reason: "Unsupported")
        XCTAssertFalse(PlacesFlow.isPlaceEntry(file), "a real file's entry is never mistaken for a place")
    }

    func testTheQuickActionNamesWhatItReopens() {
        XCTAssertNil(PlacesFlow.rescanShortcutTitle(allowedFolders: 0))
        XCTAssertEqual(PlacesFlow.rescanShortcutTitle(allowedFolders: 1), "Scan Last Folder")
        XCTAssertEqual(PlacesFlow.rescanShortcutTitle(allowedFolders: 2), "Scan My Places")
    }
}
