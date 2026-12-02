// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// The Mac half of Places (issue #78): which button each row of Settings ▸ Places shows
/// for each status, what the main window's Places header and banners say, and that launch
/// restores EVERY allowed place rather than the most recent one.
///
/// The rules are pure functions over `ScanPlace` values, so most of this needs no folder
/// at all. The restore test uses temp folders only. Nothing here reads a real home
/// folder: a read of ~/Downloads under the Downloads entitlement raises macOS's own
/// question, which nobody on a CI runner can answer.
@MainActor
final class MacPlacesTests: XCTestCase {

    private let somewhere = URL(fileURLWithPath: "/tmp/ferret-places-test", isDirectory: true)

    // Row composition must not depend on whether this Mac is signed into iCloud.
    override func setUp() { PlaceAvailability.overrideForTesting = true }
    override func tearDown() { PlaceAvailability.overrideForTesting = nil }

    /// A place as `ScanSettings.places()` would report it. A grant that resolves (allowed,
    /// access lost) has a URL; a place never set up or whose folder is gone has none.
    private func place(_ kind: PlaceKind, _ status: PlaceStatus,
                       name: String? = nil, url: URL? = nil) -> ScanPlace {
        let resolves = status == .allowed || status == .accessLost
        return ScanPlace(kind: kind,
                         url: url ?? (resolves ? somewhere.appendingPathComponent(kind.rawValue) : nil),
                         name: name ?? kind.title,
                         status: status,
                         addedAt: status == .notSetUp ? nil : Date(timeIntervalSince1970: 1_000))
    }

    // MARK: - Downloads: the macOS permission

    func testDownloadsNeverSetUpAsksMacOS() {
        let row = MacPlaces.row(for: place(.downloads, .notSetUp))
        XCTAssertEqual(row.action, .askMacOS)
        XCTAssertEqual(row.action?.title, "Allow")
        XCTAssertEqual(row.chip, "Not set up")
        XCTAssertFalse(row.needsAttention)
        XCTAssertFalse(row.canRemove, "nothing was granted, so there is nothing to remove")
        XCTAssertEqual(row.hint, PlaceKind.downloads.hint, "the tooltip says macOS is about to ask")
    }

    func testARefusalPointsToSystemSettingsWithoutClaimingAccessWasLost() {
        // The person clicked Don't Allow. Nothing is recorded, so places() still says
        // "not set up"; the row must not offer Allow again, because macOS will not ask twice.
        let row = MacPlaces.row(for: place(.downloads, .notSetUp), downloadsAnswer: .refused)
        XCTAssertEqual(row.action, .openSystemSettings)
        XCTAssertEqual(row.action?.title, "Open System Settings")
        XCTAssertEqual(row.chip, "Turned off in System Settings")
        XCTAssertTrue(row.needsAttention)
        XCTAssertFalse(row.canRemove)
        XCTAssertEqual(MacPlaces.summary(of: [place(.downloads, .notSetUp)]).attention, [],
                       "a refusal is not lost access: the main window shows no banner for it")
    }

    func testDownloadsTurnedOffAfterAllowingPointsToSystemSettings() {
        let row = MacPlaces.row(for: place(.downloads, .accessLost))
        XCTAssertEqual(row.action, .openSystemSettings)
        XCTAssertEqual(row.chip, "Turned off in System Settings")
        XCTAssertTrue(row.needsAttention)
        XCTAssertTrue(row.canRemove)
        XCTAssertTrue(row.removeHint.contains("System Settings"),
                      "Remove does not take the macOS permission away, and the tooltip says so")
    }

    func testAMissingDownloadsFolderIsReadAgainNotSentToSystemSettings() {
        XCTAssertEqual(MacPlaces.row(for: place(.downloads, .folderMissing)).action, .askMacOSAgain)
        let answered = MacPlaces.row(for: place(.downloads, .notSetUp), downloadsAnswer: .missing)
        XCTAssertEqual(answered.action, .askMacOSAgain)
        XCTAssertEqual(answered.action?.title, "Allow again")
        XCTAssertEqual(answered.chip, "Folder missing")
    }

