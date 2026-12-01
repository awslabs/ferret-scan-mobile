// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI

// Places on the Mac (issue #78): Downloads, Desktop, Documents and iCloud Drive, each
// allowed once and kept, plus any other folder the user allowed.
//
// WHY THE MAC HAS TWO WAYS TO ALLOW A PLACE. The App Sandbox has an entitlement for
// Downloads (com.apple.security.files.downloads.read-only) and none for Desktop or
// Documents (developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox,
// developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.app-sandbox).
// So Downloads is a real permission: the app's first read of ~/Downloads makes macOS ask
// its own Files and Folders question (with NSDownloadsFolderUsageDescription), the answer
// lives in System Settings > Privacy & Security > Files and Folders, and the app learns
// that it was turned off only by reading the folder again. Every other place goes through
// the open panel, which grants exactly the folder the user confirms and is kept as a
// security-scoped bookmark (Places.swift, ScanSettings.saveBookmark).
//
// This file is the Mac shell's half of Places: what each row and banner says and offers
// (pure functions, pinned by macos/FerretScanMacTests/MacPlacesTests.swift), and the one
// store that the Settings pane and the main window both read, so a place allowed in one
// shows up in the other.

/// What the one button on a place's row, or on a main-window banner, does.
enum MacPlaceAction: Equatable {
    /// Downloads, never asked: read it once, which is what makes macOS ask its question.
    case askMacOS
    /// Downloads, asked before but the folder was not there: read it again.
    case askMacOSAgain
    /// Open the panel at the place, with a single Allow button.
    case allowInPanel
    /// The same panel for a place whose access went away, opened where the folder was.
    case allowAgainInPanel
    /// Downloads was refused or turned off. Only the person can turn it back on, in
    /// System Settings; the app cannot ask macOS a second time.
    case openSystemSettings
    /// The "Another folder" row: the panel, to pick any folder.
    case chooseFolder

    /// The button's title, in the app's words.
    var title: String {
        switch self {
        case .askMacOS, .allowInPanel: return "Allow"
        case .askMacOSAgain, .allowAgainInPanel: return "Allow again"
        case .openSystemSettings: return "Open System Settings"
        case .chooseFolder: return "Choose…"
        }
    }
}

/// What macOS answered the last time this session asked for Downloads, when the answer
/// granted nothing and so left no record behind (a refusal is not a place: nothing was
/// granted, so there is nothing to scan or to lose).
enum MacDownloadsAnswer: Equatable {
    /// The person clicked Don't Allow, or the permission was already off.
    case refused
    /// There is no Downloads folder to read.
    case missing
}

/// One row of Settings ▸ Places.
struct MacPlaceRow: Identifiable, Equatable {
    let place: ScanPlace
    let icon: String
    let title: String
    let detail: String
    /// The status chip.
    let chip: String
    /// Amber chip: the place needs the person.
    let needsAttention: Bool
    /// The row's one button; nil when the place is allowed and nothing needs doing.
    let action: MacPlaceAction?
    /// Allowed and attention rows can be removed; a place never set up has nothing to remove.
    let canRemove: Bool
    /// The button's tooltip: what macOS or the panel is about to ask.
    let hint: String
    /// Remove's tooltip: what removing does, and for Downloads what it does not undo.
    let removeHint: String

    var id: String { place.id }
}

/// One main-window banner for a place that needs the person.
struct MacPlaceAttention: Identifiable, Equatable {
    let place: ScanPlace
    let message: String
    let action: MacPlaceAction

    var id: String { place.id }
}

/// What the main window says about Places.
struct MacPlacesSummary: Equatable {
    let title: String
    let detail: String
    /// The folders Scan My Mac reads: every place whose grant still resolves. A place
    /// whose access was lost is included on purpose, so the scan reports it as unreadable
    /// (and the result as partial) instead of leaving it out in silence.
    let roots: [URL]
    /// Places that can be read right now.
    let allowedCount: Int
    let attention: [MacPlaceAttention]

