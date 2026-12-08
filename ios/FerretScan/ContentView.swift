// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import WidgetKit

struct ContentView: View {
    @ObservedObject var settings: ScanSettings
    // Shared state now owned by RootTabView so Home/Scan/Insights see the same data.
    @ObservedObject var vm: ScanViewModel
    @ObservedObject var insightsStore: InsightsStore
    // One-shot intent from Home's launch tiles (nil most of the time).
    var scanIntent: Binding<ScanIntent?> = .constant(nil)
    /// Starts Scan My Device again, on Home. This tab calls it for a device scan's
    /// results in place of its own scan, which reads the files and not the photos. The
    /// scan runs on Home because its progress and its Stop are on Home's card
    /// (RootTabView).
    var onScanDeviceAgain: () -> Void = {}

    @State private var showingPicker = false
    @State private var path: [String] = []                 // navigation: doc paths
    @State private var showingSkipped = false
    @State private var showingAllFindings = false
    @State private var showingDashboard = false
    @State private var showingPhotoScan = false
    @State private var showingSettings = false
    /// The scan settings as they were when Settings opened, so closing it can tell a
    /// change from a look (SettingsRefresh).
    @State private var optionsWhenSettingsOpened: ScanOptions?
    /// The places screen, opened from the Places card's Manage places in the launcher.
    @State private var deltaBanner: String?
    @State private var exportItems: [Any]?
    /// Drives the PDF / CSV / Both format chooser before an export share sheet
    /// (parity with Android's export format picker).
    @State private var showingExportChooser = false
    /// Set when the report file could not be written; drives the failure alert.
    @State private var reportWriteError: ReportWriteError?
    @State private var obscureContent = false
    /// Set only by a user-initiated content scan on THIS (Scan) tab, so the
    /// post-scan dashboard auto-opens for those — and never pops unexpectedly for
    /// a background rescan the user triggered elsewhere (e.g. a Settings change
    /// from Home). Consumed when the scan finishes.
    @State private var autoShowDashboardOnScan = false
    /// A Dashboard quick action arrived while the cold-launch finder was still
    /// running; chain a content scan when that finder completes (rather than
    /// kicking a second, redundant finder pass).
    @State private var pendingContentScanAfterFind = false
    /// InsightsStore.resetGeneration captured when the current content scan began,
    /// so a mid-scan "Clear History" suppresses recording this scan.
    @State private var scanStartResetGeneration = 0
    @Environment(\.scenePhase) private var scenePhase