    func testDownloadsPickedInThePanelIsReaskedInThePanel() {
        // ~/Downloads chosen through a panel is a bookmark grant: System Settings has no
        // switch for it, so the fix is the panel, like any other folder.
        let row = MacPlaces.row(for: place(.downloads, .accessLost), entitledDownloads: false)
        XCTAssertEqual(row.action, .allowAgainInPanel)
        XCTAssertEqual(row.chip, "Access lost")
        XCTAssertEqual(MacPlaces.row(for: place(.downloads, .folderMissing), entitledDownloads: false).action,
                       .allowAgainInPanel)
    }

    func testTheEntitlementDecisionComesFromTheRecord() {
        XCTAssertTrue(MacPlaces.isEntitled(nil), "never granted: Allow asks macOS")
        XCTAssertTrue(MacPlaces.isEntitled(PlaceRecord(kind: .downloads, grant: .entitledPath("/Users/me/Downloads"),
                                                       name: "Downloads", addedAt: Date())))
        XCTAssertFalse(MacPlaces.isEntitled(PlaceRecord(kind: .downloads, grant: .bookmark(Data([1])),
                                                        name: "Downloads", addedAt: Date())))
    }

    // MARK: - Desktop, Documents, iCloud Drive, other folders: the panel

    func testPanelPlacesAllowThenAllowAgain() {
        for kind in [PlaceKind.desktop, .documents, .iCloudDrive] {
            let fresh = MacPlaces.row(for: place(kind, .notSetUp))
            XCTAssertEqual(fresh.action, .allowInPanel, "\(kind)")
            XCTAssertEqual(fresh.action?.title, "Allow", "\(kind)")
            XCTAssertEqual(fresh.chip, "Not set up", "\(kind)")
            XCTAssertFalse(fresh.canRemove, "\(kind)")

            let allowed = MacPlaces.row(for: place(kind, .allowed))
            XCTAssertNil(allowed.action, "\(kind): allowed needs nothing")
            XCTAssertEqual(allowed.chip, "Allowed", "\(kind)")
            XCTAssertTrue(allowed.canRemove, "\(kind)")

            for status in [PlaceStatus.accessLost, .folderMissing] {
                let lost = MacPlaces.row(for: place(kind, status))
                XCTAssertEqual(lost.action, .allowAgainInPanel, "\(kind) \(status)")
                XCTAssertEqual(lost.action?.title, "Allow again", "\(kind) \(status)")
                XCTAssertEqual(lost.chip, status.label, "\(kind) \(status)")
                XCTAssertTrue(lost.needsAttention, "\(kind) \(status)")
                XCTAssertTrue(lost.canRemove, "\(kind) \(status)")
            }
        }
    }

    func testRowsUseThePlaceWordsAndAnotherFolderUsesItsName() {
        let desktop = MacPlaces.row(for: place(.desktop, .allowed))
        XCTAssertEqual(desktop.title, "Desktop")
        XCTAssertEqual(desktop.detail, PlaceKind.desktop.detail)
        XCTAssertEqual(desktop.icon, PlaceKind.desktop.icon)

        let taxes = MacPlaces.row(for: place(.custom, .allowed, name: "Taxes"))
        XCTAssertEqual(taxes.title, "Taxes")
        XCTAssertEqual(taxes.detail, "A folder you allowed")

        // iCloud Drive's folder is really "com~apple~CloudDocs": the row says the place.
        let cloud = MacPlaces.row(for: place(.iCloudDrive, .allowed, name: "com~apple~CloudDocs"))
        XCTAssertEqual(cloud.title, "iCloud Drive")
    }

    func testAFolderNameIsNeutralizedForDisplay() {
        // A right-to-left override in a folder name must not reorder what the row shows.
        let spoofed = place(.custom, .allowed, name: "Tax\u{202E}fdp.exe")
        XCTAssertEqual(MacPlaces.displayName(of: spoofed), "Taxfdp.exe")
    }

    // MARK: - The open panel