    /// The view model holds exactly these places, so the window is showing them (restored
    /// at launch, or after Scan My Mac) rather than one folder picked for one scan.
    func isLoaded(_ folders: [URL]) -> Bool {
        !roots.isEmpty && MacPlaces.sameFolders(roots, folders)
    }
}

/// The pure rules behind the Places pane and the main window's Places header.
enum MacPlaces {
    /// What the chip says when Downloads is off in System Settings: the place to fix it,
    /// rather than the generic "Access lost".
    static let turnedOffLabel = "Turned off in System Settings"

    /// The tooltip for a panel-granted place.
    static let panelHint = "Click Allow with the folder shown. Nothing else is granted."

    /// The name a person knows the place by: the place's own title, or for another folder
    /// its name when it was allowed, neutralized for display like every folder name the app
    /// shows. The title wins for the offered places because the folder's own name can be
    /// nothing a person recognises: iCloud Drive's is "com~apple~CloudDocs".
    static func displayName(of place: ScanPlace) -> String {
        PlaceKind.offered.contains(place.kind) ? place.kind.title : place.name.displaySafe
    }

    /// The place a loaded folder stands for, by name, for the partial-scan notice; the
    /// folder's own name when it is not a place (a folder dropped for one scan).
    static func displayName(of folder: URL, among places: [ScanPlace]) -> String {
        let match = places.first { place in
            guard let url = place.url else { return false }
            return PlaceGrantResolver.sameFolder(url, folder)
        }
        if let match { return displayName(of: match) }
        return folder.lastPathComponent.displaySafe
    }

    /// Whether Downloads goes through macOS's permission rather than a panel bookmark:
    /// always, unless the person granted ~/Downloads by picking it in the panel. That grant
    /// is recorded as Downloads with a bookmark, and is re-asked like any other folder.
    static func isEntitled(_ record: PlaceRecord?) -> Bool {
        guard let record else { return true }
        if case .entitledPath = record.grant { return true }
        return false
    }

    /// One row: chip, button and Remove, decided from the place alone.
    ///
    /// `entitledDownloads` says whether a Downloads row is the macOS permission (see
    /// `isEntitled`). `downloadsAnswer` is a refusal or a missing folder from this session,
    /// which `ScanSettings.places()` cannot know about because nothing was recorded.
    static func row(for place: ScanPlace, entitledDownloads: Bool = true,
                    downloadsAnswer: MacDownloadsAnswer? = nil) -> MacPlaceRow {
        let viaMacOS = place.kind == .downloads && entitledDownloads
        var chip = place.status.label
        var attention = place.status.needsAttention
        let action: MacPlaceAction?
        switch place.status {
        case .notSetUp:
            if viaMacOS {
                switch downloadsAnswer {
                case .refused?:
                    chip = turnedOffLabel
                    attention = true
                    action = .openSystemSettings
                case .missing?:
                    chip = PlaceStatus.folderMissing.label
                    attention = true
                    action = .askMacOSAgain
                case nil:
                    action = .askMacOS
                }
            } else {
                action = .allowInPanel
            }
        case .allowed:
            action = nil
        case .accessLost:
            if viaMacOS {
                chip = turnedOffLabel
                action = .openSystemSettings
            } else {
                action = .allowAgainInPanel
            }
        case .folderMissing:
            action = viaMacOS ? .askMacOSAgain : .allowAgainInPanel
        }

        let hint: String
        switch action {
        case .openSystemSettings?:
            hint = "Turn on Downloads for Ferret Scan in System Settings > Privacy & Security > Files and Folders."
        case .askMacOS?, .askMacOSAgain?:
            hint = PlaceKind.downloads.hint
        case .allowInPanel?, .allowAgainInPanel?:
            hint = place.kind == .iCloudDrive ? PlaceKind.iCloudDrive.hint : panelHint
        case .chooseFolder?:
            hint = PlaceKind.custom.hint
        case nil:
            hint = ""
        }

        let removeHint = viaMacOS
            ? "Ferret Scan stops scanning Downloads. macOS keeps the permission until you turn it off in System Settings > Privacy & Security > Files and Folders."
            : "Ferret Scan forgets this folder and stops scanning it."

        let isOther = !PlaceKind.offered.contains(place.kind)
        return MacPlaceRow(place: place,
                           icon: place.kind.icon,
                           title: displayName(of: place),
                           detail: isOther ? "A folder you allowed" : place.kind.detail,
                           chip: chip,
                           needsAttention: attention,
                           action: action,
                           canRemove: place.status != .notSetUp,
                           hint: hint,
                           removeHint: removeHint)
    }

