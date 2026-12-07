// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import AppKit
import WidgetKit

/// The Mac shell: a NavigationSplitView sidebar (Home / Files / Photos /
/// Insights) over
/// the same shared state the iOS tab shell owns. Also the home of the
/// cross-cutting behaviors ContentView hosts on iOS — post-scan side effects
/// (Insights record, badge, widget, reminder), the Dashboard auto-open policy
/// (window brings-forward, never steals focus from another app), the
/// debounced silent settings-change rescan, and appearance application.
struct MacRootView: View {
    @ObservedObject var settings: ScanSettings
    @ObservedObject var vm: ScanViewModel
    @ObservedObject var insightsStore: InsightsStore
    /// The places Scan My Mac covers (issue #78), shared with Settings ▸ Places.
    @ObservedObject var places: MacPlacesStore
    @ObservedObject private var router = MacActionRouter.shared

    /// Photo-scan state is owned HERE, not inside the photo view: the Photos
    /// sidebar section is torn down whenever the user switches sections, and
    /// results (plus revealed values and AI verdicts) must survive that the same
    /// way the folder scan's do. Its own dashboard VM keeps photo findings out of
    /// the shared folder-scan state.
    @StateObject private var photoScanner = PhotoOCRScanner()
    @StateObject private var photoDashboardVM = ScanViewModel()

