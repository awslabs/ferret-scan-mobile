// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import AppKit

/// Routes menu-bar commands and Dock-menu actions into the UI — the Mac analog
/// of iOS's ShortcutRouter (whose `pending`-then-consume shape it reuses).
final class MacActionRouter: ObservableObject {
    static let shared = MacActionRouter()

    enum Action: String {
        case scanFolder, scanPhotos, scanMyMac
        case rescan, refreshFileList, exportReport
        case openDashboard, openAllFindings, openInsights, openHome, openScan, openPhotos
    }

    @Published var pending: Action?
}

/// App delegate: Dock menu (the Quick Actions analog) + terminate-time privacy
/// cleanup (clipboard + scratch best-effort; the launch reapers are the real
/// backstop for a crash).
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        func add(_ title: String, _ action: MacActionRouter.Action, at index: Int? = nil) {
            let item = NSMenuItem(title: title, action: #selector(dockAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
            if let index { menu.insertItem(item, at: index) } else { menu.addItem(item) }
        }
        add("Scan a Folder", .scanFolder)
        add("Scan Photos", .scanPhotos)
        add("Dashboard", .openDashboard)
        add("Insights", .openInsights)
        // The iOS Quick Action rule, for places: shown at slot 0 only when keeping
        // folders is on AND a place is actually stored. It scans every place, so it is
        // named for that (issue #78) rather than "Scan Last Folder".
        if MacPlaces.dockOffersScanMyMac(UserDefaults.standard) {
            add("Scan My Mac", .scanMyMac, at: 0)
        }
        return menu
    }

    @objc private func dockAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = MacActionRouter.Action(rawValue: raw) else { return }
        MacActionRouter.shared.pending = action
    }

    #if DEBUG
    /// -centerWindow: pin the main window to the MAIN screen, overriding a frame
    /// restored onto a secondary display. Screenshot verification renders from the
    /// screen buffer, so an off-display window otherwise captures that display.
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard LaunchOptions.centerWindow else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            // NSScreen.main is the FOCUSED screen, not the primary one — using it
            // left the window on whichever display had focus. The primary screen
            // is the one whose frame origin is (0,0), i.e. screens.first.
            guard let screen = NSScreen.screens.first,
                  let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil })
            else { return }
            let size = window.frame.size
            let origin = NSPoint(x: screen.visibleFrame.midX - size.width / 2,
                                 y: screen.visibleFrame.midY - size.height / 2)
            window.setFrameOrigin(origin)
            window.makeKeyAndOrderFront(nil)
        }
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) {
        // Clipboard: the in-process expiry timer dies with us — clear a
        // still-matching copy on the way out (docs/macos-design.md §5.3).
        SecureClipboard.clearOnTerminate()
        // Scratch: best-effort sweep; the launch reaper covers a hard kill.
        ScanViewModel.purgeScratch()
    }
}