    static func rows(for places: [ScanPlace], entitledDownloads: Bool = true,
                     downloadsAnswer: MacDownloadsAnswer? = nil) -> [MacPlaceRow] {
        places.map { row(for: $0, entitledDownloads: entitledDownloads, downloadsAnswer: downloadsAnswer) }
    }

    /// The main-window banner for a place that needs the person, or nil.
    static func attention(for place: ScanPlace, entitledDownloads: Bool = true) -> MacPlaceAttention? {
        let viaMacOS = place.kind == .downloads && entitledDownloads
        let name = displayName(of: place)
        switch place.status {
        case .accessLost:
            return MacPlaceAttention(place: place, message: "Ferret Scan lost access to \(name)",
                                     action: viaMacOS ? .openSystemSettings : .allowAgainInPanel)
        case .folderMissing:
            return MacPlaceAttention(place: place, message: "The \(name) folder is missing",
                                     action: viaMacOS ? .askMacOSAgain : .allowAgainInPanel)
        case .allowed, .notSetUp:
            return nil
        }
    }

    /// The main window's Places header: what Scan My Mac covers, and what needs the person.
    static func summary(of places: [ScanPlace], entitledDownloads: Bool = true) -> MacPlacesSummary {
        let allowed = places.filter { $0.status == .allowed }
        let roots = places
            .filter { $0.status == .allowed || $0.status == .accessLost }
            .compactMap { $0.url }
        let attention = places.compactMap { self.attention(for: $0, entitledDownloads: entitledDownloads) }

        if !allowed.isEmpty {
            return MacPlacesSummary(title: "Scanning \(pluralized(allowed.count, "place"))",
                                    detail: joined(allowed.map { displayName(of: $0) }, conjunction: "and"),
                                    roots: roots, allowedCount: allowed.count, attention: attention)
        }
        if !attention.isEmpty {
            // Every place was allowed once and none can be read now: "not allowed yet"
            // would misstate the history, so point at the banners instead.
            return MacPlacesSummary(title: "No places can be scanned right now",
                                    detail: "Ferret Scan needs your OK again for the places below.",
                                    roots: roots, allowedCount: 0, attention: attention)
        }
        let offered = PlaceKind.offered.filter { $0.isFolder }.map { $0.title }
        return MacPlacesSummary(title: "No places allowed yet",
                                detail: "Allow \(joined(offered, conjunction: "or")) once, and Scan My Mac covers them every time.",
                                roots: roots, allowedCount: 0, attention: attention)
    }

    /// "A", "A and B", "A, B and C": the same plain list the app's folder names use.
    static func joined(_ names: [String], conjunction: String) -> String {
        guard let last = names.last else { return "" }
        if names.count == 1 { return last }
        return names.dropLast().joined(separator: ", ") + " \(conjunction) " + last
    }

    /// The instruction the open panel shows for a place. nil is the "Another folder" row.
    static func panelMessage(for place: ScanPlace?) -> String {
        guard let place else {
            return "Choose the folder Ferret Scan may scan, then click Allow. Nothing else is granted."
        }
        let tail = "Click Allow with the folder shown; nothing else is granted."
        if PlaceKind.offered.contains(place.kind) {
            return "Allow Ferret Scan to scan your \(place.kind.title) folder. \(tail)"
        }
        return "Allow Ferret Scan to scan the “\(displayName(of: place))” folder. \(tail)"
    }