    // Organizing a large folder.
    @State private var searchText = ""
    @State private var groupMode: GroupMode = .none
    @State private var sortMode: SortMode = .name

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if !vm.hasFolder {
                    EmptyStateView(onChooseFolder: { showingPicker = true },
                                   onScanPhotos: { showingPhotoScan = true })
                } else {
                    documentList
                }
            }
            .navigationDestination(for: String.self) { docPath in
                if vm.findingsByPath[docPath] != nil {
                    FileFindingsView(path: docPath, vm: vm)
                } else {
                    NotYetScannedView(name: docPath.displaySafeFileName, vm: vm) {
                        // A file a device scan did not get to (it was stopped, or the
                        // file could not be read) is scanned by scanning the device again.
                        guard !showsDeviceScan else { onScanDeviceAgain(); return }
                        // Scan in place: don't pop the dashboard over this pushed
                        // detail. The live findings lookup swaps this screen to the
                        // populated results as soon as the scan reaches this file.
                        vm.applySettings(recursive: settings.recursive,
                                         includeHidden: settings.includeHidden,
                                         checks: settings.enabledChecks,
                                         sensitivity: settings.sensitivity,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
                        vm.scanContents()
                    }
                }
            }
            .navigationTitle("Ferret Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .bottom) { scanBar }
            .sheet(isPresented: $showingPicker) {
                FolderPicker { url in
                    showingPicker = false
                    vm.applySettings(recursive: settings.recursive,
                                     includeHidden: settings.includeHidden,
                                     checks: settings.enabledChecks,
                                     sensitivity: settings.sensitivity,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
                    vm.selectFolder(url)
                    // Persist a bookmark only when the user opted in. The folder becomes a
                    // place (another folder, or the place it is), so the places lists are
                    // told: Home's card would otherwise not count it until relaunch.
                    if settings.rememberLastFolder, let url {
                        settings.saveBookmark(for: url)
                        NotificationCenter.default.post(name: .placesDidChange, object: nil)
                    }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showingSkipped) {
                SkippedFilesView(skipped: vm.skippedFiles)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showingAllFindings) {
                AllFindingsView(vm: vm)
            }
            .sheet(isPresented: $showingDashboard) {
                DashboardView(vm: vm, detectorCount: settings.allChecks.count)
            }
            .sheet(isPresented: $showingPhotoScan) {
                PhotoScanView(settings: settings, insightsStore: insightsStore, resultsVM: vm)
            }
            .onChange(of: showingSettings) { showing in
                if showing { optionsWhenSettingsOpened = settings.scanOptions }
            }
            .sheet(isPresented: $showingSettings, onDismiss: {
                // A detector/scan-option change should refresh the current scan so
                // results reflect the new settings — a SILENT refresh (no dashboard
                // pop), matching Home's Settings sheet. Only a CHANGE: this used to
                // scan every file again each time Settings closed, even after a look
                // that changed nothing (SettingsRefresh).
                let before = optionsWhenSettingsOpened
                optionsWhenSettingsOpened = nil
                // A device scan's results are left alone, as Home leaves them
                // (HomeView.settingsClosed). This refresh reads the files and not the
                // photos, so it would leave one result at two report levels. The banner
                // says the settings changed, and the device scan applies them to both.
                guard !vm.holdsDeviceScan else { return }
                guard SettingsRefresh.shouldRescan(hasResults: vm.hasScanned, before: before,
                                                   after: settings.scanOptions) else { return }
                vm.applySettings(recursive: settings.recursive,
                                 includeHidden: settings.includeHidden,
                                 checks: settings.enabledChecks,
                                 sensitivity: settings.sensitivity,
                                 allDetectorsDisabled: settings.allDetectorsDisabled)
                vm.scanContents()
            }) {
                SettingsView(settings: settings, currentFolders: vm.folders)
            }
            // UIKit-presented, NOT a nested `.sheet`. This host already owns five
            // `.sheet` modifiers (skipped, all-findings, dashboard, photo scan,
            // settings); a sixth competing for the same presentation slot is what made
            // the share sheet flash and dismiss itself elsewhere. Routing it through
            // the UIKit helper keeps it independent of all of them.
            .shareSheet(items: $exportItems)
            .exportFormatChooser(isPresented: $showingExportChooser) { format in
                do {
                    exportItems = try ReportGenerator.items(
                        format: format, folderName: vm.folderName,
                        documents: vm.documents, findingsByPath: vm.findingsByPath,
                        sensitivity: vm.resultsSensitivity,
                        listingNotice: vm.listingTruncatedNotice)
                } catch {
                    // No file was written, so there is nothing to share: say so.
                    reportWriteError = ReportWriteError(error)
                }
            }
            .reportWriteFailureAlert($reportWriteError)
            .alert("Couldn’t read that folder",
                   isPresented: Binding(get: { vm.errorMessage != nil },
                                        set: { if !$0 { vm.errorMessage = nil } })) {
                Button("Choose Another Folder") { vm.errorMessage = nil; showingPicker = true }
                Button("OK", role: .cancel) { vm.errorMessage = nil }
            } message: {
                Text("Something went wrong reading this folder. Try choosing it again, or pick a different one.")
            }
            // Distinct from the folder-read error: nothing is wrong with the folder —
            // the user turned every detector off, so point them to Settings.
            .alert("No detectors enabled", isPresented: $vm.showDetectorsDisabledAlert) {
                Button("Open Settings") { vm.showDetectorsDisabledAlert = false; showingSettings = true }
                Button("OK", role: .cancel) { vm.showDetectorsDisabledAlert = false }
            } message: {
                Text("All detectors are turned off, so there’s nothing to scan for. Enable at least one detector in Settings.")
            }
            .overlay(alignment: .top) {
                if let banner = deltaBanner {
                    Text(banner)
                        .font(.subheadline.bold())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .padding(.top, 4)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: deltaBanner)
            .onChange(of: vm.lastDelta?.new) { _ in
                guard let delta = vm.lastDelta else { return }
                var parts: [String] = []
                if delta.new > 0 { parts.append("\(delta.new) new") }
                if delta.removed > 0 { parts.append("\(delta.removed) removed") }
                deltaBanner = parts.joined(separator: " · ")
                Task {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    deltaBanner = nil
                    vm.lastDelta = nil
                }
            }
            .onAppear {
                // Preview/UI-test hooks. (Demo-folder seeding + folder restore for
                // real launches happen once in RootTabView so they're deterministic
                // regardless of which tab renders first.)
                if LaunchOptions.openSkipped { showingSkipped = true }
                switch LaunchOptions.groupBy {
                case "type": groupMode = .type
                case "findings": groupMode = .findings
                default: break
                }
            }
            // Consume a pending intent from Home's launch tiles (fires whenever
            // the binding changes, and once on appear if one is already set).
            .onChange(of: scanIntent.wrappedValue) { _ in consumeScanIntent() }
            .onAppear { consumeScanIntent() }
            .onChange(of: vm.isScanning) { scanning in
                guard !scanning else { return }
                // A Dashboard quick action arrived mid-find: now that the finder is
                // done, run the content scan it was waiting on.
                if pendingContentScanAfterFind {
                    pendingContentScanAfterFind = false
                    if !vm.documents.isEmpty { runContentScan() }
                    else { autoShowDashboardOnScan = false }
                    return
                }
                // If a finder pass finishes with nothing to scan, no content scan
                // will follow — so disarm the auto-dashboard flag here, otherwise it
                // would linger and pop the dashboard on the NEXT (possibly
                // unrelated) content scan.
                if vm.documents.isEmpty { autoShowDashboardOnScan = false }
            }
            .onChange(of: vm.isDetecting) { detecting in
                if detecting {
                    // Remember the history generation this scan started under, so a
                    // "Clear History" mid-scan can suppress this scan's recording.
                    scanStartResetGeneration = insightsStore.resetGeneration
                    return
                }
                // Record this scan in the persistent insights store (dedup-aware) —
                // unless the user cleared history while it was running, or has opted
                // out of saving history (privacy: nothing is written, not
                // written-then-deleted).
                // Record + badge + widget + reminder, via the shared helper. This block
                // used to live here inline, which meant it ran only while THIS view was
                // mounted — so a scan started from Home recorded nothing and Home's
                // dials (which read insightsStore) stayed empty. See ScanCompletion.
                ScanCompletion.finish(vm: vm, settings: settings, insightsStore: insightsStore,
                                      startResetGeneration: scanStartResetGeneration)
                // Auto-open this scan's dashboard ONLY if the user kicked the scan
                // off from this tab (its Done returns here to the results). A scan
                // triggered elsewhere — e.g. a Settings change on Home — must not
                // pop a dashboard over the Scan tab out of nowhere. The results keep
                // a risk banner for later re-entry regardless.
                if vm.hasScanned && autoShowDashboardOnScan && !LaunchOptions.noAutoDashboard {
                    // Defer the sheet toggle by one runloop tick. On the FIRST scan,
                    // hasScanned flips false→true in this same tick, which reshapes
                    // the results body (the risk banner + summary bar appear);
                    // toggling the sheet simultaneously makes SwiftUI drop the
                    // presentation — which is exactly why the dashboard surfaced on a
                    // rescan (hasScanned already true, no body change) but NOT on the
                    // initial scan. Deferring lets the body settle first, so both the
                    // initial scan and rescans surface the dashboard consistently.
                    DispatchQueue.main.async { showingDashboard = true }
                }
                autoShowDashboardOnScan = false
                // Preview/UI-test hook: open the Dashboard after a scan (parity with
                // -openAllFindings; the normal auto-open only fires for user-initiated
                // scans from this tab, which a launch-arg autoscan is not).
                if LaunchOptions.openDashboard { showingDashboard = true }
                // Preview hook: open the All Findings browser after a scan.
                if LaunchOptions.openAllFindings { showingAllFindings = true }
                // Preview hook: after auto-scan finishes, push -openFile's detail.
                guard let name = LaunchOptions.openFile,
                      let doc = vm.documents.first(where: { $0.name == name }) else { return }
                if LaunchOptions.reveal { vm.revealValues(for: doc.path) }
                if path.last != doc.path { path.append(doc.path) }
            }
            .onChange(of: scenePhase) { phase in
                // Screen-capture protection: blur the UI when the app is about to
                // appear in the app-switcher thumbnail (iOS analog of FLAG_SECURE).
                obscureContent = (phase != .active)
                // Track foreground state so an async reveal that lands after we
                // background drops its raw values instead of persisting them.
                vm.sceneActive = (phase == .active)
                // Re-mask all revealed values as soon as the app leaves active —
                // iOS snapshots for the app switcher during .inactive, BEFORE
                // .background, so wiping only on .background could let a revealed
                // secret reach the snapshot. The VM's own willResignActive observer
                // is the authoritative trigger (fires even when a sheet covers this
                // view); this is belt-and-braces for the common case.
                if phase != .active { vm.maskAllRevealed() }
            }
            .overlay {
                if obscureContent {
                    ZStack {
                        Color(.systemBackground)
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 48))
                            .foregroundStyle(.secondary)
                    }
                    .ignoresSafeArea()
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: obscureContent)
        }
    }

    // MARK: - Document list

    /// Organized sections for the current group/sort/search state.
    private var sections: [DocumentSection] {
        DocumentOrganizer.organize(vm.documents, findings: vm.findingsByPath,
                                   group: groupMode, sort: sortMode, search: searchText)
    }

#if os(iOS)
    /// "Scan a Folder" / "Scan Photos", the two actions removed from Home.
    ///
    /// Compact and side-by-side so they do not push the results off screen — this tab
    /// serves both jobs, and neither should require scrolling to find.
    private var manualScanActions: some View {
        HStack(spacing: 10) {
            Button { showingPicker = true } label: {
                Label("Scan a Folder", systemImage: "folder.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            // BOTH secondary. Prominent here put a second filled blue button on a screen
            // that already ends in one ("Scan N files for sensitive data") — two primary
            // actions competing, with nothing saying which is the main one. These two
            // CHANGE what is loaded; the bottom button scans what already is.
            .buttonStyle(.bordered)
            .accessibilityIdentifier("ScanAFolder")

            Button { showingPhotoScan = true } label: {
                Label("Scan Photos", systemImage: "photo.badge.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("ScanPhotosAction")
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
#endif

    private var documentList: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            // The two MANUAL scan actions lead this tab.
            //
            // Home owns the automatic scan now, so this tab is where a user comes to scan
            // something SPECIFIC — but it opened straight onto the previous scan's file
            // list, which is both stale and already summarised on Home. Landing on last
            // week's results when you came to scan a new folder is the wrong answer to the
            // question the tap asked.
            //
            // Kept ABOVE the results rather than replacing them: the file list is still
            // the only place to browse every file (including ones with no findings), so
            // hiding it behind another tap would trade one dead end for another.
            manualScanActions
            #endif

            // A REMEMBERED folder is not a chosen one. Restoring the bookmark enumerates
            // it, which meant arriving here showed a folder and all its files with nothing
            // selected in this session — and the primary button read "Scan 7 files for
            // sensitive data", so it was not even results: it was an unscanned directory
            // listing presented as if it were the answer.
            //
            // Offered instead of imposed: the folder is still one tap away, which is the
            // whole point of remembering it. `showRestoredFolderPrompt` is hardwired false
            // on macOS, so this branch is iOS-only WITHOUT splitting a brace across an
            // #if — which the compiler rejects, since each branch must stand alone.
            if showRestoredFolderPrompt {
                restoredFolderLauncher
                Spacer()
            } else {
                resultsContent
            }
        }
    }

    /// The header, risk banner and file listing — everything that describes a scan.
    @ViewBuilder
    private var resultsContent: some View {
        VStack(spacing: 0) {
            SummaryHeader(vm: vm, lastScanDate: settings.lastScanDate) { showingSkipped = true }

            if vm.hasScanned {
                riskBanner
            }

            if vm.isScanning {
                Spacer()
                ListingProgressView(folderName: vm.folderName, progress: vm.listingProgress)
                Spacer()
            } else if vm.documents.isEmpty {
                NoDocumentsView(folderName: vm.folderName,
                                onRescan: { vm.scan() },
                                onChooseFolder: { showingPicker = true })
            } else {
                // NavigationLinks own the taps so a row opens its detail view.
                List {
                    if sections.isEmpty {
                        ContentUnavailableCompat(
                            title: "No matches",
                            message: "No documents match “\(searchText)”.",
                            systemImage: "magnifyingglass")
                    }
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.documents) { doc in
                                NavigationLink(value: doc.path) {
                                    DocumentRow(doc: doc, findings: vm.findingsByPath[doc.path])
                                }
                            }
                        } header: { sectionHeader(section) }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable {
                    // Nothing for a device scan's results: this lists the folders
                    // again, which drops the photo rows from the list and scans the
                    // files alone. Scan again in the bar below scans both.
                    guard !vm.holdsDeviceScan else { return }
                    // Pull-to-refresh re-finds files AND (if already scanned)
                    // re-runs detection, so counts actually update rather than
                    // reading as "nothing happened". No dashboard pop on refresh.
                    vm.applySettings(recursive: settings.recursive,
                                     includeHidden: settings.includeHidden,
                                     checks: settings.enabledChecks,
                                     sensitivity: settings.sensitivity,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
                    vm.scan(thenScanContents: vm.hasScanned)
                }
                // .always keeps the search bar pinned + visible (not collapsed
                // under the title until pulled down), so it's discoverable and the
                // list's search is always one tap away.
                .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Search \(vm.documents.count) files")
            }
        }
    }

    /// True while the tab would otherwise show a folder the user did not choose here.
    ///
    /// Requires ALL of: the folder came from the bookmark, no findings exist yet, and
    /// nothing is in flight. Once a scan produces findings the listing is the result of
    /// something the user asked for, so it stays — and a folder picked in this session is
    /// never suppressed, because `folderWasRestored` is only set by the restore path.
    ///
    /// Always false on macOS: that window shows a persistent sidebar with its own sources
    /// list, so a restored folder there is visibly one of several things on screen rather
    /// than the whole view.
    private var showRestoredFolderPrompt: Bool {
        #if os(iOS)
        return vm.shouldOfferRestoredFolder
        #else
        return false
        #endif
    }

#if os(iOS)

    /// The launcher shown in place of an unrequested listing.
    private var restoredFolderLauncher: some View {
        VStack(spacing: 14) {
            Image(systemName: "magnifyingglass.circle")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("What do you want to scan?")
                .font(.headline)
            Text("Pick a folder or your photos above. Nothing is scanned until you choose.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            // The remembered places, offered by name, so resuming is one tap without the
            // tab opening on their contents unbidden. The Places card replaces the "Saved
            // folders" line (issue #78): it names PLACES, not the folder names iOS gives
            // them ("com~apple~CloudDocs" is iCloud Drive), counts Photos when allowed,
            // and shows any place that needs attention above it with its one-tap fix.
            // The restore loads only allowed places, so what this button scans is what
            // the card lists as folders.
            if vm.hasFolder && !vm.documents.isEmpty {
                Divider().padding(.vertical, 2)
                PlacesOverview(settings: settings)
                Button {
                    runContentScan()
                } label: {
                    Label("Scan \(pluralized(vm.documents.count, "file"))",
                          systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("RescanRememberedFolder")
                Button("Browse the files without scanning") {
                    vm.folderWasRestored = false
                }
                .font(.footnote)
                .accessibilityIdentifier("BrowseRememberedFolder")
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 36)
    }
#endif

    @ViewBuilder
    private func sectionHeader(_ section: DocumentSection) -> some View {
        if let icon = section.icon {
            Label(section.title, systemImage: icon)
        } else {
            Text(section.title)
        }
    }

    // MARK: - A device scan's results on this tab

    /// The results on screen came from Scan My Device. Only that scan scans them again
    /// (ScanOptions.swift): a pass from this tab reads the files and not the photos, so
    /// after a changed setting it left one result at two report levels, and listing the
    /// folders again dropped the photo rows from the list. This tab used to do both to
    /// a device scan's results. Now closing Settings scans nothing, pull-to-refresh and
    /// "Refresh file list" are not for these results, and the bar's button and a file's
    /// "Scan now" start the device scan (`onScanDeviceAgain`). A device scan that is
    /// still running counts too: Home's card has its progress and its Stop.
    private var showsDeviceScan: Bool { vm.holdsDeviceScan }

    /// What was changed in Settings since the device scan on screen ran, in the sentence
    /// the scan details screen uses: "You changed Report from High risk only to
    /// Everything after this scan. Scan again to apply it." nil when nothing was
    /// changed, and for any other results: a changed setting scans those again by
    /// itself.
    private var settingsChangeNote: String? {
        guard let scannedWith = vm.deviceScanOptions else { return nil }
        return ScanSettingsText.changeNote(scannedWith: scannedWith,
                                           now: settings.deviceScanOptions,
                                           detectorCount: settings.allChecks.count,
                                           allPhotosLimit: PhotoLibraryAccess.scanAllLimit)
    }

    // MARK: - Risk banner (top of results → taps to Dashboard)

    private var riskBanner: some View {
        let threat = vm.threatLevel
        // Places a device scan could not read (access lost, folder missing). They mark the
        // result partial through `listingTruncated`, whose generic notice would say the
        // listing was "cut short"; naming the place says what actually happened, and the
        // skipped list says how to fix it. The generic notice still shows for a real cap.
        let skippedPlaces = vm.skippedFiles.filter { PlacesFlow.isPlaceEntry($0) }.map { $0.name }
        return Button { showingDashboard = true } label: {
            HStack(spacing: 12) {
                Image(systemName: threat.icon)
                    .font(.title3)
                    .foregroundStyle(threat.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(threat.label)
                        .font(.subheadline.bold())
                        .foregroundStyle(threat.color)
                    Text(pluralized(vm.totalFindings, "finding"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // Disclose a narrowed scan so a partial result never reads as full.
                    // What THESE results were scanned with, not the settings as they
                    // are now: after a changed setting the two differ until the next
                    // scan, and the line used to follow the settings.
                    if let caveat = vm.coverageCaveat(detectorCount: settings.allChecks.count) {
                        Text("Scanned with \(caveat)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    // The settings were changed after the device scan on screen ran,
                    // and closing Settings scanned nothing (it would have scanned the
                    // files alone). Said here, in the sentence the scan details screen
                    // uses, so a changed setting is never met with silence. Scan again
                    // is in the bar below.
                    if let note = settingsChangeNote {
                        Label(note, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // Fail loud: some files couldn't be read → results are partial.
                    if vm.filesFailedToScan > 0 {
                        Label("\(pluralized(vm.filesFailedToScan, "file")) couldn’t be read — results are partial",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                    // Fail loud: a place the device scan could not read.
                    if !skippedPlaces.isEmpty {
                        Label("\(PlacesFlow.joined(skippedPlaces)) not scanned — results are partial",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                    // Fail loud: the folder listing hit a facade cap, so some files
                    // were never offered for scanning.
                    if let notice = vm.listingTruncatedNotice,
                       skippedPlaces.isEmpty || vm.unlistedFiles > 0 {
                        Label(notice, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Label("Dashboard", systemImage: "chevron.right")
                    .labelStyle(TrailingChevronLabelStyle())
                    .font(.caption.bold())
                    .foregroundStyle(.tint)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(threat.color.opacity(0.12))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom scan bar

    @ViewBuilder
    private var scanBar: some View {
        #if os(iOS)
        // Suppressed while the launcher is up: it carries its own re-scan button, and two
        // buttons scanning the same remembered folder is the duplication being removed.
        if showRestoredFolderPrompt {
            EmptyView()
        } else if vm.hasFolder && !vm.documents.isEmpty {
            scanBarContent
        }
        #else
        if vm.hasFolder && !vm.documents.isEmpty {
            scanBarContent
        }
        #endif
    }

    @ViewBuilder
    private var scanBarContent: some View {
            VStack(spacing: 8) {
                if vm.isDetecting {
                    HStack {
                        ContentScanProgressView(fraction: vm.detectProgress,
                                                done: vm.detectDone, total: vm.detectTotal)
                        Button {
                            vm.cancelScan()
                        } label: {
                            Text("Cancel")
                                .font(.subheadline.bold())
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal)
                    .transition(.opacity)
                } else if vm.hasScanned {
                    ResultsSummaryBar(vm: vm, onViewAll: { showingAllFindings = true },
                                      onRescan: { runContentScan() })
                        .transition(.opacity)
                } else {
                    Button {
                        runContentScan()
                    } label: {
                        Label("Scan \(pluralized(vm.documents.count, "file")) for sensitive data",
                              systemImage: "magnifyingglass")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.horizontal)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: vm.isDetecting)
            .padding(.vertical, 8)
            .background(.bar)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if vm.hasFolder && !vm.documents.isEmpty {
                groupSortMenu
            }
            // NOTE: the "+" menu that briefly lived here is gone. Once the two actions
            // became visible at the top of the list it was a third copy of them — the
            // duplication this whole rework exists to remove.
            Menu {
                Button {
                    showingDashboard = true
                } label: {
                    Label("Dashboard", systemImage: "gauge.with.dots.needle.33percent")
                }
                if vm.hasFolder {
                    Divider()
                    // Not for a device scan's results: listing the folders again would
                    // drop the photo rows from the list (`showsDeviceScan`).
                    if !showsDeviceScan {
                        Button {
                            applySettingsAndScan()
                        } label: {
                            Label("Refresh file list", systemImage: "arrow.clockwise")
                        }
                    }
                    if vm.hasScanned {
                        Button {
                            showingExportChooser = true
                        } label: {
                            Label("Export Report", systemImage: "square.and.arrow.up")
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        vm.resetScan()
                    } label: {
                        Label("Reset Scan", systemImage: "trash")
                    }
                }
                Divider()
                Button {
                    showingSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("More options")
        }
    }

    /// Group + sort control. Shows a filled icon when a non-default option is
    /// active so the user can tell the list is organized.
    private var groupSortMenu: some View {
        Menu {
            Picker("Group by", selection: $groupMode) {
                ForEach(GroupMode.allCases) { mode in
                    // "Findings" grouping only makes sense after a content scan.
                    if mode != .findings || vm.hasScanned {
                        Label(mode.rawValue, systemImage: groupIcon(mode)).tag(mode)
                    }
                }
            }
            Picker("Sort by", selection: $sortMode) {
                ForEach(SortMode.allCases) { mode in
                    // "Most findings" sort only meaningful after a content scan.
                    if mode != .findingsDesc || vm.hasScanned {
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }
        } label: {
            Image(systemName: isOrganized ? "line.3.horizontal.decrease.circle.fill"
                                          : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("Sort and group")
    }

    private var isOrganized: Bool { groupMode != .none || sortMode != .name }

    private func groupIcon(_ mode: GroupMode) -> String {
        switch mode {
        case .none: return "square.stack.3d.up.slash"
        case .type: return "folder"
        case .findings: return "exclamationmark.triangle"
        }
    }

    /// Push the latest settings into the view model, then re-find documents.
    ///
    /// Nothing for a device scan's results (`showsDeviceScan`). The menu item is hidden
    /// for them; the quick action that lists the remembered folders again still arrives
    /// here, and leaves them as they are.
    private func applySettingsAndScan() {
        guard !showsDeviceScan else { return }
        vm.applySettings(recursive: settings.recursive,
                         includeHidden: settings.includeHidden,
                         checks: settings.enabledChecks,
                         sensitivity: settings.sensitivity,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
        vm.scan()
    }

    /// Act on a pending intent from Home's launch tiles or a Quick Action.
    private func consumeScanIntent() {
        switch scanIntent.wrappedValue {
        case .pickFolder: showingPicker = true
        case .pickPhotos: showingPhotoScan = true
        case .openDashboard:
            // Dashboard ready → show it. If a folder is loaded but hasn't been
            // content-scanned yet (cold-launch restore only runs the file finder,
            // which may even still be in flight), re-find and CHAIN a content scan
            // so the dashboard auto-opens when it completes — robust whether or not
            // the finder has produced documents yet. Only prompt for a folder when
            // there genuinely isn't one.
            if vm.hasScanned {
                showingDashboard = true
            } else if vm.hasFolder {
                autoShowDashboardOnScan = true
                if vm.isScanning {
                    // Cold-launch restore finder is still running — don't start a
                    // second finder; chain a content scan when it completes.
                    pendingContentScanAfterFind = true
                } else {
                    vm.applySettings(recursive: settings.recursive,
                                     includeHidden: settings.includeHidden,
                                     checks: settings.enabledChecks,
                                     sensitivity: settings.sensitivity,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
                    vm.scan(thenScanContents: true)
                }
            } else {
                showingPicker = true
            }
        case .rescanLastFolder:
            if vm.hasFolder { applySettingsAndScan() } else { showingPicker = true }
        case nil: return
        }
        scanIntent.wrappedValue = nil
    }

    /// Run the content (detection) scan using the current detector selection.
    /// This is the user-initiated Scan-tab path, so it arms the post-scan
    /// dashboard auto-open.
    ///
    /// A device scan's results are scanned again by the device scan, on Home
    /// (`showsDeviceScan`): the bar's button reads "Scan again" for them.
    private func runContentScan() {
        guard !showsDeviceScan else { onScanDeviceAgain(); return }
        autoShowDashboardOnScan = true
        vm.applySettings(recursive: settings.recursive,
                         includeHidden: settings.includeHidden,
                         checks: settings.enabledChecks,
                         sensitivity: settings.sensitivity,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
        vm.scanContents()
    }

    private func writeWidgetData() {
        WidgetData.write(insightsStore.makeWidgetData())
    }

}

// MARK: - Subviews

private struct SummaryHeader: View {
    @ObservedObject var vm: ScanViewModel
    var lastScanDate: Date?
    var onShowSkipped: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: vm.resultsSourceIcon)
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.resultsSourceTitle)
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    // Counts per source, not one "N files found" total. A device scan of
                    // a folder plus the camera roll used to describe itself with the
                    // folder's name and a folder icon, which made the photo half — often
                    // where the findings actually are — invisible.
                    Text(vm.resultsSourceDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if vm.skipped > 0 {
                        Text("·").font(.caption).foregroundStyle(.secondary)
                        Button(action: onShowSkipped) {
                            HStack(spacing: 2) {
                                Text("\(vm.skipped) skipped")
                                Image(systemName: "info.circle")
                            }
                            .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                    }
                    if let date = lastScanDate {
                        Text("·").font(.caption).foregroundStyle(.secondary)
                        Text(date, style: .relative)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

/// Bottom bar shown after a content scan: overall tally + browse + rescan.
private struct ResultsSummaryBar: View {
    @ObservedObject var vm: ScanViewModel
    var onViewAll: () -> Void
    var onRescan: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            // Tapping the tally opens the aggregated All Findings browser.
            Button(action: onViewAll) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        // Zero findings is not enough to claim the folder is clean —
                        // a file the engine could not read also contributes zero.
                        if vm.totalFindings == 0 && vm.filesNotFullyExamined > 0 {
                            Label("No findings — \(pluralized(vm.filesNotFullyExamined, "file")) not fully examined",
                                  systemImage: "clock.badge.exclamationmark")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        } else if vm.totalFindings == 0 && (vm.listingTruncated || vm.filesFailedToScan > 0) {
                            // Files that were never listed, or could not be read, also
                            // contribute zero findings — not a clean result.
                            Label("No findings — results are partial",
                                  systemImage: "clock.badge.exclamationmark")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        } else if vm.totalFindings == 0 {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(vm.resultsSensitivity.cleanHeadline,
                                      systemImage: "checkmark.seal.fill")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.green)
                                // The claim is qualified where it is made, not only in a
                                // coverage footnote elsewhere.
                                if let caveat = vm.resultsSensitivity.cleanCaveat {
                                    Text(caveat)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Text("\(pluralized(vm.totalFindings, "finding")) in \(pluralized(vm.filesWithHits, "file"))")
                                .font(.subheadline.bold())
                                .foregroundStyle(.primary)
                            if vm.totalHigh > 0 {
                                Text("\(vm.totalHigh) high-risk — review now")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                            Label("Review findings", systemImage: "chevron.right")
                                .labelStyle(TrailingChevronLabelStyle())
                                .font(.caption.bold())
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(vm.totalFindings == 0)

            Spacer()
            Button(action: onRescan) {
                // A device scan's results are scanned again by the device scan, files
                // and photos, so the button has Home's words for it. For any other
                // results it scans the listed files again, as it always did.
                Label(vm.holdsDeviceScan ? ScanDetailsText.scanAgain : "Rescan",
                      systemImage: "arrow.clockwise")
            }
            .font(.subheadline)
        }
        .padding(.horizontal)
    }
}

private struct DocumentRow: View {
    let doc: FoundDocument
    let findings: FileFindings?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: doc.iconName)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(doc.name).lineLimit(1)
                if let f = findings {
                    findingSummary(f)
                } else {
                    Text(doc.sizeHuman)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let f = findings, f.findingCount > 0 {
                Text("\(f.findingCount)")
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(f.topConfidence.color.opacity(0.15), in: Capsule())
                    .foregroundStyle(f.topConfidence.color)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func findingSummary(_ f: FileFindings) -> some View {
        if f.isVerifiedClean {
            Label("Clean", systemImage: "checkmark.seal")
                .font(.caption)
                .foregroundStyle(.green)
        } else if f.findingCount == 0 {
            // Read failed or stopped early: no findings, but no verdict either.
            Label("Not fully examined", systemImage: "clock.badge.exclamationmark")
                .font(.caption)
                .foregroundStyle(.orange)
        } else {
            HStack(spacing: 10) {
                CountChip(count: f.high, confidence: .high)
                CountChip(count: f.medium, confidence: .medium)
                CountChip(count: f.low, confidence: .low)
            }
        }
    }
}

private struct EmptyStateView: View {
    var onChooseFolder: () -> Void
    var onScanPhotos: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("Find sensitive data")
                .font(.title2.bold())
            Text("Scan a folder of files, or your photos, and Ferret Scan shows exactly what sensitive data it finds — all on your device.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            VStack(spacing: 12) {
                Button(action: onChooseFolder) {
                    Label("Scan a Folder", systemImage: "folder.badge.plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Button(action: onScanPhotos) {
                    Label("Scan Photos", systemImage: "photo.badge.magnifyingglass")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .padding(.horizontal, 40)
            Label("Everything is scanned on your device. Your files never leave it.",
                  systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .padding(.top, 4)
        }
        .padding()
    }
}

private struct NoDocumentsView: View {
    let folderName: String
    var onRescan: () -> Void
    var onChooseFolder: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "doc.questionmark")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text("Nothing to scan here")
                .font(.headline)
            Text("There are no files Ferret Scan can read in “\(folderName)”. Try another folder.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            HStack(spacing: 12) {
                Button("Refresh file list", action: onRescan)
                    .buttonStyle(.bordered)
                Button("Choose Folder", action: onChooseFolder)
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown when the user taps a file before running the content scan.
private struct NotYetScannedView: View {
    let name: String
    /// Observe the VM so this pushed screen shows scan progress in place — a
    /// content scan covers the whole folder and this view isn't behind the root
    /// scan bar, so without this it would look frozen until this file is reached.
    @ObservedObject var vm: ScanViewModel
    var onScan: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if vm.isDetecting {
                ContentScanProgressView(fraction: vm.detectProgress,
                                        done: vm.detectDone, total: vm.detectTotal,
                                        titleFont: .subheadline)
                .padding(.horizontal, 40)
                Text("This file’s results will appear as soon as the scan reaches it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Image(systemName: "magnifyingglass.circle")
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                Text("“\(name)” hasn’t been scanned yet")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Run a scan to see what sensitive data this file contains.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    onScan()
                } label: {
                    Label("Scan now", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    ContentView(settings: ScanSettings(), vm: ScanViewModel(), insightsStore: InsightsStore())
}
