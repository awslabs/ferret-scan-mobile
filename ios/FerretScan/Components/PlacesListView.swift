// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import Combine
import SwiftUI
import UIKit

// The places list (issue #78, part 2): one row per place, each with its status and the ONE
// button that moves it forward, shared by the first-launch screen and Settings so the two
// can never disagree about what a status means.
//
// iOS only. The Photos row is a PhotoKit permission, and Allow opens the iOS Files screen
// (UIDocumentPickerViewController); the Mac has its own panel-based list. The rules every
// row follows live in PlacesFlow.swift, which both apps compile and test.
//
// WHY A ROW SAYS "Allow" AND NOT "Found": Apple gives an app no way to read Downloads,
// iCloud Drive or On My iPhone without the user confirming that folder once in the Files
// screen; `directoryURL` only makes the screen "try to start at" the folder
// (developer.apple.com/documentation/uikit/providing-access-to-directories). So every
// folder here is one the user allowed, and Allow is a single confirmation, not a search.

/// A request to show the Files screen for one place.
struct PlacePickerRequest: Identifiable {
    let id = UUID()
    /// The row the user tapped; nil for "Another folder…". Recorded through
    /// `ScanSettings.saveBookmark(for:kind:)`, which keeps a row from claiming a folder
    /// that is not that place.
    let kind: PlaceKind?
    /// Where the Files screen should try to open: a hint, never a grant.
    let start: URL?
    /// Another folder being allowed again: its old grant, dropped once the new one is kept.
    /// The store replaces an offered place's grant by kind, but another folder whose
    /// bookmark no longer resolves has nothing to match the new pick against, so fixing
    /// the row would otherwise leave a dead copy of it in the list.
    let replacing: ScanPlace?
}

/// The places as one screen shows them, and the actions on them.
///
/// Every screen that shows places owns one, and they keep each other current through
/// `Notification.Name.placesDidChange`: the grants live in ScanSettings' storage, which
/// publishes nothing when one is added or removed.
@MainActor
final class PlacesModel: ObservableObject {
    let settings: ScanSettings

    @Published private(set) var photos: PhotosPlaceState
    @Published private(set) var places: [ScanPlace]
    /// The Files screen to show; nil when none is up.
    @Published var picker: PlacePickerRequest?
    /// The place whose Allow was pressed last, so the hint under the list says where to
    /// look for THAT place, including after a Files screen the user cancelled.
    @Published private(set) var focus: PlaceKind?
    /// Set when a pick could not be kept, so a tap on Open that changed nothing does not
    /// read as success.
    @Published private(set) var problem: String?
    /// Set when a pick WAS kept but overlaps an existing place, so the user hears it at
    /// Allow time rather than finding the note in the list later. The grant has already
    /// happened by then — iOS completes it when the user taps Open in the Files screen,
    /// and the app cannot veto it there — so the catch is offered right after instead:
    /// `noticedPlace` is the kept place, and "Don't keep it" removes it in one tap.
    @Published private(set) var notice: String?
    @Published private(set) var noticedPlace: ScanPlace?

    /// What is left of an "Allow everything" walk, and whether one is running.
    private var walk: [PlaceStep] = []
    private var walking = false

    /// Keeps the list current when a setting changes (see `init`).
    private var settingsChange: AnyCancellable?

