// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import PhotosUI
import WidgetKit
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

/// "Scan Photos" as a MODAL flow (the iOS sheet): owns the scan state for the
/// lifetime of the presentation and renders the shared content.
///
/// iOS ONLY, and compiled out of the Mac target on purpose. macOS hosts
/// `PhotoScanContent` directly in the main window (MacRootView's `.photos`
/// section) because a macOS sheet renders no window toolbar. Leaving this type
/// available there left the modal route one line away — and it had already been
/// reintroduced accidentally from Home, along with a SECOND scanner and its own
/// duplicate results. The guard makes "exactly one macOS host" a compile-time
/// fact instead of something a UI test has to catch.
#if os(iOS)
struct PhotoScanView: View {
    @ObservedObject var settings: ScanSettings
    @ObservedObject var insightsStore: InsightsStore
    @StateObject private var scanner = PhotoOCRScanner()
    /// The SHARED results view model, passed in rather than created here.
    ///
    /// This sheet used to own a private `ScanViewModel`, so a photo scan wrote its results
    /// into a model that was destroyed with the sheet — the Scan tab behind it still showed
    /// whatever folder was loaded, and the photos the user had just scanned existed nowhere
    /// afterwards. Writing into the shared model is what makes "Scan Photos" land on photo
    /// results, the same way "Scan a Folder" lands on folder results.
    @ObservedObject var resultsVM: ScanViewModel

    var body: some View {
        PhotoScanContent(settings: settings, insightsStore: insightsStore,
                         scanner: scanner, dashboardVM: resultsVM, isModal: true)
    }
}
#endif

/// "Scan Photos" flow: pick images (screenshots, photos of documents), OCR them
/// on-device, and run the engine's validators over the extracted text.
///
/// `isModal` distinguishes the two hosts: iOS presents this in a sheet (a Done
/// button dismisses it), while macOS renders it as a main-window sidebar section
/// (no Done — the window's own chrome and the sidebar are the way out, and the
/// toolbar actually renders, which a macOS sheet's never does).
struct PhotoScanContent: View {
    @ObservedObject var settings: ScanSettings
    @ObservedObject var insightsStore: InsightsStore
    @ObservedObject var scanner: PhotoOCRScanner
    @ObservedObject var dashboardVM: ScanViewModel
    var isModal: Bool = true
    /// Set by the host when a command asked to PICK images right now (File ▸ Scan
    /// Photos…, the Dock item). Consumed here by opening the image panel, so the
    /// menu item honours its ellipsis instead of just selecting the section — which
    /// made it an exact duplicate of View ▸ Photos.
    var pickRequested: Binding<Bool>? = nil
    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var viewingPhoto: PhotoResult?
    @State private var showingDashboard = false
    @State private var exportItems: [Any]?
    @State private var showingExportChooser = false
    /// Set when the report file could not be written; drives the failure alert.
    @State private var reportWriteError: ReportWriteError?
    /// A reveal-everything pass is in flight (each photo re-derives from its
    /// cached OCR text), so the toolbar toggle can show progress.
    @State private var isRevealingAll = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings

    /// macOS in-window push navigation. A photo's findings drill in as a PUSH
    /// (with a back button), exactly like the folder scan pushes FileFindingsView
    /// — not a nested sheet. (Scan Photos desktop parity, docs/macos-design.md.)
    @State private var macPath: [PhotoRoute] = []
    private enum PhotoRoute: Hashable { case detail(PhotoResult.ID) }
    #endif

    private var totalFindings: Int { scanner.totalFindings }

    /// Whether a scan has been attempted (matches the body's results-vs-empty
    /// condition) — gates the overflow menu, which is meaningless before any scan.
    private var scanAttempted: Bool {
        !scanner.results.isEmpty || scanner.scannedCount > 0 || scanner.noTextCount > 0
    }

    /// Every finding in every scanned photo is currently revealed — drives the
    /// toolbar toggle's Reveal All / Hide All label.
    private var allRevealed: Bool {
        !scanner.results.isEmpty && scanner.results.allSatisfy { photo in
            (scanner.shownByPhoto[photo.id]?.count ?? 0) == photo.findings.findings.count
        }
    }

    /// Reveal across ALL photos. Re-derives raw values from each photo's cached
    /// OCR text (the same path the per-photo reveal uses), so nothing extra is
    /// retained and backgrounding still re-masks everything.
    private func revealEverything() {
        isRevealingAll = true
        Task {
            for photo in scanner.results {
                await scanner.revealAll(photo)
            }
            isRevealingAll = false
        }
    }

    /// Findings currently DISPLAYED across every photo — the set the AI is
    /// allowed to judge (masked values are never sent to the model).
    private var revealedFindingCount: Int {
        scanner.results.reduce(0) { $0 + (scanner.shownByPhoto[$1.id]?.count ?? 0) }
    }

    /// How many of those already carry an AI verdict.
    private var aiCheckedCount: Int {
        scanner.results.reduce(0) { acc, photo in
            acc + (scanner.shownByPhoto[photo.id]?.filter {
                scanner.aiVerdict(photo, index: $0) != nil
            }.count ?? 0)
        }
    }