    func testThePanelOpensAtThePlaceWithOneInstruction() {
        let documents = place(.documents, .notSetUp)
        XCTAssertEqual(MacPlaces.panelDirectory(for: documents), PlaceKind.documents.startingURL)
        XCTAssertEqual(MacPlaces.panelMessage(for: documents),
                       "Allow Ferret Scan to scan your Documents folder. Click Allow with the folder shown; nothing else is granted.")

        let moved = somewhere.appendingPathComponent("Elsewhere")
        let lost = place(.desktop, .accessLost, url: moved)
        XCTAssertEqual(MacPlaces.panelDirectory(for: lost), moved, "access lost re-asks at the folder itself")

        let taxes = place(.custom, .folderMissing, name: "Taxes")
        XCTAssertNil(MacPlaces.panelDirectory(for: taxes), "a missing other folder has no place to open at")
        XCTAssertTrue(MacPlaces.panelMessage(for: taxes).contains("“Taxes”"))

        XCTAssertNil(MacPlaces.panelDirectory(for: nil))
        XCTAssertEqual(MacPlaces.panelMessage(for: nil),
                       "Choose the folder Ferret Scan may scan, then click Allow. Nothing else is granted.")
    }

    // MARK: - The main window

    func testTheSummaryNamesWhatScanMyMacCovers() {
        let places = [
            place(.downloads, .allowed),
            place(.desktop, .allowed),
            place(.documents, .folderMissing),
            place(.iCloudDrive, .notSetUp),
            place(.custom, .allowed, name: "Taxes"),
        ]
        let summary = MacPlaces.summary(of: places)
        XCTAssertEqual(summary.title, "Scanning 3 places")
        XCTAssertEqual(summary.detail, "Downloads, Desktop and Taxes")
        XCTAssertEqual(summary.allowedCount, 3)
        XCTAssertEqual(summary.attention.map { $0.message }, ["The Documents folder is missing"])
        XCTAssertEqual(summary.attention.first?.action, .allowAgainInPanel)
        XCTAssertEqual(summary.roots.count, 3, "a missing folder is never handed to the scanner")
    }

    func testLostDownloadsIsBannerNamedAndStillScannedSoTheResultReadsPartial() {
        let places = [place(.downloads, .accessLost), place(.desktop, .allowed)]
        let summary = MacPlaces.summary(of: places)
        XCTAssertEqual(summary.title, "Scanning 1 place")
        XCTAssertEqual(summary.attention.map { $0.message }, ["Ferret Scan lost access to Downloads"])
        XCTAssertEqual(summary.attention.first?.action, .openSystemSettings)
        XCTAssertEqual(summary.roots.count, 2,
                       "access lost stays a scan root, so the scan reports it unreadable instead of skipping it in silence")
    }

    func testNothingAllowedInvitesWithEveryOfferedPlace() {
        let summary = MacPlaces.summary(of: PlaceKind.offered.filter { $0.isFolder }.map { place($0, .notSetUp) })
        XCTAssertEqual(summary.title, "No places allowed yet")
        XCTAssertEqual(summary.detail,
                       "Allow Downloads, Desktop, Documents or iCloud Drive once, and Scan My Mac covers them every time.")
        XCTAssertEqual(summary.allowedCount, 0)
        XCTAssertTrue(summary.roots.isEmpty)
        XCTAssertFalse(summary.isLoaded([]), "nothing allowed is never 'showing the places'")
    }

    func testEverythingLostSaysSoRatherThanNotYet() {
        let summary = MacPlaces.summary(of: [place(.desktop, .accessLost), place(.documents, .folderMissing)])
        XCTAssertEqual(summary.title, "No places can be scanned right now")
        XCTAssertEqual(summary.attention.count, 2)
    }

    func testTheWindowShowsThePlacesOnlyWhenItHoldsExactlyThem() {
        let a = somewhere.appendingPathComponent("A")
        let b = somewhere.appendingPathComponent("B")
        let summary = MacPlaces.summary(of: [place(.custom, .allowed, name: "A", url: a),
                                             place(.custom, .allowed, name: "B", url: b)])
        XCTAssertTrue(summary.isLoaded([b, a]), "order does not matter")
        XCTAssertFalse(summary.isLoaded([a]), "one folder picked for one scan is not the places")
        XCTAssertFalse(summary.isLoaded([a, b, somewhere]))
    }