    init(settings: ScanSettings) {
        self.settings = settings
        self.photos = PlacesModel.currentPhotos()
        self.places = settings.places(probe: true)
        // Which rows the list has depends on Include subfolders (`listedPlaces`), and so
        // do the notes under them. That switch is on the same Settings screen as the
        // list, and this model publishes nothing when it is flipped, so the settings'
        // own change is passed on.
        settingsChange = settings.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    static func currentPhotos() -> PhotosPlaceState {
        switch PhotoLibraryAccess.current {
        case .granted: return .allowed
        case .notAsked: return .notAsked
        case .denied: return .denied
        }
    }

    /// While Keep access between launches is off nothing is kept, so a folder allowed now
    /// would be hidden at once (`places()` reports every folder as not set up).
    var canKeepFolders: Bool { settings.rememberLastFolder }

    var allowedCount: Int { PlacesFlow.allowedCount(photos: photos, places: places) }

    var hasAnySource: Bool {
        PlacesFlow.hasAnySource(photosAllowed: photos == .allowed, places: places)
    }

    /// The folder places the list has a row for: every place, without a Downloads row
    /// that has nothing to add because a scan already reads that folder
    /// (`PlacesFlow.isCoveredDownloads`). Worked out when it is read, from the settings
    /// as they are, so the row is back as soon as it has something to add.
    var listedPlaces: [ScanPlace] {
        PlacesFlow.listed(
            places,
            downloadsHomes: PlacesFlow.downloadsHomes(iCloudAvailable: PlaceAvailability.isICloudAvailable),
            recursive: settings.recursive)
    }

    /// Whether "Allow everything" has anything to ask.
    var canAllowMore: Bool {
        !PlacesFlow.allowEverythingSteps(photos: photos, places: listedPlaces,
                                         canKeepFolders: canKeepFolders).isEmpty
    }

    var attention: [PlaceAttention] { PlacesFlow.attention(photos: photos, places: places) }

    /// "Inside On My iPhone…" for a place another allowed place already covers.
    func overlapNote(for place: ScanPlace) -> String? {
        PlacesFlow.overlapNote(for: place, in: places,
                               recursive: settings.recursive,
                               includeHidden: settings.includeHidden)
    }

    /// The line under the list; nil while no folder row offers Allow or Allow again.
    var hint: String? {
        PlacesFlow.hint(focus: focus,
                        foldersToAllow: listedPlaces.contains { PlacesFlow.actionTitle(for: $0.status) != nil })
    }

    /// Re-read every status. Probing reads each granted folder's top level once, which is
    /// the only way to tell "allowed" from "access lost" (PlaceStatusEngine).
    func refresh() {
        let currentPhotos = PlacesModel.currentPhotos()
        if currentPhotos != photos { photos = currentPhotos }
        let currentPlaces = settings.places(probe: true)
        if currentPlaces != places { places = currentPlaces }
    }

    private func announce() {
        NotificationCenter.default.post(name: .placesDidChange, object: self)
    }

    /// iOS's own Photos question. Asked only while it can still be asked: iOS does not ask
    /// twice, which is why a refused permission offers Open Settings instead.
    func askForPhotos() async {
        focus = .photos
        _ = await PhotoLibraryAccess.request()
        refresh()
        announce()
    }

    /// Allow or Allow again: the Files screen at the folder itself when it still resolves,
    /// else at the place's usual location (`ScanPlace.reaskURL`).
    func allow(_ place: ScanPlace) {
        guard canKeepFolders else { return }
        focus = place.kind
        problem = nil
        notice = nil
        noticedPlace = nil
        let replacing: ScanPlace? = (place.kind == .custom && place.status.needsAttention) ? place : nil
        picker = PlacePickerRequest(kind: place.kind, start: place.reaskURL, replacing: replacing)
    }

    /// "Another folder…": the Files screen with no starting hint.
    func chooseAnotherFolder() {
        guard canKeepFolders else { return }
        focus = .custom
        problem = nil
        notice = nil
        noticedPlace = nil
        picker = PlacePickerRequest(kind: nil, start: nil, replacing: nil)
    }

    /// "Don't keep it" on the overlap notice: forget the pick the notice is about.
    func removeNoticedPick() {
        guard let place = noticedPlace else { return }
        remove(place)
    }

    func remove(_ place: ScanPlace) {
        notice = nil
        noticedPlace = nil
        settings.forgetPlace(place)
        refresh()
        announce()
    }

    /// The Files screen returned: keep what was picked (nil when cancelled), then close it.
    /// The next step of an "Allow everything" walk starts from `pickerDismissed()`, once
    /// this screen is gone; UIKit will not present the next one while this one is still
    /// animating away.
    func pickerFinished(_ url: URL?, for request: PlacePickerRequest) {
        if let url { keep(url, for: request) }
        picker = nil
    }

    func pickerDismissed() {
        continueWalk()
    }

    private func keep(_ url: URL, for request: PlacePickerRequest) {
        // Apple's directory-access guidance starts the picked URL's security scope before
        // making its bookmark and stops it afterwards.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // saveBookmark keeps nothing, silently, when iOS will not make the bookmark. Check
        // first so the list can say so instead of looking as if Open worked.
        guard PlaceGrantResolver.bookmarkData(for: url) != nil else {
            problem = "Ferret Scan couldn't keep access to that folder. Try again, or choose another folder."
            return
        }
        settings.saveBookmark(for: url, kind: request.kind)
        if let old = request.replacing, old.addedAt != nil {
            settings.forgetPlace(old)
        }
        problem = nil
        refresh()
        // Say at Allow time when this folder overlaps a place that is already allowed
        // (either direction), instead of leaving it to the row notes in the list.
        if let added = places.first(where: { place in
            place.url.map { PlaceGrantResolver.sameFolder($0, url) } ?? false
        }) {
            notice = PlacesFlow.grantOverlapNotice(for: added, in: places,
                                                   recursive: settings.recursive,
                                                   includeHidden: settings.includeHidden)
            noticedPlace = notice == nil ? nil : added
        }
        announce()
    }

    /// "Allow everything": each prompt in turn, Photos first, then every folder place that
    /// is not allowed. A cancelled Files screen just moves on to the next one. Kept
    /// deliberately simple: a queue, consumed one prompt at a time.
    func allowEverything() {
        walk = PlacesFlow.allowEverythingSteps(photos: photos, places: listedPlaces,
                                               canKeepFolders: canKeepFolders)
        walking = !walk.isEmpty
        continueWalk()
    }

    private func continueWalk() {
        guard walking else { return }
        guard !walk.isEmpty else {
            walking = false
            return
        }
        let step = walk.removeFirst()
        switch step {
        case .photos:
            Task {
                await askForPhotos()
                continueWalk()
            }
        case .folder(let planned):
            // Re-read the row: an earlier pick in this walk can have allowed it already
            // (opening iCloud Drive from the Downloads prompt, for instance), or have
            // left it with nothing to add, so that it has no row any more (Downloads,
            // once iCloud Drive and On My iPhone were both allowed).
            guard let current = listedPlaces.first(where: { $0.id == planned.id }),
                  current.status != .allowed, canKeepFolders else {
                continueWalk()
                return
            }
            allow(current)
        }
    }
}

/// The rows of the places list, for a `List` or `Form` section: Photos, each folder
/// place, "Another folder…", and (optionally) "Allow everything".
///
/// Rows only. The host attaches `.placesFlow(model)` once, which presents the Files
/// screen and keeps the statuses fresh, and puts `PlacesFootnote` in the section footer.
struct PlacesListView: View {
    @ObservedObject var model: PlacesModel
    /// Settings shows "Allow everything" as a row; the first-launch screen puts it in its
    /// bottom bar instead, as the screen's main action.
    var showsAllowEverything = true
    /// Settings lists the places covered without asking (the app's own folder); the
    /// first-launch screen asks only about places that NEED an answer.
    var showsAutoMapped = true
    @Environment(\.openURL) private var openURL

