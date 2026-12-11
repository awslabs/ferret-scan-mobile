// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

// The rules behind the Places screens (issue #78, part 2): what each row says, which one
// button it offers, what "Allow everything" walks, what Home's banner says, and what a
// device scan does with a place it cannot read.
//
// Kept out of the views, and free of UIKit and PhotoKit, so the unit suite proves them in
// the iOS bundle and in the Mac bundle alike. The views only lay these answers out; a
// rule that lived in a SwiftUI builder could not be tested at all (the IncompleteNever-
// ClaimsCleanTests history is what that costs).
//
// The model this builds on (PlaceKind, ScanPlace, PlaceStatus, the grant storage) lives in
// Places.swift and ScanSettings.swift and is not changed here.

/// The Photos permission as the places list shows it.
///
/// PhotoLibraryAccess is iOS-only (PhotoKit), so the rules below take this instead and
/// stay testable in the Mac bundle. The iOS views map PhotoLibraryAccess.Access onto it.
/// Optional wherever it is taken: nil means the platform has no Photos row at all (the
/// Mac reads photos through the out-of-process picker, which needs no permission).
enum PhotosPlaceState: Equatable {
    /// Full or limited library access. PhotoLibraryAccess reports a limited grant as
    /// granted: the scan then covers exactly the photos the user chose.
    case allowed
    /// Never asked: the only state in which asking does anything.
    case notAsked
    /// Refused or restricted. iOS does not ask twice, so only Settings can change it.
    case denied
}

/// One prompt in an "Allow everything" walk.
enum PlaceStep: Equatable {
    /// The Photos permission question.
    case photos
    /// The Files screen for one folder place.
    case folder(ScanPlace)
}

/// Something Home has to tell the user about: a folder Ferret Scan lost, or Photos refused.
struct PlaceAttention: Identifiable, Equatable {
    enum Fix: Equatable {
        /// Open the Files screen again, at this place.
        case allowAgain(ScanPlace)
        /// A refused Photos permission can only be changed in Settings.
        case openSettings
    }

    let id: String
    let message: String
    let fix: Fix

    /// The one button the banner offers.
    var buttonTitle: String {
        switch fix {
        case .allowAgain: return "Allow again"
        case .openSettings: return "Open Settings"
        }
    }
}

extension Notification.Name {
    /// A place's grant changed (allowed, removed, Photos answered, Keep access switched) or
    /// a device scan re-read every status. Each screen that shows places holds its own
    /// PlacesModel, so this is what keeps Home's card current after a sheet changed the
    /// grants underneath it. The object is the model that posted, or nil.
    static let placesDidChange = Notification.Name("FerretScan.placesDidChange")
}

enum PlacesFlow {

    // MARK: - First launch

    /// UserDefaults key: the first-launch places screen has been shown. Written by the
    /// view code, not by ScanSettings: it records what the user has seen, not a setting
    /// they can change.
    static let setupShownKey = "placesSetupShown"

    /// Whether this launch opens on "Where should Ferret Scan look?".
    ///
    /// Once per install, because a first-time user otherwise meets an empty scan screen
    /// (the issue's decision 2). `forced` is the UI-test hook that asks for the screen.
    /// `suppressed` covers a launch that must land somewhere else (a UI test, a seeded
    /// screen, a Quick Action), so the sheet never covers the screen that launch asked for.
    static func shouldOfferSetup(alreadyShown: Bool, forced: Bool, suppressed: Bool) -> Bool {
        if forced { return true }
        return !alreadyShown && !suppressed
    }

    static func shouldOfferSetup(defaults: UserDefaults, forced: Bool, suppressed: Bool) -> Bool {
        shouldOfferSetup(alreadyShown: defaults.bool(forKey: setupShownKey),
                         forced: forced, suppressed: suppressed)
    }

    static func markSetupShown(defaults: UserDefaults) {
        defaults.set(true, forKey: setupShownKey)
    }

    // MARK: - Rows

    /// The name iOS gives the root of On My iPhone when the user opens it in the Files
    /// screen. An implementation detail, so it is never shown as if it were a folder name.
    static let fileProviderRootName = "File Provider Storage"

    /// The row's title: the place's own name, or the chosen folder's name for another
    /// folder. Never the folder name of an offered place: the iCloud Drive root's folder
    /// is called "com~apple~CloudDocs", which is not what anyone calls it.
    static func title(of place: ScanPlace) -> String {
        place.kind == .custom ? place.name.displaySafe : place.kind.title
    }