@main
struct FerretScanMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate

    // Shared state owned at the App level so the main window AND the Dashboard /
    // All Findings windows observe the same scan results and history — the Mac
    // analog of RootTabView's ownership.
    @StateObject private var settings = ScanSettings()
    @StateObject private var vm = ScanViewModel()
    @StateObject private var insightsStore = InsightsStore()
    /// Places (issue #78), read by the main window AND the Settings window, so a place
    /// allowed in one is shown in the other without waiting for a relaunch.
    @StateObject private var placesStore = MacPlacesStore()

    init() {
        // Point the engine's transient extraction at the app's writable temp dir
        // BEFORE any scan — fixes the sandboxed-macOS embedded-media metadata loss
        // (Scanner.configureScratchDir / mobile-shared SetScratchDir).
        Scanner.configureScratchDir()
        // Same launch sequence as iOS (FerretScanApp.init), Mac-adjusted:
        Telemetry.configure()
        Telemetry.send(.appLaunched, [
            .flag(.firstLaunch, Telemetry.markFirstLaunchIfNeeded()),
            .choice(.aiCapability(.init(AIVerifier.capability))),
            .choice(.detectorsEnabled(Telemetry.detectorsEnabledBucket())),
        ])
        // Purge scratch/report leftovers from a prior crash/kill.
        ScanViewModel.purgeScratch()
        ScanViewModel.purgeLeftoverReports()
        // Clipboard launch reaper: clear (or re-arm) a copy a dead process left
        // pending — the pasteboard analog of the scratch reaper above.
        SecureClipboard.reapAtLaunch()
        // Reminder (default on, like iOS). Badge does NOT need this permission
        // on macOS (NSDockTile), only the reminder notification does.
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: ScanSettings.Keys.reminderEnabled) as? Bool ?? true
        // Suppress the permission prompt when running under XCUITest. This was my first
        // (wrong) theory for the macOS UI CI failure — the real cause was `-reportEverything`
        // being wired on the iOS shell only, see MacRootView.onLaunch. The guard is kept on
        // its own merits: a permission modal is a genuine focus thief, and a UI suite should
        // not depend on whether the container has already answered it. `XCTestConfigurationFilePath`
        // is set by testmanagerd on the app-under-test. DEBUG-only, invisible to a human.
        // `FERRET_UI_TESTING` comes from the UI suites' shared launch factory
        // (`makeAppUnderTest()`); on iOS the testmanagerd variable is NOT set on the
        // app-under-test, so the explicit flag is what makes the two shells agree.
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        let underXCUITest = env["FERRET_UI_TESTING"] == "1" || env["XCTestConfigurationFilePath"] != nil
        #else
        let underXCUITest = false
        #endif
        if enabled && !underXCUITest {
            NotificationManager.requestPermission()
            let days = (defaults.object(forKey: ScanSettings.Keys.reminderDays) as? Int) ?? 14
            let lastScan = defaults.object(forKey: ScanSettings.Keys.lastScanDate) as? Date
            NotificationManager.scheduleReminderIfNeeded(lastScanDate: lastScan, intervalDays: days)
        }
        // DEBUG preview hook: -theme <system|light|dark> presets appearance.
        if let t = LaunchOptions.theme {
            UserDefaults.standard.set(t, forKey: ScanSettings.Keys.theme)
        }
        #if DEBUG
        // -aiStub: canned AI verifier so the second-opinion UI can be verified
        // on machines without Apple Intelligence. No-op without the flag.
        DebugStubVerifier.installIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            MacRootView(settings: settings, vm: vm, insightsStore: insightsStore,
                        places: placesStore)
                .frame(minWidth: 900, minHeight: 600)
        }
        .commands { MacCommands() }

        // Dashboard and All Findings are real windows (docs/macos-design.md §4
        // §2.5/§2.11): long-lived browse surfaces, not modal sheets. Their
        // toolbar "Done" dismisses the window. Both can render revealed values,
        // so both carry the window capture exclusion.
        Window("Dashboard", id: MacWindowID.dashboard) {
            DashboardView(vm: vm, coverageCaveat: settings.coverageCaveat)
                .macWindowPrivacy()
        }
        .defaultSize(width: 660, height: 760)

        Window("All Findings", id: MacWindowID.allFindings) {
            AllFindingsView(vm: vm)
                .macWindowPrivacy()
        }
        .defaultSize(width: 760, height: 820)

        // The standard macOS Settings scene (⌘,), as two tabs: General (the shared
        // SettingsView) and Places (issue #78). The iOS "silent re-scan on Settings
        // dismissal" trigger has no dismissal moment here — MacRootView debounces
        // settings changes instead.
        Settings {
            MacSettingsView(settings: settings, places: placesStore, currentFolders: vm.folders)
        }
    }
}

/// Window scene identifiers (openWindow targets).
enum MacWindowID {
    static let dashboard = "dashboard"
    static let allFindings = "allFindings"
}

/// The menu-bar command set — every entry funnels into the same ScanIntent /
/// router vocabulary the rest of the app already speaks. Shortcuts follow the
/// design's keyboard map (§4 §2.0): ⌘O folder, ⇧⌘O photos, ⌘R rescan, ⌥⌘R
/// refresh (DISTINCT actions), ⇧⌘E export (not ⌘E — "Use Selection for Find"),
/// ⌘D dashboard, ⇧⌘F all findings, ⌘1/2/3/4 sections (in SIDEBAR order:
/// Home / Files / Photos / Insights — Photos previously had no menu entry or
/// shortcut at all, and the numbering skipped it).
struct MacCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Scan a Folder…") { send(.scanFolder) }
                .keyboardShortcut("o", modifiers: .command)
            Button("Scan Photos…") { send(.scanPhotos) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("Rescan") { send(.rescan) }
                .keyboardShortcut("r", modifiers: .command)
            Button("Refresh File List") { send(.refreshFileList) }
                .keyboardShortcut("r", modifiers: [.command, .option])
            Divider()
            Button("Export Report…") { send(.exportReport) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandGroup(after: .sidebar) {
            Divider()
            Button("Home") { send(.openHome) }
                .keyboardShortcut("1", modifiers: .command)
            // "Files" matches the sidebar row; it used to read "Scan", so the menu
            // and the sidebar named the same destination differently.
            Button("Files") { send(.openScan) }
                .keyboardShortcut("2", modifiers: .command)
            Button("Photos") { send(.openPhotos) }
                .keyboardShortcut("3", modifiers: .command)
            Button("Insights") { send(.openInsights) }
                .keyboardShortcut("4", modifiers: .command)
            Divider()
            Button("Dashboard") { send(.openDashboard) }
                .keyboardShortcut("d", modifiers: .command)
            Button("All Findings") { send(.openAllFindings) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }
    }

    private func send(_ action: MacActionRouter.Action) {
        MacActionRouter.shared.pending = action
    }
}