    // MARK: - A row at an accessibility text size

    /// Whether a row's button (Allow, Allow again, Remove, Choose, Open Settings) goes
    /// under the row's text and not beside it: at the five accessibility text sizes.
    ///
    /// Beside the text, the button and the text share the row's width at every size. At
    /// the second accessibility size, on a phone, neither had enough: "iCloud Drive" was
    /// drawn as "iCloud Dr…" and "On My iPhone" as "On My iP…", and the button's own word
    /// was split over two lines ("Re-" and "move", "Choos" and "e"). Seen on the iPhone
    /// simulator (2026-12-11). Under the text the button costs a line, and the text and
    /// the button each have the row's width.
    ///
    /// The standard sizes keep the button beside the text: the row is as it was.
    ///
    /// The same rule as a finding row's badges (`FindingRow.badgesGoUnderTheText`).
    /// Exposed (not private) for the same reason: a unit test cannot read a view's body,
    /// so the choice has to be readable from outside the view (PlaceRowTextSizeTests).
    static func buttonGoesUnderTheText(at size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }

    /// How many lines a row's name may take: one at a standard size, as it was, and as
    /// many as it needs at an accessibility size (nil is no limit).
    ///
    /// A folder the user chose is named by the folder's own name, which can be any
    /// length, and at an accessibility size a line holds few letters. One line there
    /// cuts the name, which is all that tells two chosen folders apart.
    ///
    /// Exposed (not private) for the same reason as `buttonGoesUnderTheText`.
    static func titleLineLimit(at size: DynamicTypeSize) -> Int? {
        size.isAccessibilitySize ? nil : 1
    }