    @State private var selectedTab: AppTab = .home
    @State private var scanIntent: ScanIntent?
    /// Consumable export-request flag (menu ⇧⌘E / Dock). Set true + switch to the
    /// Scan section; MacScanView consumes it on appear/change and resets it. A
    /// consumable binding — not a fire-and-forget notification — so it can't be
    /// lost when MacScanView isn't mounted/subscribed yet at the moment the
    /// command fires from another section.
    @State private var exportRequested = false
    /// A command asked to pick images NOW (File ▸ Scan Photos… / Dock). Consumed by
    /// PhotoScanContent, which opens the image panel — so that menu item does what
    /// its ellipsis promises rather than merely selecting the section.
    @State private var photoPickRequested = false
    /// The Dock menu asked for Scan My Mac. Consumed by MacScanView, the same consumable
    /// shape as `exportRequested` and for the same reason.
    @State private var scanMyMacRequested = false
    /// Armed only by user-initiated content scans (Scan section / menu / Dock) —
    /// the Dashboard window opens once when that scan completes; silent rescans
    /// never arm it (exact iOS `autoShowDashboardOnScan` semantics).
    @State private var autoShowDashboardOnScan = false
    /// InsightsStore.resetGeneration captured when the current scan began, so a
    /// mid-scan "Clear History" suppresses recording it.
    @State private var scanStartResetGeneration = 0
    /// Debounce task for the silent settings-change rescan.
    @State private var settingsRescanTask: Task<Void, Never>?

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            List(selection: sidebarSelection) {
                Label("Home", systemImage: "house.fill").tag(AppTab.home)
                Label("Files", systemImage: "magnifyingglass").tag(AppTab.scan)
                // Photos is a SIBLING of the file scan, not a modal: same window,
                // same toolbar, same push navigation (a macOS sheet renders no
                // toolbar at all, which silently ate the reveal / overflow
                // controls the file scan has).
                Label("Photos", systemImage: "photo.badge.magnifyingglass").tag(AppTab.photos)
                Label("Insights", systemImage: "chart.line.uptrend.xyaxis").tag(AppTab.insights)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            switch selectedTab {
            case .home:
                HomeView(settings: settings, vm: vm, insightsStore: insightsStore,
                         selectedTab: $selectedTab, scanIntent: $scanIntent)
            case .scan:
                MacScanView(settings: settings, vm: vm, insightsStore: insightsStore,
                            places: places,
                            scanIntent: $scanIntent,
                            autoShowDashboardOnScan: $autoShowDashboardOnScan,
                            exportRequested: $exportRequested,
                            scanMyMacRequested: $scanMyMacRequested,
                            onScanPhotos: { selectedTab = .photos })
            case .photos:
                PhotoScanContent(settings: settings, insightsStore: insightsStore,
                                 scanner: photoScanner, dashboardVM: photoDashboardVM,
                                 isModal: false,
                                 pickRequested: $photoPickRequested)
            case .insights:
                InsightsView(store: insightsStore, embedInNavigationStack: true)
            }
        }
        .macWindowPrivacy()
        .onAppear { onLaunch() }
        .onChange(of: router.pending) { consumeRouterAction() }
        // Places' statuses are recomputed when the app comes back to the front: that is
        // when someone returns from System Settings (Downloads turned on or off) or from
        // the Finder (a folder deleted or moved).
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            places.refresh(settings)
        }
        // Turning "Remember folders" off forgets every place; on shows them again.
        .onChange(of: settings.rememberLastFolder) { places.refresh(settings) }
        // Appearance: one property replaces the whole iOS WindowStyleApplier —
        // NSApp.appearance is process-wide (all windows, sheets, panels, and
        // windows created later) and nil reverts to System cleanly.
        .onChange(of: settings.theme) { applyAppearance() }
        // The iOS "silent re-scan on Settings dismissal": the Mac Settings scene
        // has no dismissal moment, so a 750ms-debounced change of any
        // scan-affecting setting triggers the same silent re-find + re-detect
        // (never arming the dashboard auto-open). SPEC §5 divergence register.
        .onChange(of: settings.recursive) { scheduleSilentRescan() }
        .onChange(of: settings.includeHidden) { scheduleSilentRescan() }
        .onChange(of: settings.sensitivity) { scheduleSilentRescan() }
        .onChange(of: settings.disabledChecks) { scheduleSilentRescan() }
        // Post-scan side effects — the Mac home of ContentView's
        // onChange(vm.isDetecting) block, kept behavior-identical.
        .onChange(of: vm.isDetecting) { _, detecting in
            if detecting {
                scanStartResetGeneration = insightsStore.resetGeneration
                return
            }
            handleScanCompleted()
        }
    }

    /// List(selection:) wants an Optional; the shell never actually clears it.
    private var sidebarSelection: Binding<AppTab?> {
        Binding(get: { selectedTab }, set: { if let v = $0 { selectedTab = v } })
    }

    // MARK: - Launch

    private func onLaunch() {
        applyAppearance()
        vm.insightsStore = insightsStore
        #if DEBUG
        // RootTabView.onAppear parity — this was wired on iOS ONLY, so `-reportEverything`
        // was a silent no-op on macOS and the sensitivity came purely from whatever the
        // container happened to hold. `ScanSettings.init` derives the default from stored
        // state: a container that has completed a scan has a `lastScanDate` and migrates to
        // `.everything`, a fresh one gets `.highOnly`. So the macOS UI suite passed on a
        // developer's lived-in container and failed on CI, where the FIRST test ran against
        // a virgin container, saw its seeded MEDIUM/LOW findings filtered out ("No
        // high-risk findings, Read text from 2 photos"), and found no Reveal control — while
        // every later test passed because that first scan had written `lastScanDate`.
        // That is why exactly one test failed, always the alphabetically first one.
        // (The level is now stored at the first launch, so a fresh container keeps
        // `.highOnly` after its first scan too, and this flag is the only thing that
        // widens it for a test.)
        if LaunchOptions.reportEverything { settings.sensitivity = .everything }
        #endif
        // Seed a demo folder for previews/UI tests (DEBUG only), else restore EVERY
        // allowed place (issue #78) — RootTabView.onAppear parity. This used to restore
        // only the most recent folder (`resolveBookmark()`), so a person who had allowed
        // Downloads and Documents reopened the app on one of them, and the scan bar's
        // button covered half of what they had allowed.
        if !vm.hasFolder, let demo = LaunchOptions.seedDemoFolder ?? LaunchOptions.demoFolder {
            applySettingsToVM()
            vm.selectFolder(demo)
        } else if !vm.hasFolder {
            MacPlaces.restore(into: vm, from: settings)
        }
        // Reads only places that have a record, so a fresh container (a CI runner, the
        // hosted unit-test app) reads no folder at all, and ~/Downloads is never read
        // before the person clicked Allow on it.
        places.refresh(settings)
        consumeRouterAction()
        // DEBUG launch hooks: jump straight to a section for screenshots/tests.
        if LaunchOptions.openInsights { selectedTab = .insights }
        else if LaunchOptions.openDashboard { selectedTab = .scan; scanIntent = .openDashboard }
        else if LaunchOptions.seedPhotos { selectedTab = .photos }
        else if LaunchOptions.startOnScanTab { selectedTab = .scan }
    }

    private func applyAppearance() {
        switch settings.theme {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // MARK: - Router (menu bar / Dock menu)

    private func consumeRouterAction() {
        guard let action = router.pending else { return }
        switch action {
        case .scanFolder:
            selectedTab = .scan; scanIntent = .pickFolder
        case .scanPhotos:
            // The menu item is "Scan Photos…" — the ellipsis promises a chooser, so
            // open one (its sibling "Scan a Folder…" opens NSOpenPanel). Without the
            // request it was an exact duplicate of View ▸ Photos ⌘3.
            selectedTab = .photos
            photoPickRequested = true
        case .scanMyMac:
            selectedTab = .scan
            scanMyMacRequested = true   // consumed by MacScanView on appear/change
        case .rescan:
            // Rescan = re-run detection over the found documents (arms the
            // dashboard, like the results-bar Rescan).
            guard vm.hasFolder, !vm.documents.isEmpty else { break }
            autoShowDashboardOnScan = true
            applySettingsToVM()
            vm.scanContents()
        case .refreshFileList:
            // Refresh = re-enumerate the folder (+ re-detect if already
            // scanned) — DISTINCT from Rescan, matching SPEC §2.8's two actions.
            guard vm.hasFolder else { break }
            applySettingsToVM()
            vm.scan(thenScanContents: vm.hasScanned)
        case .exportReport:
            guard vm.hasScanned else { break }
            selectedTab = .scan
            exportRequested = true   // consumed by MacScanView on appear/change
        case .openDashboard:
            selectedTab = .scan; scanIntent = .openDashboard
        case .openAllFindings:
            openWindow(id: MacWindowID.allFindings)
        case .openInsights:
            selectedTab = .insights
        case .openHome:
            selectedTab = .home
        case .openScan:
            selectedTab = .scan
        case .openPhotos:
            selectedTab = .photos
        }
        router.pending = nil
    }

    // MARK: - Silent settings rescan (debounced)

    private func scheduleSilentRescan() {
        settingsRescanTask?.cancel()
        guard vm.hasScanned else { return }
        settingsRescanTask = Task {
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard !Task.isCancelled else { return }
            applySettingsToVM()
            // Re-find + re-detect so subfolder/hidden changes are reflected too.
            // Never arms autoShowDashboardOnScan — silent, like the iOS
            // Settings-sheet dismissal path.
            vm.scan(thenScanContents: true)
        }
    }

    private func applySettingsToVM() {
        vm.applySettings(recursive: settings.recursive,
                         includeHidden: settings.includeHidden,
                         checks: settings.enabledChecks,
                         sensitivity: settings.sensitivity,
                         allDetectorsDisabled: settings.allDetectorsDisabled)
    }

    // MARK: - Post-scan side effects (iOS ContentView parity)

    private func handleScanCompleted() {
        // Record into Insights unless history was cleared mid-scan or the user
        // opted out (preventive — nothing written, not written-then-deleted).
        // `recordLocationPath`, not the first folder's path: with every place restored
        // a scan can cover several folders, and recording that under one of them would
        // make a later scan of that one folder alone report the others' findings as
        // resolved (ScanViewModel.recordLocationPath, ScanCompletion on iOS).
        if vm.hasScanned, settings.saveScanHistory, let location = vm.recordLocationPath,
           insightsStore.resetGeneration == scanStartResetGeneration {
            insightsStore.recordScan(
                folderPath: location,
                folderName: vm.folderName,
                totalFiles: vm.documents.count,
                findingsByPath: vm.findingsByPath)
        }
        // Dock badge = current exposure (same number as Home's Overall card and
        // the widget; NSDockTile — no notification permission involved).
        NotificationManager.setBadge(insightsStore.currentExposure.total)
        // Widget snapshot + timeline reload (aggregates only).
        WidgetData.write(insightsStore.makeWidgetData())
        WidgetCenter.shared.reloadAllTimelines()
        settings.lastScanDate = Date()
        if settings.reminderEnabled {
            NotificationManager.scheduleReminderIfNeeded(
                lastScanDate: settings.lastScanDate,
                intervalDays: settings.reminderDays)
        }
        // Dashboard auto-open, Mac-tempered (design §4 §2.11): a user-initiated
        // scan OPENS (or brings forward) the Dashboard window once; openWindow
        // never steals focus from another app; silent rescans never arm this.
        if vm.hasScanned && autoShowDashboardOnScan && !LaunchOptions.noAutoDashboard {
            openWindow(id: MacWindowID.dashboard)
        }
        autoShowDashboardOnScan = false
        if LaunchOptions.openDashboard { openWindow(id: MacWindowID.dashboard) }
        if LaunchOptions.openAllFindings { openWindow(id: MacWindowID.allFindings) }
        // A scan is where an unreadable place shows itself; re-read the statuses so its
        // banner appears beside the partial result.
        places.refresh(settings)
    }
}