    /// The one line under the title.
    static func detail(of place: ScanPlace) -> String {
        switch place.kind {
        case .custom:
            // Not PlaceKind.custom.detail ("Pick any folder yourself"): that line is written
            // for the "Another folder…" row, before anything was chosen.
            return "A folder you chose"
        case .onMyDevice:
            // The folder the user opened under On My iPhone, when it says more than the
            // place's own name does.
            if place.name != place.kind.title && place.name != fileProviderRootName {
                return place.name.displaySafe
            }
            return onMyDeviceDetail
        default:
            return place.kind.detail
        }
    }

    /// The model's own line for On My iPhone ("Files stored only on this iPhone"), kept as
    /// a name because the tests pin that the device word is written as Apple writes it.
    static var onMyDeviceDetail: String { PlaceKind.onMyDevice.detail }

    /// The single button a folder row offers: Allow when it was never set up, Allow again
    /// when the grant stopped working, none when it works.
    static func actionTitle(for status: PlaceStatus) -> String? {
        switch status {
        case .allowed: return nil
        case .notSetUp: return "Allow"
        case .accessLost, .folderMissing: return "Allow again"
        }
    }

    /// Remove is offered on a grant that exists, working or not. A row that was never set
    /// up has nothing to remove, and the app's own folder has no grant to remove.
    static func canRemove(_ place: ScanPlace) -> Bool {
        place.kind != .appFolder && (place.status == .allowed || place.status.needsAttention)
    }

    /// The Photos row's chip.
    static func photosStatusLabel(_ state: PhotosPlaceState) -> String {
        switch state {
        case .allowed: return PlaceStatus.allowed.label
        case .notAsked: return PlaceStatus.notSetUp.label
        case .denied: return "Not allowed"
        }
    }

    /// The Photos row's one button: ask when iOS still can, Settings once it was refused.
    static func photosActionTitle(_ state: PhotosPlaceState) -> String? {
        switch state {
        case .allowed: return nil
        case .notAsked: return "Allow"
        case .denied: return "Open Settings"
        }
    }

    /// The line under the list when no row's Allow has been pressed yet (iOS wording; the
    /// Mac shows its own panel). One actionable sentence: the earlier "Apple lets an app
    /// see a folder only after you confirm it" explained the WHY, which reads as filler
    /// at the moment of doing — the row details and per-place hints carry what to do.
    static let generalHint = "Allow opens the Files screen on that folder; tap Open once."

    /// The line under the list, or nil for none: where to look, for the row whose Allow
    /// was pressed last, so a Files screen that opened somewhere else (the starting
    /// folder is only a hint) still leaves the user one step away; before any was
    /// pressed, what Allow does.
    ///
    /// Only while a folder row offers Allow or Allow again (`foldersToAllow`). The line
    /// is about that button, and under a list where every folder is allowed it
    /// explained a button the screen no longer had.
    ///
    /// The Photos line is not about a folder. It says where iOS keeps the permission
    /// that row just asked for, which an allowed Photos row has no button to say, so it
    /// stays after that row's Allow was pressed, whatever the folder rows offer.
    static func hint(focus: PlaceKind?, foldersToAllow: Bool) -> String? {
        if focus == .photos { return PlaceKind.photos.hint }
        guard foldersToAllow else { return nil }
        return focus?.hint ?? generalHint
    }

    // MARK: - A row with nothing to add

    /// The places the Downloads folder can be in on this platform: iCloud Drive while an
    /// iCloud account is signed in, and On My iPhone. Apple's iPhone User Guide, "Choose
    /// where to save downloads", gives Safari those two: "the Downloads folder in iCloud
    /// Drive" and "the Downloads folder on your iPhone"
    /// (support.apple.com/guide/iphone/iphb3100d149/ios). Its third choice, Other, is "a
    /// location other than a Downloads folder", which the Downloads row never opened;
    /// that folder is allowed as another folder. None on the Mac, whose Downloads folder
    /// is in neither of its other places.
    static func downloadsHomes(iCloudAvailable: Bool) -> [PlaceKind] {
        #if os(macOS)
        return []
        #else
        return iCloudAvailable ? [.iCloudDrive, .onMyDevice] : [.onMyDevice]
        #endif
    }