    /// Scan-wide AI second opinion, shown ONLY while values are revealed.
    ///
    /// The reveal gate is the rule the whole app follows (iOS included): the model
    /// may only ever see values the user has explicitly revealed, so the control
    /// appears on reveal and disappears again when values are hidden. An earlier
    /// attempt at making this discoverable put a always-visible row here whose
    /// action performed the reveal — that inverted the gate, unmasking values as a
    /// side effect of asking for an AI check. Discoverability comes from the
    /// toolbar's Reveal All instead, which is the explicit, honest step.
    @ViewBuilder
    private var aiSection: some View {
        if totalFindings > 0 && revealedFindingCount > 0 {
            Section {
                if scanner.capabilityAvailable {
                    AIDoubleCheckRow(
                        checkedCount: aiCheckedCount,
                        totalCount: revealedFindingCount,
                        isVerifying: scanner.isVerifyingAI,
                        undoNoun: "scan",
                        onCheck: verifyEverythingWithAI,
                        onUndo: undoAllAIVerdicts,
                        progress: scanner.aiProgress)
                } else if scanner.aiEnabledInSettings {
                    AIUnavailableNote(capability: scanner.aiCapability)
                }
            }
        }
    }

    /// Double-check every photo that has revealed values.
    private func verifyEverythingWithAI() {
        Task {
            for photo in scanner.results where scanner.anyShown(photo) {
                await scanner.verifyWithAI(photo)
            }
        }
    }

    /// Revert every AI adjustment in this scan.
    private func undoAllAIVerdicts() {
        for photo in scanner.results { scanner.clearAIVerdicts(photo) }
    }

    /// The grey sub-line under the photo results summary.
    private var photoSummaryLine: String {
        let read = scanner.scannedCount
        let none = scanner.noTextCount
        if read == 0 {
            return none == 1 ? "The photo had no readable text"
                             : "\(none) photos had no readable text"
        }
        var s = "Read text from \(pluralized(read, "photo"))"
        if none > 0 { s += " · \(none) had no text" }
        return s
    }