    /// The largest text size a row's icon grows to: the largest of the standard sizes.
    /// The text goes on growing.
    ///
    /// The icon has a column 28 points wide and grows with the text. At the second
    /// accessibility size the Photos icon was drawn wider than its column, as far as the
    /// row's text. Seen on the iPhone simulator (2026-12-11). It stops at the last size
    /// at which the row is drawn as it was.
    ///
    /// Exposed (not private) for the same reason as `buttonGoesUnderTheText`.
    static let largestIconSize: DynamicTypeSize = .xxxLarge

    var body: some View {
        photosRow
        ForEach(model.listedPlaces.filter { showsAutoMapped || $0.kind != .appFolder }) { place in
            folderRow(place)
        }
        anotherFolderRow
        if showsAllowEverything && model.canAllowMore {
            Button {
                model.allowEverything()
            } label: {
                Label("Allow everything", systemImage: "checkmark.circle")
            }
            .accessibilityIdentifier("AllowEverything")
        }
    }

    private var photosRow: some View {
        PlaceRow(icon: PlaceKind.photos.icon, title: PlaceKind.photos.title,
                 detail: PlaceKind.photos.detail,
                 status: PlacesFlow.photosStatusLabel(model.photos),
                 tone: photosTone, statusID: "photos") {
            if let title = PlacesFlow.photosActionTitle(model.photos) {
                Button(title) {
                    if model.photos == .denied {
                        openSettings()
                    } else {
                        Task { await model.askForPhotos() }
                    }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("PlaceAction-photos")
            }
        }
    }

    private var photosTone: PlaceTone {
        switch model.photos {
        case .allowed: return .good
        case .notAsked: return .neutral
        case .denied: return .attention
        }
    }

    @ViewBuilder
    private func folderRow(_ place: ScanPlace) -> some View {
        let row = PlaceRow(icon: place.kind.icon, title: PlacesFlow.title(of: place),
                           detail: PlacesFlow.detail(of: place), status: place.status.label,
                           tone: PlaceTone(place.status), statusID: place.id,
                           overlapNote: model.overlapNote(for: place)) {
            if let title = PlacesFlow.actionTitle(for: place.status) {
                Button(title) { model.allow(place) }
                    .buttonStyle(.bordered)
                    .disabled(!model.canKeepFolders)
                    .accessibilityIdentifier("PlaceAction-\(place.id)")
            } else if PlacesFlow.canRemove(place) {
                // An allowed row has nothing to allow, so its slot shows the way OUT.
                // Swipe and long-press also work, but nothing on screen said so, and a
                // permission a user cannot see how to take back reads as a trap.
                Button("Remove", role: .destructive) { model.remove(place) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("PlaceRemove-\(place.id)")
            }
        }
        if PlacesFlow.canRemove(place) {
            // Swipe in a list; a long press anywhere else (and for VoiceOver, both are
            // exposed as actions).
            row
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    removeButton(place)
                }
                .contextMenu {
                    removeButton(place)
                }
        } else {
            row
        }
    }

    private func removeButton(_ place: ScanPlace) -> some View {
        Button(role: .destructive) {
            model.remove(place)
        } label: {
            Label("Remove", systemImage: "trash")
        }
    }

    private var anotherFolderRow: some View {
        PlaceRow(icon: PlaceKind.custom.icon, title: "Another folder…",
                 detail: PlaceKind.custom.detail, status: nil, tone: .neutral,
                 statusID: "another") {
            // Same identifier as the "Add a Folder" button this replaces: it is still the
            // one control that grants a folder of the user's own choosing.
            Button("Choose") { model.chooseAnotherFolder() }
                .buttonStyle(.bordered)
                .disabled(!model.canKeepFolders)
                .accessibilityIdentifier("AddFolder")
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}

/// The section footer that goes with `PlacesListView`: where to look for the place being
/// allowed, why the folder rows are off when nothing may be kept, and a pick that failed.
struct PlacesFootnote: View {
    @ObservedObject var model: PlacesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if let notice = model.notice {
                Label(notice, systemImage: "square.on.square")
                    .accessibilityIdentifier("PlacesNotice")
                if model.noticedPlace != nil {
                    Button("Don't keep it", role: .destructive) { model.removeNoticedPick() }
                        .font(.caption.weight(.semibold))
                        .accessibilityIdentifier("PlacesNoticeRemove")
                }
            }
            if !model.canKeepFolders {
                Text(PlacesFlow.keepAccessOffNote)
            }
            if let hint = model.hint {
                Text(hint)
                    .accessibilityIdentifier("PlacesHint")
            }
        }
    }
}

/// Presents the Files screen for a model's picker requests and keeps its statuses fresh:
/// on appear, whenever the app returns to the foreground (a grant can be revoked in
/// Settings, a folder deleted, iCloud signed out, all while Ferret Scan is in the
/// background), and when another screen changed the grants. Attach once per host.
struct PlacesFlowModifier: ViewModifier {
    @ObservedObject var model: PlacesModel
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { model.refresh() }
            .onChange(of: scenePhase) { phase in
                if phase == .active { model.refresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .placesDidChange)) { note in
                // The model that posted has already refreshed.
                if (note.object as? PlacesModel) !== model { model.refresh() }
            }
            .sheet(item: $model.picker, onDismiss: { model.pickerDismissed() }) { request in
                FolderPicker(startingAt: request.start) { url in
                    model.pickerFinished(url, for: request)
                }
                .ignoresSafeArea()
            }
    }
}

extension View {
    /// The Files screen and status refresh for a places screen. See PlacesFlowModifier.
    func placesFlow(_ model: PlacesModel) -> some View {
        modifier(PlacesFlowModifier(model: model))
    }
}

/// The colour of a status chip.
private enum PlaceTone {
    case good, attention, neutral