    /// Whether an allowed place's grant is the place itself and not a folder inside it.
    ///
    /// iCloud Drive is recorded only for its own top folder (`PlaceKind.infer`). On My
    /// iPhone is recorded for whatever folder the user opened under it, so it is the
    /// whole place only when that folder is the provider's top one.
    static func isWholePlace(_ place: ScanPlace) -> Bool {
        guard place.kind == .onMyDevice else { return true }
        return place.url?.lastPathComponent == fileProviderRootName
    }

    /// Whether `place` is a Downloads row with nothing to add: it was never set up, and
    /// a scan reads the folder anyway, because every place it can be in (`homes`) is
    /// allowed whole and the scan walks subfolders.
    ///
    /// Seen on an iPhone with iCloud Drive and On My iPhone both allowed: Downloads
    /// still read "Not set up" with an Allow button, as if its files were not scanned,
    /// and it alone kept "Allow everything" on the screen. Allowing it changed nothing a
    /// scan reads and added a second row for files the first two already hold.
    ///
    /// Never true while a home is missing from the list, was allowed as a folder inside
    /// it, is not allowed, or lost its access; never when subfolders are not walked
    /// (`RootOverlap.covers`); never for a Downloads folder the user allowed, which
    /// keeps its row and its Remove button; and never with no homes at all (the Mac).
    static func isCoveredDownloads(_ place: ScanPlace, in places: [ScanPlace],
                                   homes: [PlaceKind], recursive: Bool) -> Bool {
        guard place.kind == .downloads, place.status == .notSetUp, recursive, !homes.isEmpty else {
            return false
        }
        return homes.allSatisfy { home in
            places.contains { $0.kind == home && $0.status == .allowed && isWholePlace($0) }
        }
    }

    /// The folder places a list has a row for: every place, without a Downloads row that
    /// has nothing to add. "Allow everything" walks these, so it never asks for a folder
    /// the list does not show.
    static func listed(_ places: [ScanPlace], downloadsHomes homes: [PlaceKind],
                       recursive: Bool) -> [ScanPlace] {
        places.filter { !isCoveredDownloads($0, in: places, homes: homes, recursive: recursive) }
    }

    /// Shown while Keep access between launches is off: a folder allowed then would be
    /// forgotten at once, so the folder rows cannot offer Allow.
    static let keepAccessOffNote = "Folders can be allowed only while Keep access between launches is on."

    // MARK: - Allow everything

    /// The prompts "Allow everything" walks, in the list's order: the Photos question
    /// first while it can still be asked, then the Files screen for every folder place that
    /// is not allowed (never set up, access lost or folder missing).
    ///
    /// A refused Photos permission is not a prompt: iOS does not ask twice, so its fix is
    /// Open Settings, which leaves the app and cannot be one step of a walk. Folders are
    /// left out while Ferret Scan may not keep them (Keep access between launches is off).
    ///
    /// `places` are the rows the list shows (`listed`), so a Downloads folder that needs
    /// no row is not asked for either.
    static func allowEverythingSteps(photos: PhotosPlaceState?, places: [ScanPlace],
                                     canKeepFolders: Bool) -> [PlaceStep] {
        var steps: [PlaceStep] = []
        if photos == .notAsked { steps.append(.photos) }
        guard canKeepFolders else { return steps }
        for place in places where place.kind.isFolder && place.kind != .appFolder
            && place.status != .allowed {
            steps.append(.folder(place))
        }
        return steps
    }

    // MARK: - Overlapping places

    /// The allowed place whose folder already covers `place`'s, if any (RootOverlap):
    /// the same folder, or a folder it sits inside. A scan lists the shared files once,
    /// and this is how the list says so. When two places are the SAME folder, the one
    /// earlier in the list is the one kept, so exactly one of the two carries the note.
    static func coveringPlace(for place: ScanPlace, in places: [ScanPlace],
                              recursive: Bool, includeHidden: Bool) -> ScanPlace? {
        guard place.status == .allowed, let url = place.url,
              let index = places.firstIndex(where: { $0.id == place.id }) else { return nil }
        let mine = RootOverlap.canonicalPath(url)
        for (otherIndex, other) in places.enumerated() where otherIndex != index {
            guard other.status == .allowed, let otherURL = other.url else { continue }
            let theirs = RootOverlap.canonicalPath(otherURL)
            guard RootOverlap.covers(theirs, mine, recursive: recursive, includeHidden: includeHidden)
            else { continue }
            if theirs == mine && otherIndex > index { continue }   // I am the one kept
            return other
        }
        return nil
    }

