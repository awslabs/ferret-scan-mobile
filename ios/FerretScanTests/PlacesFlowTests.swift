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
        XCTAssertEqual(PlacesFlow.hint(focus: nil, foldersToAllow: true), PlacesFlow.generalHint)
        XCTAssertEqual(PlacesFlow.hint(focus: .downloads, foldersToAllow: true), PlaceKind.downloads.hint)
        XCTAssertEqual(PlacesFlow.hint(focus: .custom, foldersToAllow: true), PlaceKind.custom.hint)
    }

    /// The line says what Allow does. Under a list where every folder was allowed it
    /// explained a button the screen did not have.
    func testThereIsNoHintWhileNoFolderRowOffersAllow() {
        XCTAssertNil(PlacesFlow.hint(focus: nil, foldersToAllow: false))
        XCTAssertNil(PlacesFlow.hint(focus: .iCloudDrive, foldersToAllow: false),
                     "the row whose Allow was pressed is allowed now")
    }

    /// The Photos line says where iOS keeps that permission, and an allowed Photos row
    /// has no button that would. It is not about a folder's Allow, so it stays.
    func testThePhotosLineStaysAfterItsAllowWhateverTheFolderRowsOffer() {
        XCTAssertEqual(PlacesFlow.hint(focus: .photos, foldersToAllow: false), PlaceKind.photos.hint)
        XCTAssertEqual(PlacesFlow.hint(focus: .photos, foldersToAllow: true), PlaceKind.photos.hint)
    }

    // MARK: - A row with nothing to add

    /// On My iPhone allowed as the whole place: its top folder, which iOS names "File
    /// Provider Storage".
    private var wholeDevice: ScanPlace {
        place(.onMyDevice, .allowed, name: PlacesFlow.fileProviderRootName)
    }

    private let bothHomes: [PlaceKind] = [.iCloudDrive, .onMyDevice]

    private func covered(_ downloads: ScanPlace, with others: [ScanPlace],
                         homes: [PlaceKind] = [.iCloudDrive, .onMyDevice],
                         recursive: Bool = true) -> Bool {
        PlacesFlow.isCoveredDownloads(downloads, in: others + [downloads], homes: homes, recursive: recursive)
    }

    /// Found on an iPhone with iCloud Drive and On My iPhone both allowed: Downloads read
    /// "Not set up" with an Allow button, as if its files were not scanned, and it alone
    /// kept "Allow everything" on the screen. The folder is inside one of the two, so a
    /// scan was reading it already.
    func testDownloadsHasNothingToAddOnceEveryPlaceItCanBeInIsAllowed() {
        let downloads = place(.downloads, .notSetUp)
        XCTAssertTrue(covered(downloads, with: [place(.iCloudDrive, .allowed), wholeDevice]))
        XCTAssertTrue(covered(downloads, with: [wholeDevice], homes: [.onMyDevice]),
                      "signed out of iCloud, the folder can only be on the device")
    }

    func testDownloadsKeepsItsRowWhileAScanMightNotReadIt() {
        let downloads = place(.downloads, .notSetUp)
        let cloud = place(.iCloudDrive, .allowed)
        XCTAssertFalse(covered(downloads, with: [cloud]), "Safari may be saving to On My iPhone")
        XCTAssertFalse(covered(downloads, with: [wholeDevice]), "Safari may be saving to iCloud Drive")
        XCTAssertFalse(covered(downloads, with: [cloud, place(.onMyDevice, .notSetUp)]))
        XCTAssertFalse(covered(downloads, with: [cloud, place(.onMyDevice, .allowed, name: "Stuff")]),
                       "a folder opened under On My iPhone is not the whole place")
        XCTAssertFalse(covered(downloads, with: [place(.iCloudDrive, .accessLost), wholeDevice]),
                       "a place the scan cannot read covers nothing")
        XCTAssertFalse(covered(downloads, with: [place(.iCloudDrive, .folderMissing), wholeDevice]))
        XCTAssertFalse(covered(downloads, with: [cloud, wholeDevice], recursive: false),
                       "without subfolders a scan reads only the files at the top of each place")
        XCTAssertFalse(covered(downloads, with: [cloud, wholeDevice], homes: []),
                       "the Mac's Downloads folder is in none of its other places")
    }

    func testOnlyADownloadsRowThatWasNeverSetUpIsLeftOut() {
        let cloud = place(.iCloudDrive, .allowed)
        for status in [PlaceStatus.allowed, .accessLost, .folderMissing] {
            XCTAssertFalse(covered(place(.downloads, status), with: [cloud, wholeDevice]),
                           "\(status.label): a folder the user allowed keeps its row and its Remove")
        }
        // No other row is left out, set up or not: the rule knows where the Downloads
        // folder can be, and nothing about where another folder is.
        for other in [place(.desktop, .notSetUp), place(.documents, .notSetUp),
                      place(.custom, .folderMissing, name: "Taxes"), place(.appFolder, .allowed), cloud] {
            XCTAssertFalse(PlacesFlow.isCoveredDownloads(other, in: [cloud, wholeDevice, other],
                                                         homes: bothHomes, recursive: true),
                           "\(other.name) is not the Downloads row")
        }
    }

    func testOnMyDeviceIsTheWholePlaceOnlyAtItsTopFolder() {
        XCTAssertTrue(PlacesFlow.isWholePlace(wholeDevice))
        XCTAssertFalse(PlacesFlow.isWholePlace(place(.onMyDevice, .allowed, name: "Stuff")))
        XCTAssertFalse(PlacesFlow.isWholePlace(place(.onMyDevice, .folderMissing,
                                                     name: PlacesFlow.fileProviderRootName)),
                       "a grant that no longer resolves names no folder")
        XCTAssertTrue(PlacesFlow.isWholePlace(place(.iCloudDrive, .allowed, name: "com~apple~CloudDocs")),
                      "iCloud Drive is recorded only for its own top folder")
    }

    func testTheListLeavesOutThatRowAndNoOther() {
        let cloud = place(.iCloudDrive, .allowed)
        let downloads = place(.downloads, .notSetUp)
        let taxes = place(.custom, .allowed, name: "Taxes")
        let all = [cloud, wholeDevice, downloads, taxes]
        XCTAssertEqual(PlacesFlow.listed(all, downloadsHomes: bothHomes, recursive: true),
                       [cloud, wholeDevice, taxes])
        XCTAssertEqual(PlacesFlow.listed(all, downloadsHomes: bothHomes, recursive: false), all,
                       "the row is back once subfolders are switched off")
        let oneHome = [cloud, place(.onMyDevice, .notSetUp), downloads]
        XCTAssertEqual(PlacesFlow.listed(oneHome, downloadsHomes: bothHomes, recursive: true), oneHome)
    }

    /// "Allow everything" walks the rows the list shows, so a Downloads folder with no
    /// row is not asked for, and once nothing else is left the button goes too.
    func testAllowEverythingAsksOnlyForRowsTheListShows() {
        let downloads = place(.downloads, .notSetUp)
        let done = PlacesFlow.listed([place(.iCloudDrive, .allowed), wholeDevice, downloads],
                                     downloadsHomes: bothHomes, recursive: true)
        XCTAssertEqual(PlacesFlow.allowEverythingSteps(photos: .allowed, places: done, canKeepFolders: true), [])

        // A new phone: nothing is allowed, so every row is listed and asked for.
        let fresh = [place(.iCloudDrive, .notSetUp), place(.onMyDevice, .notSetUp), downloads]
        let steps = PlacesFlow.allowEverythingSteps(
            photos: .notAsked,
            places: PlacesFlow.listed(fresh, downloadsHomes: bothHomes, recursive: true),
            canKeepFolders: true)
        XCTAssertEqual(steps, [.photos, .folder(fresh[0]), .folder(fresh[1]), .folder(downloads)])
    }

    /// The walk asks in the list's order, and stops asking for Downloads once the two
    /// places it can be in were allowed on the way. Asked first, Downloads was allowed
    /// by itself and then listed beside the place it is in.
    func testDownloadsIsOfferedAfterThePlacesItCanBeIn() throws {
        let order = PlaceKind.offered
        let downloads = try XCTUnwrap(order.firstIndex(of: .downloads))
        for home in PlacesFlow.downloadsHomes(iCloudAvailable: true) {
            XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: home)), downloads, "\(home.title)")
        }
    }

    func testThePlacesDownloadsCanBeInFollowThePlatformAndICloud() {
        #if os(macOS)
        XCTAssertEqual(PlacesFlow.downloadsHomes(iCloudAvailable: true), [],
                       "the Mac's Downloads folder is a place of its own")
        XCTAssertEqual(PlacesFlow.downloadsHomes(iCloudAvailable: false), [])
        #else
        XCTAssertEqual(PlacesFlow.downloadsHomes(iCloudAvailable: true), [.iCloudDrive, .onMyDevice])
        XCTAssertEqual(PlacesFlow.downloadsHomes(iCloudAvailable: false), [.onMyDevice],
                       "iCloud Drive cannot hold it while no iCloud account is signed in")
        #endif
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