    var body: some View {
        navigationContainer {
            Group {
                if scanner.isScanning {
                    scanningState
                } else if !scanner.results.isEmpty || scanner.scannedCount > 0 || scanner.noTextCount > 0 {
                    // Show results whenever a scan was ATTEMPTED — including when no
                    // photo had readable text — so the user gets the "N had no text"
                    // summary instead of being dropped back on the empty state.
                    resultsList
                } else {
                    emptyState
                }
            }
            .navigationTitle("Scan Photos")
            .ferretInlineTitle()
            // Every detector is off → nothing to scan for. Surface it instead of a
            // confusing "no text found" result. (No Settings jump here — Settings is
            // reached from the other tabs; a clear message is enough.)
            .alert("No detectors enabled",
                   isPresented: Binding(get: { scanner.scanBlockedMessage != nil },
                                        set: { if !$0 { scanner.scanBlockedMessage = nil } })) {
                #if os(macOS)
                // macOS has a real Settings scene (⌘,) — offer it, exactly as the
                // folder scan's twin of this alert does.
                Button("Open Settings") { scanner.scanBlockedMessage = nil; openSettings() }
                #endif
                Button("OK", role: .cancel) { scanner.scanBlockedMessage = nil }
            } message: {
                Text("All detectors are turned off, so there’s nothing to scan for. Enable at least one detector in Settings.")
            }
            .toolbar {
                // Reveal / Hide all values across every scanned photo — the same
                // top-right affordance the folder scan's file detail has
                // (FileFindingsView), which the photo list was missing entirely.
                if !scanner.results.isEmpty {
                    ToolbarItem(placement: .ferretTrailing) {
                        Button {
                            if allRevealed { scanner.maskAll() } else { revealEverything() }
                        } label: {
                            if isRevealingAll {
                                ProgressView()
                            } else {
                                Label(allRevealed ? "Hide All" : "Reveal All",
                                      systemImage: allRevealed ? "eye.slash" : "eye")
                            }
                        }
                        .accessibilityIdentifier("Reveal")
                        .help(allRevealed ? "Hide all revealed values"
                                          : "Reveal the actual values in every photo")
                    }
                }
                ToolbarItem(placement: .ferretLeading) {
                    // Overflow menu, parity with the folder scan's ellipsis menu:
                    // Export the results and Reset the scan. Only shown once a scan
                    // has been attempted (nothing to act on before that).
                    if scanAttempted {
                        Menu {
                            if totalFindings > 0 {
                                Button {
                                    showingDashboard = true
                                } label: {
                                    Label("Dashboard", systemImage: "gauge.with.dots.needle.33percent")
                                }
                                Button {
                                    showingExportChooser = true
                                } label: {
                                    Label("Export Report", systemImage: "square.and.arrow.up")
                                }
                                Divider()
                            }
                            Button(role: .destructive) {
                                scanner.resetScan()
                            } label: {
                                Label("Reset Scan", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("More options")
                    }
                }
                // Only a MODAL host needs a dismiss control. As a macOS sidebar
                // section there is nothing to dismiss — the sidebar is the way out.
                if isModal {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .exportFormatChooser(isPresented: $showingExportChooser) { format in
                // Export the photo dashboard's data (same source the dashboard
                // reads), so the report matches what the user sees.
                do {
                    exportItems = try ReportGenerator.items(
                        format: format, folderName: dashboardVM.folderName,
                        documents: dashboardVM.documents, findingsByPath: dashboardVM.findingsByPath,
                        sensitivity: scanner.sensitivity,
                        listingNotice: dashboardVM.listingTruncatedNotice)
                } catch {
                    // No file was written, so there is nothing to share: say so.
                    reportWriteError = ReportWriteError(error)
                }
            }
            .reportWriteFailureAlert($reportWriteError)
            // Present the share sheet imperatively via UIKit, NOT a nested .sheet:
            // this view is itself a sheet and already hosts .fullScreenCover(s); a
            // sibling .sheet collides with them and tears this whole view down when
            // the dashboard cover presents (see the note above showingDashboard).
            // .shareSheet presents on the UIKit side, so it can't contend for this
            // host's SwiftUI presentation slot. It clears exportItems (and cleans up
            // the temp report) when sharing ends.
            .shareSheet(items: $exportItems)
            .onChange(of: pickedItems) { items in
                guard !items.isEmpty else { return }
                scanner.insightsStore = insightsStore   // for explicit AI verify/undo syncs
                scanner.configure(checks: settings.enabledChecks,
                                  sensitivity: settings.sensitivity,
                                  allDetectorsDisabled: settings.allDetectorsDisabled)
                scanner.scan(items: items)
                pickedItems = []
            }
            #if DEBUG
            // UI-test hook: with -seedPhotos, inject synthetic scanned results (the
            // out-of-process PhotosPicker can't be driven by XCUITest). This runs
            // the same completion path a real scan does — dashboard present, Insights
            // record — so the photo flow (incl. the results-not-Home regression) is
            // testable. Inert without the flag / in Release.
            .onAppear {
                guard LaunchOptions.seedPhotos else { return }
                scanner.insightsStore = insightsStore
                scanner.configure(checks: settings.enabledChecks,
                                  sensitivity: settings.sensitivity,
                                  allDetectorsDisabled: settings.allDetectorsDisabled)
                scanner.seedDebugResults()
            }
            #endif
            .onChange(of: scanner.isScanning) { scanning in
                // When a scan finishes, feed the shared scan state + Insights, then
                // present the dashboard FROM HERE so its Done returns to the photo
                // results (letting the user pick more images) — not the folder view.
                // Record whenever any photo was actually read (even if clean), so a
                // clean re-scan correctly LOWERS current exposure + refreshes the
                // badge/widget instead of leaving a stale count behind.
                guard !scanning, scanner.scannedCount > 0 else { return }
                let findings = scanner.results.map(\.findings)
                // Load into the DEDICATED dashboard VM (not the shared folder vm).
                // Reveal needs the OCR text, which only this scanner holds — so the
                // shared model gets a provider pointing at it. Without this, photo rows in
                // the shared results list can never unmask: the device-scan route installed
                // one, the manual "Scan Photos" route did not, so the same photo finding
                // was revealable or not depending on how it was scanned.
                //
                // Captures the scanner strongly on purpose: the provider is called later,
                // when a row is tapped, and must outlive this scan.
                dashboardVM.photoRevealProvider = { [scanner] path in
                    await scanner.revealedFindings(forPath: path)
                }

                dashboardVM.photoRemaskHandler = { [scanner] in scanner.maskAllRevealed() }
                // The same for the picture, so a photo row shows its photo in the shared
                // results whichever route scanned it.
                dashboardVM.photoPictureProvider = { [scanner] path in
                    scanner.pictures(forPath: path)
                }
                dashboardVM.loadExternalResults(sourceName: "Photos", results: findings,
                                                 totalScanned: scanner.scannedCount,
                                                 cleanNames: scanner.cleanLabels,
                                                 scannedWith: scanner.detectionOptions)
                // Honor the save-scan-history opt-out (privacy): skip persisting.
                if settings.saveScanHistory {
                    insightsStore.recordScan(
                        folderPath: PhotoOCRScanner.insightsFolderPath, folderName: "Photos",
                        totalFiles: scanner.scannedCount, findingsByPath: dashboardVM.findingsByPath)
                }
                // Keep badge + widget in sync with current exposure (matches Home).
                NotificationManager.setBadge(insightsStore.currentExposure.total)
                WidgetData.write(insightsStore.makeWidgetData())
                WidgetCenter.shared.reloadAllTimelines()
                settings.lastScanDate = Date()
                // Only surface the dashboard when there's something to show; a clean
                // scan stays on the results list ("No sensitive data found").
                #if os(iOS)
                #if DEBUG
                // -openFirstPhoto (+ -revealPhotos) on iOS as well, so a PARITY test
                // can reach the photo detail deterministically on both platforms.
                // This hook existed only in the macOS branch, which made the shared
                // suite fail on iOS for a reason unrelated to the rule under test.
                if LaunchOptions.openFirstPhoto, let first = scanner.results.first {
                    if LaunchOptions.revealPhotos {
                        Task {
                            // A reveal that resolves while the scene is inactive is
                            // dropped by design; a test run moves focus around, so
                            // pin it for this DEBUG-only hook or the reveal silently
                            // no-ops and the test looks like a product failure.
                            scanner.sceneActive = true
                            await scanner.revealAll(first)
                            viewingPhoto = first
                        }
                    } else {
                        viewingPhoto = first
                    }
                    return   // don't also auto-present the dashboard over it
                }
                #endif
                // iOS: present as a full-screen cover (not a nested sheet — those
                // conflict with this view's own sheet presentation). Its Done
                // returns here to the photo results so the user can scan more.
                if !scanner.results.isEmpty { showingDashboard = true }
                #else
                // macOS: do NOT auto-present the Dashboard over the sheet — that
                // reads as an unexpected extra window. Land on the results list
                // (like the folder scan lands on its Table); the summary banner
                // opens the Dashboard on tap.
                #if DEBUG
                // -openFirstPhoto (+ -revealPhotos): drive the seeded flow into the
                // pushed-detail / revealed states so transitions can be screenshot-
                // verified without UI scripting (which requires Accessibility).
                if LaunchOptions.openFirstPhoto, let first = scanner.results.first,
                   macPath.isEmpty {
                    if LaunchOptions.revealPhotos {
                        Task {
                            scanner.sceneActive = true   // see the iOS hook above
                            await scanner.revealAll(first)
                            macPath.append(.detail(first.id))
                        }
                    } else {
                        macPath.append(.detail(first.id))
                    }
                }
                #endif
                #endif
            }
            .ferretFullScreenCover(isPresented: $showingDashboard) {
                // A scan narrowed by disabled detectors or hidden low-confidence
                // findings must never read as a full one (the folder dashboard already
                // discloses this). The dashboard writes the line from what these photos
                // were scanned with, which the load above handed over.
                DashboardView(vm: dashboardVM, detectorCount: settings.allChecks.count)
            }
            .onChange(of: scanner.aiVerdicts) { _ in syncAIVerdictsToDashboard() }
            #if os(macOS)
            .onAppear { consumePickRequest() }
            .onChange(of: pickRequested?.wrappedValue ?? false) { _ in consumePickRequest() }
            #endif
            #if os(iOS)
            .ferretFullScreenCover(item: $viewingPhoto) { photo in
                PhotoDetailView(photo: photo, scanner: scanner)
            }
            #else
            // Accept dropped images ANYWHERE on the photo surface, not only on the
            // pre-scan empty state: the folder scan accepts a drop across its whole
            // surface, and after the first scan this was the only door that closed.
            .dropDestination(for: URL.self) { urls, _ in
                let images = urls.filter { isImageFile($0) }
                guard !images.isEmpty else { return false }
                configureAndScan(fileURLs: images)
                return true
            }
            // macOS: a photo's findings + source image are a PUSHED destination
            // (in-window, back button) — the same navigation model the folder scan
            // uses for FileFindingsView, instead of a nested sheet.
            .navigationDestination(for: PhotoRoute.self) { route in
                switch route {
                case .detail(let id):
                    if let photo = scanner.results.first(where: { $0.id == id }) {
                        PhotoDetailView(photo: photo, scanner: scanner, embedInStack: false)
                    }
                }
            }
            #endif
            .onChange(of: scenePhase) { phase in
                // Track foreground state so a reveal that lands after we background
                // drops its raw values instead of caching them.
                scanner.sceneActive = (phase == .active)
                // Drop revealed raw values when backgrounding so no revealed
                // secret is retained while the app is suspended.
                if phase != .active { scanner.maskAll() }
            }
            .onDisappear {
                // Leaving the photo scan: drop revealed raw values from memory.
                scanner.maskAll()
            }
            #if os(iOS)
            .overlay {
                // Screen-capture / app-switcher protection: this sheet sits ABOVE
                // ContentView's blur, so it needs its own opaque cover when the app
                // leaves the foreground (the moment iOS snapshots for the switcher).
                // macOS has no switcher snapshot — its protections are the
                // AppLifecycle re-mask + NSWindow.sharingType (design §5.2).
                if scenePhase != .active {
                    ZStack {
                        Color.ferretBackground
                        Image(systemName: "photo.badge.magnifyingglass")
                            .font(.system(size: 48))
                            .foregroundStyle(.secondary)
                    }
                    .ignoresSafeArea()
                }
            }
            #endif
        }
    }

    /// Host the flow in a NavigationStack. On macOS the stack is PATH-DRIVEN so a
    /// photo's findings can PUSH in-window (back button) rather than open a nested
    /// sheet — mirroring the folder scan's file-findings navigation. iOS keeps the
    /// implicit stack (it drills into the detail via a full-screen cover instead).
    @ViewBuilder
    private func navigationContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(macOS)
        NavigationStack(path: $macPath) { content() }
        #else
        NavigationStack { content() }
        #endif
    }

    /// Bridge the photo scanner's AI verdicts (keyed "<photoUUID>#<index>") into
    /// the dashboard VM's overlay (keyed "<path>#<finding.id>") so the photo
    /// Dashboard's counts / threat gauge / File Health reflect AI rankings, just
    /// like the folder dashboard.
    ///
    /// This is the IN-MEMORY dashboard bridge only. It runs on every verdict change
    /// — including the hygiene drops (mask/background/leave) that set aiVerdicts to
    /// empty — so it must NOT touch persisted Insights: that push is owned by the
    /// scanner and happens only on an explicit verify/undo (see
    /// PhotoOCRScanner.syncEffectiveToInsights), so leaving the screen can't
    /// silently revert AI-adjusted history.
    private func syncAIVerdictsToDashboard() {
        var mapped: [String: AIVerdict] = [:]
        for photo in scanner.results {
            let path = photo.findings.path
            for (idx, f) in photo.findings.findings.enumerated() {
                if let v = scanner.aiVerdict(photo, index: idx) {
                    mapped[f.qualifiedID(inFileAt: path)] = v   // must match ScanViewModel.aiKey
                }
            }
        }
        dashboardVM.aiVerdicts = mapped
    }

    // MARK: - States

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.badge.magnifyingglass")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text("Scan photos for sensitive data")
                .font(.headline)
            #if os(macOS)
            Text("Screenshots and photos of documents often contain sensitive text — bank details, ID numbers, one-time login codes. Text is read on your device and never leaves your Mac.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            #else
            Text("Screenshots and photos of documents often contain sensitive text — bank details, ID numbers, one-time login codes. Text is read on your device and never leaves it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            #endif

            #if os(macOS)
            // Mac-native primary inputs (design §4 §2.3.1): screenshots live on
            // the Desktop as FILES, so the open panel + drag-and-drop lead;
            // the Photos-library picker stays as the secondary source. All
            // three are doors into the same OCR→scan pipeline.
            VStack(spacing: 12) {
                Button {
                    chooseImageFiles()
                } label: {
                    Label("Choose Image Files…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                PhotosPicker(selection: $pickedItems, maxSelectionCount: 100,
                             selectionBehavior: .ordered, matching: .images) {
                    Label("Choose from Photos", systemImage: "photo.on.rectangle.angled")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Text("…or drop images here")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            #else
            PhotosPicker(selection: $pickedItems, maxSelectionCount: 100,
                         selectionBehavior: .ordered, matching: .images) {
                Label("Choose Photos", systemImage: "photo.on.rectangle.angled")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(macOS)
        .dropDestination(for: URL.self) { urls, _ in
            let images = urls.filter { isImageFile($0) }
            guard !images.isEmpty else { return false }
            configureAndScan(fileURLs: images)
            return true
        }
        #endif
    }

    #if os(macOS)
    /// Honour a pending "pick images" command by opening the panel once.
    private func consumePickRequest() {
        guard pickRequested?.wrappedValue == true else { return }
        pickRequested?.wrappedValue = false
        chooseImageFiles()
    }

    /// NSOpenPanel restricted to image types — the powerbox grants exactly the
    /// files chosen, preserving the no-standing-access model.
    private func chooseImageFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            configureAndScan(fileURLs: panel.urls)
        }
    }

    private func configureAndScan(fileURLs: [URL]) {
        scanner.insightsStore = insightsStore
        scanner.configure(checks: settings.enabledChecks,
                          sensitivity: settings.sensitivity,
                          allDetectorsDisabled: settings.allDetectorsDisabled)
        scanner.scan(fileURLs: fileURLs)
    }

    private func isImageFile(_ url: URL) -> Bool {
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else {
            return false
        }
        return type.conforms(to: .image)
    }
    #endif

    private var scanningState: some View {
        VStack(spacing: 16) {
            ProgressView(value: scanner.progress) {
                Text("Reading text and scanning…")
                    .font(.subheadline)
            }
            .padding(.horizontal, 40)
            Text("\(Int(scanner.progress * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
            // OCR over a large selection is minutes of work — the folder scan can
            // be cancelled, so this must be too (previously the only way out was
            // quitting the app). Already-scanned photos are kept.
            Button(role: .cancel) {
                scanner.cancelScan()
            } label: {
                Text("Cancel")
            }
            .keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var resultsList: some View {
        List {
            Section {
                // Tappable summary → the photo Dashboard, mirroring the file-scan
                // risk banner ("Dashboard ›"). The per-photo sections below are the
                // inline findings review. Only offered when there's something to show.
                Button {
                    if totalFindings > 0 { showingDashboard = true }
                } label: {
                    HStack {
                        Image(systemName: totalFindings == 0 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(totalFindings == 0 ? .green : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scanner.scannedCount == 0 && totalFindings == 0
                                 ? "No readable text found"
                                 : totalFindings == 0
                                    ? scanner.sensitivity.cleanHeadline
                                    : "\(pluralized(totalFindings, "finding")) in your photos")
                                .font(.subheadline.bold())
                                .foregroundStyle(.primary)
                            Text(photoSummaryLine)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if totalFindings > 0 {
                            Label("Dashboard", systemImage: "chevron.right")
                                .labelStyle(TrailingChevronLabelStyle())
                                .font(.caption.bold())
                                .foregroundStyle(.tint)
                        }
                    }
                    // Whole row tappable — the Spacer was a dead zone.
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(totalFindings == 0)
            }

            // The AI second opinion, ON THE RESULTS LIST. It used to exist only
            // inside a photo's detail, after revealing — so from the surface where
            // the results actually are, the app's AI feature was invisible and
            // looked missing. It stays visible here and states its prerequisite
            // instead of vanishing.
            aiSection

            ForEach(scanner.results) { photo in
                PhotoResultSection(photo: photo, scanner: scanner) {
                    #if os(macOS)
                    macPath.append(.detail(photo.id))   // push, like the folder scan
                    #else
                    viewingPhoto = photo
                    #endif
                }
            }

            Section {
                #if os(macOS)
                // On a Mac the screenshots being scanned are FILES, so the open
                // panel is the primary door — it must stay available after the
                // first scan, not just on the empty state.
                Button {
                    chooseImageFiles()
                } label: {
                    Label("Choose Image Files…", systemImage: "folder.badge.plus")
                }
                #endif
                PhotosPicker(selection: $pickedItems, maxSelectionCount: 100,
                             selectionBehavior: .ordered, matching: .images) {
                    Label("Scan More Photos", systemImage: "photo.on.rectangle.angled")
                }
                // Re-run detection over the photos already scanned (parity with the
                // folder scan's Rescan) so a settings change is reflected without
                // re-picking. Only meaningful when there are retained results.
                if !scanner.results.isEmpty {
                    Button {
                        scanner.configure(checks: settings.enabledChecks,
                                          sensitivity: settings.sensitivity,
                                          allDetectorsDisabled: settings.allDetectorsDisabled)
                        scanner.rescan()
                    } label: {
                        Label("Rescan", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .ferretListStyle()
    }
}

/// One photo's results section: tappable thumbnail header (opens the full
/// viewer), a top-level reveal/hide-all eye, and per-finding reveal (each row
/// reveals/hides one value at a time).
private struct PhotoResultSection: View {
    let photo: PhotoResult
    @ObservedObject var scanner: PhotoOCRScanner
    var onOpen: () -> Void

    @State private var isRevealing = false
    /// Which findings are expanded, owned HERE rather than inside each row: a
    /// row's own @State is discarded whenever the enclosing List restructures
    /// (the AI section appearing, a reveal landing), which is what made an
    /// expansion jump to the neighbouring entry.
    @State private var expandedIDs: Set<String> = []

    private func expansionBinding(_ photo: PhotoResult, _ finding: Finding) -> Binding<Bool> {
        Binding(get: { expandedIDs.contains(finding.id) },
                set: { if $0 { expandedIDs.insert(finding.id) } else { expandedIDs.remove(finding.id) } })
    }

    private var allShown: Bool {
        (scanner.shownByPhoto[photo.id]?.count ?? 0) == photo.findings.findings.count
    }

    /// At least one value in this photo is currently revealed.
    private var anyShown: Bool { scanner.anyShown(photo) }

    /// Pointer-appropriate verb: you click a Mac, you tap a phone.
    private static var openHint: String {
        #if os(macOS)
        "click to open"
        #else
        "tap to view"
        #endif
    }

    var body: some View {
        Section {
            // Tappable photo header: thumbnail + name + finding tally.
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    // Same reveal rule as the detail: the thumbnail is a picture of
                    // the sensitive text, so it stays withheld while values are
                    // masked. The row's label already identifies which photo it is.
                    if allShown || anyShown {
                        Image(platformImage: photo.image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.secondary.opacity(0.12))
                            .frame(width: 52, height: 52)
                            .overlay {
                                Image(systemName: "eye.slash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityLabel("Photo hidden until values are revealed")
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(photo.label)
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                        Text("\(pluralized(photo.findings.findingCount, "finding")) · \(Self.openHint)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("PhotoHeader_\(photo.label)")
            #if os(macOS)
            // Right-click parity with the folder table's row menu.
            .contextMenu {
                Button("Show Findings") { onOpen() }
                Divider()
                if allShown {
                    Button("Hide All Values") { scanner.hideAll(photo) }
                } else {
                    Button("Reveal All Values") { revealAllToggle() }
                }
            }
            #endif

            // Identity is the FINDING, not its position: with `id: \.offset` the
            // rows were identified by index, so any restructuring of the list (the
            // AI section appearing, a reveal, a low-confidence filter change)
            // re-attached a row's state to its NEIGHBOUR — expanding one entry
            // visibly expanded the one below it. Matches FileFindingsView.
            ForEach(Array(photo.findings.findings.enumerated()), id: \.element.id) { index, masked in
                // Show the revealed value for this row only if it's toggled on.
                let shown = scanner.shownFinding(photo, index: index)
                let verdict = scanner.aiVerdict(photo, index: index)
                FindingRow(finding: shown ?? masked, reveal: shown != nil,
                           aiVerdict: verdict,
                           aiUnchecked: scanner.aiIsUnchecked(photo, index: index),
                           onUndoAI: verdict != nil ? { scanner.clearAIVerdict(photo, index: index) } : nil,
                           onRequestReveal: { revealOne(index) },
                           onRequestHide: shown != nil ? { scanner.hideOne(photo, index: index) } : nil,
                           // Expansion owned by the PARENT (same reason as
                           // AllFindingsView): row-local @State is wiped when the
                           // List restructures, which silently moved/collapsed it.
                           externalExpanded: expansionBinding(photo, masked))
                    .accessibilityIdentifier("PhotoFinding_\(photo.label)_\(index)")
            }
        } header: {
            // Top-level reveal/hide ALL for this photo.
            HStack {
                Spacer()
                if isRevealing {
                    ProgressView()
                } else {
                    Button {
                        if allShown { scanner.hideAll(photo) } else { revealAllToggle() }
                    } label: {
                        Label(allShown ? "Hide all" : "Reveal all",
                              systemImage: allShown ? "eye.slash" : "eye")
                            .font(.caption)
                    }
                    .textCase(nil)
                }
            }
        }
    }

    private func revealOne(_ index: Int) {
        isRevealing = true
        Task {
            await scanner.revealOne(photo, index: index)
            isRevealing = false
        }
    }

    private func revealAllToggle() {
        isRevealing = true
        Task {
            await scanner.revealAll(photo)
            isRevealing = false
        }
    }
}

/// Full-screen viewer for a scanned photo: pinch-to-zoom image on top, its
/// findings listed below. Lets the user see exactly where a finding came from.
private struct PhotoDetailView: View {
    let photo: PhotoResult
    @ObservedObject var scanner: PhotoOCRScanner
    /// When false (macOS push) the detail uses the PARENT stack's back button
    /// instead of its own NavigationStack + "Done" — the same way the folder scan
    /// pushes FileFindingsView. iOS presents it as a cover, so it stays true.
    var embedInStack: Bool = true
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var isRevealing = false
    /// Expansion owned here, not per row — see PhotoResultSection.expandedIDs.
    @State private var expandedIDs: Set<String> = []

    private var reveal: Bool { scanner.anyShown(photo) }

    /// Pointer-appropriate verb for the reveal hint.
    private static var revealHint: String {
        #if os(macOS)
        "Click"
        #else
        "Tap"
        #endif
    }

    /// Stands in for the source image while values are masked. Deliberately NOT a
    /// blur of the photo — a blur is still derived from the sensitive pixels; this
    /// draws nothing from the image at all.
    private var hiddenImagePlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "eye.slash.circle")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("Photo hidden")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            Text("This photo shows the sensitive text itself. \(Self.revealHint) Reveal to see it.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 180)
        .accessibilityIdentifier("PhotoHidden")
    }

    var body: some View {
        detailContainer {
            List {
                // Zoomable source image, full-bleed at the top of the list —
                // but ONLY while values are revealed. The photo is a picture OF
                // the sensitive text, so showing it beside masked rows defeated
                // the masking entirely: the key/SSN was plainly legible in the
                // image while its row read "••••". It follows the same reveal
                // state as the values, so hiding/backgrounding re-hides it too.
                Section {
                    if reveal {
                    Image(platformImage: photo.image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .scaleEffect(scale)
                        #if os(macOS)
                        // Trackpad magnify PERSISTS (it used to snap back to 1x, so
                        // a zoom could never be held or read).
                        .gesture(MagnificationGesture()
                            .onChanged { scale = min(max(1, $0), 6) })
                        #else
                        .gesture(MagnificationGesture()
                            .onChanged { scale = max(1, $0) }
                            .onEnded { _ in withAnimation { scale = 1 } })
                        #endif
                        .frame(maxWidth: .infinity)
                        // A desktop window is far wider than a phone screen, so an
                        // uncapped .fit image grows to the full window width and
                        // pushes the findings (and the AI row) below the fold —
                        // the detail then looks like nothing but a grey box. Cap
                        // the preview so the findings are always visible; zoom is
                        // still available for reading the source.
                        #if os(macOS)
                        .frame(maxHeight: 240)
                        .clipped()
                        #endif
                    } else {
                        hiddenImagePlaceholder
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.ferretGroupedBackground)

                // On-device AI second opinion, at the TOP (above the findings) to
                // match the folder detail's layout. Offered only once values are
                // revealed — the verifier needs the raw text, which lives in memory
                // only while shown (same rule as the folder scan).
                if reveal {
                    if scanner.capabilityAvailable {
                        Section { aiDoubleCheckRow }
                    } else if scanner.aiEnabledInSettings {
                        // Enabled in Settings but the device can't run it right now
                        // — say so, rather than silently omitting the control.
                        Section { AIUnavailableNote(capability: scanner.aiCapability) }
                    }
                }

                // Findings rendered with the SAME FindingRow as folder scans, so the
                // expandable Value / Line / Assessment / "Why this was flagged"
                // detail — and the AI second-opinion card with Undo — are identical.
                Section {
                    ForEach(Array(photo.findings.findings.enumerated()), id: \.element.id) { index, masked in
                        let shown = scanner.shownFinding(photo, index: index)
                        let verdict = scanner.aiVerdict(photo, index: index)
                        FindingRow(finding: shown ?? masked, reveal: shown != nil,
                                   aiVerdict: verdict,
                                   aiUnchecked: scanner.aiIsUnchecked(photo, index: index),
                                   onUndoAI: verdict != nil ? { scanner.clearAIVerdict(photo, index: index) } : nil,
                                   onRequestReveal: { revealOne(index) },
                                   onRequestHide: shown != nil ? { scanner.hideOne(photo, index: index) } : nil,
                                   externalExpanded: Binding(
                                       get: { expandedIDs.contains(masked.id) },
                                       set: { if $0 { expandedIDs.insert(masked.id) }
                                              else { expandedIDs.remove(masked.id) } }))
                    }
                } header: {
                    Text(pluralized(photo.findings.findingCount, "finding"))
                } footer: {
                    Text(reveal
                         ? "Showing the actual values — handle with care."
                         : "Values are hidden. \(Self.revealHint) an eye to reveal them.")
                }
            }
            .ferretListStyle()
            .accessibilityIdentifier("PhotoDetail")
            .navigationTitle(photo.label)
            .ferretInlineTitle()
            .toolbar {
                // When pushed on macOS the leading slot holds the system back
                // button, so the reveal toggle moves to the trailing side and the
                // redundant "Done" is dropped (back returns to the photo list).
                ToolbarItem(placement: embedInStack ? .cancellationAction : .primaryAction) {
                    Button {
                        toggleAll()
                    } label: {
                        if isRevealing {
                            ProgressView()
                        } else {
                            Label(reveal ? "Hide all" : "Reveal all",
                                  systemImage: reveal ? "eye.slash" : "eye")
                        }
                    }
                }
                if embedInStack {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                #if os(macOS)
                // A mouse-only Mac cannot pinch, so zoom needs real controls and
                // keyboard equivalents (docs/macos-design.md §4 §2.4).
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        withAnimation { scale = min(scale + 0.5, 6) }
                    } label: {
                        Label("Zoom In", systemImage: "plus.magnifyingglass")
                    }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(!reveal)
                    .help("Zoom in on the source image")
                    Button {
                        withAnimation { scale = max(scale - 0.5, 1) }
                    } label: {
                        Label("Zoom Out", systemImage: "minus.magnifyingglass")
                    }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!reveal || scale <= 1)
                    .help("Zoom out")
                    Button {
                        withAnimation { scale = 1 }
                    } label: {
                        Label("Actual Size", systemImage: "1.magnifyingglass")
                    }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(!reveal || scale == 1)
                    .help("Reset zoom")
                }
                #endif
            }
        }
        // Shows revealed values (cover on iOS, pushed detail on macOS); cover it
        // when inactive so a snapshot can't capture them (belt-and-braces w/ maskAll).
        .privacyObscure(icon: "photo.badge.magnifyingglass")
    }

    /// Wrap in a NavigationStack only when presented modally (iOS cover). When
    /// pushed on macOS, render bare so the PARENT stack owns the nav bar + back.
    @ViewBuilder
    private func detailContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if embedInStack {
            NavigationStack { content() }
        } else {
            content()
        }
    }

    private func revealOne(_ index: Int) {
        isRevealing = true
        Task {
            await scanner.revealOne(photo, index: index)
            isRevealing = false
        }
    }

    private func toggleAll() {
        if reveal { scanner.hideAll(photo); return }
        isRevealing = true
        Task {
            await scanner.revealAll(photo)
            isRevealing = false
        }
    }

    /// The "Double-check with AI" control + per-photo undo — mirrors the folder
    /// detail's `aiDoubleCheckRow` so both surfaces read identically.
    @ViewBuilder
    private var aiDoubleCheckRow: some View {
        let coverage = scanner.aiCoverage(photo)
        AIDoubleCheckRow(
            checkedCount: coverage.checked,
            totalCount: coverage.total,
            isVerifying: scanner.isVerifyingAI,
            undoNoun: "photo",
            onCheck: { Task { await scanner.verifyWithAI(photo) } },
            onUndo: { scanner.clearAIVerdicts(photo) },
            progress: scanner.aiProgress,
            onRetryUnchecked: { Task { await scanner.verifyWithAI(photo, retryOnly: true) } })
    }
}