    init(_ status: PlaceStatus) {
        switch status {
        case .allowed: self = .good
        case .accessLost, .folderMissing: self = .attention
        case .notSetUp: self = .neutral
        }
    }

    var color: Color {
        switch self {
        case .good: return .green
        case .attention: return .orange
        case .neutral: return .secondary
        }
    }
}

/// One row: icon, name, the line under it, the status chip, and the row's one button.
private struct PlaceRow<Action: View>: View {
    let icon: String
    let title: String
    let detail: String
    let status: String?
    let tone: PlaceTone
    let statusID: String
    /// Set when another allowed place already covers this folder (RootOverlap), so the
    /// user can see why its files are not scanned twice.
    let overlapNote: String?
    let action: () -> Action

    init(icon: String, title: String, detail: String, status: String?, tone: PlaceTone,
         statusID: String, overlapNote: String? = nil,
         @ViewBuilder action: @escaping () -> Action) {
        self.icon = icon
        self.title = title
        self.detail = detail
        self.status = status
        self.tone = tone
        self.statusID = statusID
        self.overlapNote = overlapNote
        self.action = action
    }

    /// The text size in use. It decides where the button goes and how many lines the
    /// name may take (`PlacesListView.buttonGoesUnderTheText`, `titleLineLimit`).
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tint)
                // The icon stops growing where it stops fitting its column
                // (`PlacesListView.largestIconSize`).
                .dynamicTypeSize(...PlacesListView.largestIconSize)
                .frame(width: 28)
                .accessibilityHidden(true)
            // A non-default button style on purpose, in both places: with the default
            // style a List row turns its whole width into the button.
            if PlacesListView.buttonGoesUnderTheText(at: dynamicTypeSize) {
                // An accessibility text size: the button goes under the text, and each
                // has the row's width (`PlacesListView.buttonGoesUnderTheText`).
                VStack(alignment: .leading, spacing: 8) {
                    rowText
                    action()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                rowText
                Spacer(minLength: 8)
                action()
            }
        }
        .padding(.vertical, 2)
    }

    /// The row's text: the name, the line under it, the status chip, and the note about
    /// a place that already covers this one.
    private var rowText: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .lineLimit(PlacesListView.titleLineLimit(at: dynamicTypeSize))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let status = status {
                StatusChip(text: status, tone: tone)
                    .accessibilityIdentifier("PlaceStatus-\(statusID)")
            }
            if let overlapNote {
                Label(overlapNote, systemImage: "square.on.square")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("PlaceOverlap-\(statusID)")
            }
        }
    }
}

private struct StatusChip: View {
    let text: String
    let tone: PlaceTone

    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tone.color.opacity(0.15), in: Capsule())
            .foregroundStyle(tone.color)
    }
}
#endif