    /// The line a covered place shows under its status.
    static func overlapNote(for place: ScanPlace, in places: [ScanPlace],
                            recursive: Bool, includeHidden: Bool) -> String? {
        guard let cover = coveringPlace(for: place, in: places, recursive: recursive,
                                        includeHidden: includeHidden),
              let coverURL = cover.url, let url = place.url else { return nil }
        let name = title(of: cover)
        if RootOverlap.canonicalPath(coverURL) == RootOverlap.canonicalPath(url) {
            return "Same folder as \(name). Its files are scanned once."
        }
        return "Inside \(name), which is already allowed. Its files are scanned once."
    }

    /// What to say RIGHT AFTER a grant that overlaps an existing place, so the user
    /// learns it at Allow time, not later in the list. `newPlace` is the place just
    /// recorded, already present in `places`. Two directions:
    /// - the new folder is covered by an existing place (chose Downloads after
    ///   On My iPhone) — same wording as the row note it will keep showing;
    /// - the new folder covers existing places (chose On My iPhone after Downloads) —
    ///   named, because those rows now carry notes the user has not scrolled to.
    /// The grant is kept either way: it costs nothing (a covered folder is skipped, not
    /// walked twice) and keeps working if the covering place is removed later.
    static func grantOverlapNotice(for newPlace: ScanPlace, in places: [ScanPlace],
                                   recursive: Bool, includeHidden: Bool) -> String? {
        if let note = overlapNote(for: newPlace, in: places,
                                  recursive: recursive, includeHidden: includeHidden) {
            return note
        }
        guard let url = newPlace.url else { return nil }
        let mine = RootOverlap.canonicalPath(url)
        let covered = places.filter { other in
            guard other.id != newPlace.id, other.status == .allowed,
                  let otherURL = other.url else { return false }
            return RootOverlap.covers(mine, RootOverlap.canonicalPath(otherURL),
                                      recursive: recursive, includeHidden: includeHidden)
        }
        guard !covered.isEmpty else { return nil }
        return "This folder already contains \(joined(covered.map { title(of: $0) })). "
            + "Shared files are scanned once."
    }

    // MARK: - Home banner

    /// What Home says about a place that needs attention; nil for one that does not.
    static func attentionMessage(for place: ScanPlace) -> String? {
        // The app's own folder has no grant to lose and no Allow again that could fix
        // it; a probe failure there is not something the user can act on from here.
        if place.kind == .appFolder { return nil }
        let name = title(of: place)
        switch place.status {
        case .accessLost: return "Ferret Scan lost access to \(name)"
        case .folderMissing: return "The \(name) folder is missing"
        case .allowed, .notSetUp: return nil
        }
    }

    static let photosDeniedMessage = "Ferret Scan isn't allowed to read Photos"

    /// Everything the banner lists, Photos first, then the places in list order.
    static func attention(photos: PhotosPlaceState?, places: [ScanPlace]) -> [PlaceAttention] {
        var items: [PlaceAttention] = []
        if photos == .denied {
            items.append(PlaceAttention(id: "photos", message: photosDeniedMessage, fix: .openSettings))
        }
        for place in places {
            guard let message = attentionMessage(for: place) else { continue }
            items.append(PlaceAttention(id: place.id, message: message, fix: .allowAgain(place)))
        }
        return items
    }

    // MARK: - Places card

    /// How many places a device scan covers: every allowed folder place (the app's own
    /// folder included — it is scanned), and Photos when allowed. A place that needs
    /// attention is not counted: it is not being scanned.
    static func allowedCount(photos: PhotosPlaceState?, places: [ScanPlace]) -> Int {
        places.filter { $0.kind.isFolder && $0.status == .allowed }.count + (photos == .allowed ? 1 : 0)
    }

    /// How many places the USER has allowed: `allowedCount` without the app's own
    /// folder, which is covered without anyone answering anything. This is the count for
    /// wording that means "you have answered" — the setup screen's Skip-vs-Done — and
    /// for the quick action, which re-opens only remembered grants.
    static func userAllowedCount(photos: PhotosPlaceState?, places: [ScanPlace]) -> Int {
        allowedCount(photos: photos, places: places.filter { $0.kind != .appFolder })
    }

    static func cardTitle(allowedCount: Int) -> String {
        allowedCount == 0 ? "No places allowed yet" : "Scanning \(pluralized(allowedCount, "place"))"
    }

