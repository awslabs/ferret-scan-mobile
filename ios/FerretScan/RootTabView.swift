// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// (AppTab and ScanIntent moved to Platform/AppNavigation.swift — the Mac shell
// consumes the same section/intent vocabulary through its sidebar.)

/// The app's navigation shell: a 3-tab bar (Home / Scan / Insights) with Settings
/// reachable from Home. Owns the shared scan + insights state so every tab sees
/// the same data — no more isolated sheet-islands that can't reach each other.
struct RootTabView: View {
    @ObservedObject var settings: ScanSettings

    // Shared state, owned here so Home, Scan, and Insights all observe the same
    // scan results and history.
    @StateObject private var vm = ScanViewModel()
    @StateObject private var insightsStore = InsightsStore()

    @State private var selectedTab: AppTab = .home
    /// A one-shot intent set by Home's launch tiles; ContentView consumes it when
    /// the Scan tab appears (robust even if the Scan tab was never rendered yet).
    @State private var scanIntent: ScanIntent?
    @ObservedObject private var shortcuts = ShortcutRouter.shared
    /// The first-launch places screen ("Where should Ferret Scan look?", issue #78).
    @State private var showingPlacesSetup = false
    /// Set by the Scan tab's "Scan again" on a device scan's results. Home starts the
    /// device scan when it sees this and clears it: the scan's progress and its Stop are
    /// on Home's card, and Home owns the scan (the mirror of `scanIntent`).
    @State private var deviceScanRequested = false

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(settings: settings, vm: vm, insightsStore: insightsStore,
                     selectedTab: $selectedTab, scanIntent: $scanIntent,
                     deviceScanRequested: $deviceScanRequested)
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)

            ContentView(settings: settings, vm: vm, insightsStore: insightsStore,
                        scanIntent: $scanIntent,
                        onScanDeviceAgain: {
                            deviceScanRequested = true
                            selectedTab = .home
                        })
                .tabItem { Label("Scan", systemImage: "magnifyingglass") }
                .tag(AppTab.scan)

            InsightsView(store: insightsStore, embedInNavigationStack: true)
                .tabItem { Label("Insights", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(AppTab.insights)
        }
        .onAppear {
            // Let the folder VM keep Insights in sync when AI adjusts confidence.
            vm.insightsStore = insightsStore
            #if DEBUG
            if LaunchOptions.reportEverything { settings.sensitivity = .everything }
            #endif
            // Seed a demo folder for previews/UI tests (DEBUG only), else restore
            // a remembered folder (opt-in, default off). Done here — not in a tab —
            // so it runs regardless of which tab renders first.
            if !vm.hasFolder, let demo = LaunchOptions.seedDemoFolder ?? LaunchOptions.demoFolder {
                vm.applySettings(recursive: settings.recursive,
                                 includeHidden: settings.includeHidden,
                                 checks: settings.enabledChecks,
                                 sensitivity: settings.sensitivity,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
                vm.selectFolder(demo)
            } else if !vm.hasFolder, !LaunchOptions.seedDeviceScan {
                // (Not with -seedDeviceScan: Home shows made-up results for that hook, and
                // this listing would replace them when it finished. Always false in Release.)
                //
                // Every ALLOWED place, so the restored offer covers what the device scan
                // covers. A place whose access was lost is left out: restoring it alone
                // failed the walk and opened on "Couldn't read that folder", whose only
                // offer is some other folder. Home's banner offers Allow again instead.
                // An empty list is ignored by selectFolders.
                let restored = PlacesFlow.scanRoots(settings.resolveBookmarks(),
                                                    places: settings.places(probe: true))
                if !restored.isEmpty {
                    vm.applySettings(recursive: settings.recursive,
                                     includeHidden: settings.includeHidden,
                                     checks: settings.enabledChecks,
                                     sensitivity: settings.sensitivity,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
                    vm.selectFolders(restored, restored: true)
                }
            }
            // Read before consumeShortcut() clears it: a launch from a Quick Action goes
            // where the action said, not to the first-launch screen.
            let launchedFromShortcut = shortcuts.pending != nil
            consumeShortcut()
            // First launch: ask where to look, once (issue #78, decision 2). Never over a
            // screen this launch asked for (a Quick Action, a UI-test or preview hook).
            if PlacesFlow.shouldOfferSetup(defaults: .standard,
                                           forced: LaunchOptions.showPlacesSetup,
                                           suppressed: LaunchOptions.suppressPlacesSetup || launchedFromShortcut) {
                // One run-loop turn later: a sheet requested in the root view's first
                // onAppear can be dropped while the window is still being set up (the
                // same reason ContentView defers its dashboard sheet).
                DispatchQueue.main.async { showingPlacesSetup = true }
            }
            // DEBUG launch hooks: jump straight to a tab for screenshots/UI tests.
            if LaunchOptions.openInsights { selectedTab = .insights }
            else if LaunchOptions.openDashboard { selectedTab = .scan; scanIntent = .openDashboard }
            // -seedPhotos: land on Scan and present the Photo Scan sheet, which
            // seeds itself (the picker is out-of-process, so this is the only way
            // to UI-test the photo flow). Uses the same .pickPhotos intent that
            // presents the sheet; PhotoScanView injects the synthetic results.
            else if LaunchOptions.seedPhotos { selectedTab = .scan; scanIntent = .pickPhotos }
            else if LaunchOptions.startOnScanTab { selectedTab = .scan }
        }
        .onChange(of: shortcuts.pending) { _ in consumeShortcut() }
        // Marked as shown however it closes; the screen also marks it when it disappears.
        .sheet(isPresented: $showingPlacesSetup,
               onDismiss: { PlacesFlow.markSetupShown(defaults: .standard) }) {
            DeviceScanSetupView(settings: settings)
        }
    }

    /// Route a pending home-screen Quick Action to the right tab + intent.
    private func consumeShortcut() {
        guard let type = shortcuts.pending else { return }
        switch type {
        case "com.awslabs.ferretscan.scanFolder":
            selectedTab = .scan
            scanIntent = .pickFolder
        case "com.awslabs.ferretscan.scanPhotos":
            selectedTab = .scan
            scanIntent = .pickPhotos
        case "com.awslabs.ferretscan.openDashboard":
            selectedTab = .scan
            scanIntent = .openDashboard
        case "com.awslabs.ferretscan.scanLastFolder":
            selectedTab = .scan
            scanIntent = .rescanLastFolder
        case "com.awslabs.ferretscan.openInsights":
            selectedTab = .insights
        default:
            break
        }
        shortcuts.pending = nil
    }
}