    func testOnlyAnUnreadablePlaceAmongSeveralMakesTheScanPartial() {
        let a = somewhere.appendingPathComponent("A")
        let b = somewhere.appendingPathComponent("B")
        let skippedRoot = SkippedFile(path: b.path, name: "B", ext: "", size: 0, sizeHuman: "",
                                      reason: "Couldn’t read this folder")
        let skippedFile = SkippedFile(path: a.appendingPathComponent("x.zip").path, name: "x.zip",
                                      ext: ".zip", size: 1, sizeHuman: "1 B", reason: "Unsupported")
        XCTAssertEqual(MacPlaces.unreadableRoots(of: [a, b], skipped: [skippedFile, skippedRoot]), [b])
        XCTAssertEqual(MacPlaces.unreadableRoots(of: [a, b], skipped: [skippedFile]), [],
                       "a skipped file is not a skipped place")
        XCTAssertEqual(MacPlaces.unreadableRoots(of: [b], skipped: [skippedRoot]), [],
                       "one folder that cannot be read fails the listing outright instead")
        XCTAssertEqual(MacPlaces.displayName(of: b, among: [place(.custom, .accessLost, name: "Taxes", url: b)]), "Taxes")
        XCTAssertEqual(MacPlaces.displayName(of: b, among: []), "B")
    }

    func testNamesReadAsAPlainList() {
        XCTAssertEqual(MacPlaces.joined([], conjunction: "and"), "")
        XCTAssertEqual(MacPlaces.joined(["Downloads"], conjunction: "and"), "Downloads")
        XCTAssertEqual(MacPlaces.joined(["Downloads", "Desktop"], conjunction: "and"), "Downloads and Desktop")
        XCTAssertEqual(MacPlaces.joined(["A", "B", "C"], conjunction: "or"), "A, B or C")
    }

    // MARK: - Launch and the Dock

    func testTheDockOffersScanMyMacOnlyWithAStoredPlace() throws {
        let suite = "mac-places-dock-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(MacPlaces.dockOffersScanMyMac(defaults), "no place stored")
        defaults.set(Data("[]".utf8), forKey: ScanSettings.Keys.scanPlaces)
        XCTAssertTrue(MacPlaces.dockOffersScanMyMac(defaults),
                      "keeping folders defaults to on, so an unset switch counts as on")
        defaults.set(false, forKey: ScanSettings.Keys.rememberFolder)
        XCTAssertFalse(MacPlaces.dockOffersScanMyMac(defaults), "keeping folders turned off")
    }

    func testLaunchRestoresEveryAllowedPlaceNotOnlyTheMostRecent() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("mac-places-\(UUID().uuidString)", isDirectory: true)
        let first = root.appendingPathComponent("First", isDirectory: true)
        let second = root.appendingPathComponent("Second", isDirectory: true)
        for dir in [first, second] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("hello".utf8).write(to: dir.appendingPathComponent("a.txt"))
        }
        let suite = "mac-places-restore-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: root)
        }

        let settings = ScanSettings(defaults: defaults)
        settings.saveBookmark(for: first)
        settings.saveBookmark(for: second)
        let vm = ScanViewModel()

        XCTAssertTrue(MacPlaces.restore(into: vm, from: settings))
        // By name: a resolved bookmark may spell the temp path differently (/private/var).
        XCTAssertEqual(vm.folders.map { $0.lastPathComponent }, ["First", "Second"],
                       "both places, oldest first: the scan bar's button covers everything allowed")
        XCTAssertTrue(vm.folderWasRestored, "restored, not picked in this session")
        XCTAssertTrue(MacPlaces.summary(of: settings.places()).isLoaded(vm.folders),
                      "after launch the window is showing the places, so its button is Scan My Mac")

        // Let the listing the restore started finish, so it does not outlive the test.
        for _ in 0..<200 where vm.isScanning {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(vm.isScanning)
        XCTAssertEqual(Set(vm.documents.map { $0.name }), ["a.txt"])
        XCTAssertEqual(vm.documents.count, 2, "one file from each place")
    }

    func testNothingIsRestoredWhenKeepingFoldersIsOff() throws {
        let suite = "mac-places-off-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ScanSettings(defaults: defaults)
        settings.rememberLastFolder = false
        let vm = ScanViewModel()
        XCTAssertFalse(MacPlaces.restore(into: vm, from: settings))
        XCTAssertTrue(vm.folders.isEmpty)
    }
}