    /// "your 200 most recent photos", or "all your photos" for no bound (nil). The bound is
    /// part of the claim, so a bounded photo scan never reads as a complete one.
    static func photoScope(limit: Int?) -> String {
        guard let limit else { return "all your photos" }
        return "your \(limit) most recent photos"
    }

    /// The names line on the card, e.g. "Your 200 most recent photos, Downloads and iCloud
    /// Drive"; nil when nothing is allowed.
    static func allowedNames(photos: PhotosPlaceState?, photoLimit: Int?, places: [ScanPlace]) -> String? {
        var names: [String] = []
        if photos == .allowed {
            // First in the list, so it opens the sentence.
            let scope = photoScope(limit: photoLimit)
            names.append(scope.prefix(1).uppercased() + scope.dropFirst())
        }
        names += places.filter { $0.kind.isFolder && $0.status == .allowed }.map { title(of: $0) }
        return names.isEmpty ? nil : joined(names)
    }

    /// "A", "A and B", "A, B and C".
    static func joined(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    // MARK: - Device scan

    /// Whether a one-tap device scan has anything to read: Photos allowed, or at least one
    /// folder place allowed. A place that needs attention is not a source: walking it
    /// would only fail.
    static func hasAnySource(photosAllowed: Bool, places: [ScanPlace]) -> Bool {
        photosAllowed || places.contains { $0.kind.isFolder && $0.status == .allowed }
    }

    /// The folders a device scan reads: the scan roots (`resolveBookmarks()`, which also
    /// refreshes stale bookmarks) minus every folder whose place needs attention.
    ///
    /// A folder that refuses reads is left out and reported instead of walked and failed. A
    /// lone failed root raises "Couldn't read that folder", whose only offer is to pick some
    /// OTHER folder, when the fix is to allow this one again.
    static func scanRoots(_ roots: [URL], places: [ScanPlace]) -> [URL] {
        let blocked = places.filter { $0.status.needsAttention }.compactMap { $0.url }
        return roots.filter { root in
            !blocked.contains { PlaceGrantResolver.sameFolder($0, root) }
        }
    }

    /// The folders a scan reads, each by the name the user knows it by: a place's name
    /// rather than its folder's ("iCloud Drive", not "com~apple~CloudDocs"), and the
    /// folder's own name for a root no place names. In the order of `roots`.
    static func scanningNames(roots: [URL], places: [ScanPlace]) -> [String] {
        roots.map { root in
            let match = places.first { place in
                guard let url = place.url else { return false }
                return PlaceGrantResolver.sameFolder(url, root)
            }
            return match.map { title(of: $0) } ?? root.lastPathComponent.displaySafe
        }
    }

    /// What the progress line names while the folder walk runs: those names, as one
    /// phrase.
    static func scanningName(roots: [URL], places: [ScanPlace]) -> String {
        let names = scanningNames(roots: roots, places: places)
        switch names.count {
        case 0: return "your places"
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names[0]) and \(names.count - 1) more places"
        }
    }

    /// The skipped-list reason for a place the scan could not read, pointing at the fix.
    static func skipReason(for status: PlaceStatus) -> String? {
        switch status {
        case .accessLost: return "Access lost. Tap Allow again on Home to scan it."
        case .folderMissing: return "Folder missing. Tap Allow again on Home to scan it."
        case .allowed, .notSetUp: return nil
        }
    }

    /// A skipped-list entry for a place gets a path no file can have, so it never collides
    /// with a real file's entry and the results screen can tell the two apart.
    static let skippedPathPrefix = "place:"

    /// The skipped-list entry for a place the scan could not read; nil for one it could.
    /// Same shape as the unreadable-root entry ScanViewModel.findDocuments writes, so the
    /// existing "N skipped" sheet lists it with its reason.
    static func skippedEntry(for place: ScanPlace) -> SkippedFile? {
        guard let reason = skipReason(for: place.status) else { return nil }
        return SkippedFile(path: skippedPathPrefix + place.id, name: title(of: place),
                           ext: "", size: 0, sizeHuman: "", reason: reason)
    }

    static func isPlaceEntry(_ file: SkippedFile) -> Bool {
        file.path.hasPrefix(skippedPathPrefix)
    }

    /// The Quick Action that re-opens the remembered folders, or nil when no folder place
    /// is allowed (the action would have nothing to open).
    static func rescanShortcutTitle(allowedFolders: Int) -> String? {
        switch allowedFolders {
        case 0: return nil
        case 1: return "Scan Last Folder"
        default: return "Scan My Places"
        }
    }
}