    /// Where the open panel starts for a place: the folder itself when it still resolves
    /// (access lost), else the place's usual location. A HINT: the panel opens wherever it
    /// last was when that folder does not exist (iCloud Drive turned off, for one).
    static func panelDirectory(for place: ScanPlace?) -> URL? {
        place?.reaskURL ?? place?.kind.startingURL
    }

    /// Two folder lists name the same folders, in any order.
    static func sameFolders(_ a: [URL], _ b: [URL]) -> Bool {
        Set(a.map { $0.standardizedFileURL.path }) == Set(b.map { $0.standardizedFileURL.path })
    }

    /// The loaded folders the last listing could not read at all. With several folders
    /// loaded, ScanViewModel.findDocuments lists each unreadable one in `skippedFiles`
    /// under the folder's own path, so a scan of every place can say which one it missed
    /// and read as partial. With one folder the whole listing fails instead, and the
    /// "Couldn’t read that folder" alert says so.
    static func unreadableRoots(of folders: [URL], skipped: [SkippedFile]) -> [URL] {
        guard folders.count > 1 else { return [] }
        let paths = Set(skipped.map { $0.path })
        return folders.filter { paths.contains($0.path) }
    }

    /// The Dock menu offers Scan My Mac only when there is something to scan: keeping
    /// folders is on (the default, so an unset value counts as on) and a place is stored.
    /// It used to read the single-folder bookmark key, which the folder list and then
    /// Places replaced, so the item had quietly stopped appearing.
    static func dockOffersScanMyMac(_ defaults: UserDefaults) -> Bool {
        let keepFolders = defaults.object(forKey: ScanSettings.Keys.rememberFolder) as? Bool ?? true
        return keepFolders && defaults.data(forKey: ScanSettings.Keys.scanPlaces) != nil
    }

    /// Put EVERY allowed place back into the view model at launch, not only the most
    /// recent one (issue #78), so the window opens on what Scan My Mac covers.
    /// `restored: true`: the person did not pick these folders in this session.
    @MainActor
    @discardableResult
    static func restore(into vm: ScanViewModel, from settings: ScanSettings) -> Bool {
        let roots = settings.resolveBookmarks()
        guard !roots.isEmpty else { return false }
        vm.applySettings(recursive: settings.recursive,
                         includeHidden: settings.includeHidden,
                         checks: settings.enabledChecks,
                         sensitivity: settings.sensitivity,
                         allDetectorsDisabled: settings.allDetectorsDisabled)
        vm.selectFolders(roots, restored: true)
        return true
    }

    /// System Settings at Privacy & Security > Files and Folders, where the Downloads
    /// permission is turned back on. Apple does not document this URL (it is the pane's
    /// long-standing anchor), so when macOS will not open it, System Settings itself opens
    /// and the row's tooltip says where to go. The first build on a real Mac confirms
    /// which of the two appears.
    static func openFilesAndFoldersSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"),
           NSWorkspace.shared.open(url) {
            return
        }
        _ = NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}

/// The places the Settings pane and the main window show, re-read when either surface
/// appears, when the app becomes active, before Scan My Mac and after every scan.
///
/// One store, owned by the app, because `ScanSettings.places()` is computed from
/// UserDefaults and publishes nothing: without a shared, published copy, a place allowed
/// in the Settings window would not show in the main window until something else redrew it.
@MainActor
final class MacPlacesStore: ObservableObject {
    @Published private(set) var places: [ScanPlace] = []
    /// A refusal or a missing folder from this session's Downloads question.
    @Published private(set) var downloadsAnswer: MacDownloadsAnswer?
    /// macOS's Downloads question is on screen (the read that raised it is waiting).
    @Published private(set) var askingDownloads = false
    /// Whether the Downloads row is the macOS permission; see `MacPlaces.isEntitled`.
    @Published private(set) var downloadsEntitled = true

    var rows: [MacPlaceRow] {
        MacPlaces.rows(for: places, entitledDownloads: downloadsEntitled, downloadsAnswer: downloadsAnswer)
    }

    var summary: MacPlacesSummary {
        MacPlaces.summary(of: places, entitledDownloads: downloadsEntitled)
    }

    /// Re-read every place's status.
    ///
    /// Reads only folders that have a record (`places(probe:)` probes recorded places
    /// only), and ~/Downloads only after the person clicked Allow: a read there is what
    /// raises macOS's question, which would sit unanswered on a CI runner and hang the UI
    /// suite, and which a person should only ever see because they asked for it.
    func refresh(_ settings: ScanSettings) {
        if downloadsAnswer == .refused, !askingDownloads, settings.rememberLastFolder,
           let url = PlaceKind.downloads.startingURL,
           !settings.placeRecords.contains(where: { $0.kind == .downloads }) {
            // Refused earlier in this session, so macOS has its answer and does not ask
            // again: this read only tells whether the person has since turned it on in
            // System Settings, which is where "Open System Settings" sent them.
            switch PlaceStatusEngine.probeStatus(of: url, securityScoped: false) {
            case .allowed:
                settings.saveEntitledPlace(.downloads, at: url)
                downloadsAnswer = nil
            case .folderMissing:
                downloadsAnswer = .missing
            case .accessLost, .notSetUp:
                break
            }
        }
        let records = settings.rememberLastFolder ? settings.placeRecords : []
        downloadsEntitled = MacPlaces.isEntitled(records.last(where: { $0.kind == .downloads }))
        places = settings.places(probe: true)
    }

    /// Run a row's or a banner's button. `place` is nil for the "Another folder" row.
    func perform(_ action: MacPlaceAction, for place: ScanPlace?, settings: ScanSettings) {
        switch action {
        case .askMacOS, .askMacOSAgain:
            askForDownloads(settings)
        case .openSystemSettings:
            MacPlaces.openFilesAndFoldersSettings()
        case .allowInPanel, .allowAgainInPanel, .chooseFolder:
            let kind = place?.kind ?? .custom
            MacFolderPicker.allow(directoryURL: MacPlaces.panelDirectory(for: place),
                                  message: MacPlaces.panelMessage(for: place)) { url in
                guard let url else { return }
                // The row the person clicked is a claim, not a fact: saveBookmark records
                // the kind PlaceKind.infer allows, so a folder that is not Desktop never
                // becomes the Desktop row.
                settings.saveBookmark(for: url, kind: kind)
                self.refresh(settings)
            }
        }
    }

    /// Stop scanning a place. For Downloads the macOS permission itself stays until the
    /// person turns it off in System Settings; the row's tooltip says so.
    func remove(_ place: ScanPlace, settings: ScanSettings) {
        settings.forgetPlace(place)
        if place.kind == .downloads { downloadsAnswer = nil }
        refresh(settings)
    }

    /// Read ~/Downloads once. Under the Downloads entitlement that first read is what makes
    /// macOS show its Files and Folders question, and the read waits until it is answered,
    /// so it runs off the main thread: the app must not beach-ball while the person reads.
    private func askForDownloads(_ settings: ScanSettings) {
        guard !askingDownloads, let url = PlaceKind.downloads.startingURL else { return }
        askingDownloads = true
        Task {
            let status = await Task.detached(priority: .userInitiated) {
                PlaceStatusEngine.probeStatus(of: url, securityScoped: false)
            }.value
            self.askingDownloads = false
            switch status {
            case .allowed:
                self.downloadsAnswer = nil
                settings.saveEntitledPlace(.downloads, at: url)
            case .accessLost:
                // The person said no (or it was already off). Nothing is recorded; the row
                // says where to turn it on instead.
                self.downloadsAnswer = .refused
            case .folderMissing:
                self.downloadsAnswer = .missing
            case .notSetUp:
                break
            }
            self.refresh(settings)
        }
    }
}
