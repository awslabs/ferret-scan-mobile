// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UIKit

/// Routes home-screen Quick Actions (and any future deep links) to the UI. The
/// app delegate captures the shortcut; RootTabView observes and acts on it.
final class ShortcutRouter: ObservableObject {
    static let shared = ShortcutRouter()
    @Published var pending: String?
}

/// Minimal app delegate solely to receive Quick Action taps, which SwiftUI's
/// App lifecycle does not surface directly.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Cold-launch via a shortcut: capture it for RootTabView to consume.
        if let item = options.shortcutItem {
            ShortcutRouter.shared.pending = item.type
        }
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

/// Scene delegate to receive shortcut taps while the app is already running.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene,
                     performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        ShortcutRouter.shared.pending = shortcutItem.type
        completionHandler(true)
    }
}

@main
struct FerretScanApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // App-owned settings so the appearance choice can drive the whole window
    // (including sheets) via preferredColorScheme.
    @StateObject private var settings = ScanSettings()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Point the engine's transient extraction at the app's writable temp dir
        // before any scan (parity with macOS; a harmless no-op on iOS, where
        // $TMPDIR is already the container tmp the engine would use).
        Scanner.configureScratchDir()
        // Anonymous usage telemetry — dormant unless a build injected an App ID
        // (see project.yml TelemetryDeckAppID + SPEC §7.1). App.launched carries
        // the first-launch bit (activation funnel) and why AI is / isn't
        // available (so we know what blocks the majority) — enums/bools only.
        Telemetry.configure()
        Telemetry.send(.appLaunched, [
            .flag(.firstLaunch, Telemetry.markFirstLaunchIfNeeded()),
            .choice(.aiCapability(.init(AIVerifier.capability))),
            // Config posture: coarse fraction of detectors enabled (is the 19-
            // toggle surface under-used?). A bucket, never the exact combination.
            .choice(.detectorsEnabled(Telemetry.detectorsEnabledBucket())),
        ])
        // Purge any scratch copies left by a prior process that was killed before
        // it could clean up (crash / low-memory kill), so no scanned plaintext is
        // present at launch before the user starts a new scan.
        ScanViewModel.purgeScratch()
        // Also sweep any exported report left behind by a crash mid-share (the
        // normal path deletes reports when the share sheet closes).
        ScanViewModel.purgeLeftoverReports()
        // Request notification permission (badge + reminder). Same XCUITest suppression
        // as FerretScanMacApp: a permission modal is a focus thief, and a UI suite should
        // not depend on whether the container has already answered it.
        //
        // `XCTestConfigurationFilePath` alone never matched here: iOS sets it in the TEST
        // RUNNER, not in an app launched by `XCUIApplication`. The prompt therefore came up
        // on every fresh simulator, left the scene inactive until the first tap, and was
        // then dismissed by XCUITest's default handler tapping "Allow" (seen in CI run
        // 36424070243). `FERRET_UI_TESTING` is set by the UI suites' shared launch
        // factory, `makeAppUnderTest()`.
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        let underXCUITest = env["FERRET_UI_TESTING"] == "1" || env["XCTestConfigurationFilePath"] != nil
        #else
        let underXCUITest = false
        #endif
        if !underXCUITest {
            NotificationManager.requestPermission()
        }
        // Schedule scan reminder on launch if enabled.
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: "reminderEnabled") as? Bool ?? true
        let days = (defaults.object(forKey: "reminderDays") as? Int) ?? 14
        let lastScan = defaults.object(forKey: "lastScanDate") as? Date
        if enabled {
            NotificationManager.scheduleReminderIfNeeded(lastScanDate: lastScan, intervalDays: days)
        }
        // DEBUG preview hook: -theme <system|light|dark> presets appearance.
        if let t = LaunchOptions.theme {
            UserDefaults.standard.set(t, forKey: "appTheme")
        }
        #if DEBUG
        // -aiStub / -aiStubUnavailable: canned AI verifier so the second-opinion UI
        // is testable without Apple Intelligence. Same hook as the Mac app — it was
        // wired there only, so the flag silently did nothing on iOS. No-op unset.
        DebugStubVerifier.installIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(settings: settings)
                // Drive appearance at the WINDOW level (not SwiftUI's
                // preferredColorScheme): the window's overrideUserInterfaceStyle
                // cascades to every sheet/cover uniformly and reverts to System
                // correctly (.unspecified) — which preferredColorScheme(nil) does
                // not once a sheet host has cached an explicit scheme.
                .background(WindowStyleApplier(style: settings.theme.uiStyle))
                .onAppear { registerQuickActions() }
        }
        // Wipe scratch copies when the app leaves the foreground so scanned
        // plaintext never sits on disk while backgrounded (the iOS analog of
        // Android's ON_STOP wipe). deinit covers VM teardown; this covers
        // backgrounding without destruction.
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                ScanViewModel.purgeScratch()
            }
            // Note: the app-icon badge is NOT cleared on open. It reflects
            // cumulative unresolved exposure (AV-style), so it persists until
            // findings are actually resolved (redact/suppress/delete — see the
            // a later scan). Reset History (Insights) also zeroes it.
        }
    }

    private func registerQuickActions() {
        var shortcuts: [UIApplicationShortcutItem] = [
            // Always-visible scan shortcuts so a long-press on the app icon can start
            // a scan directly — the primary action, matching the two buttons on the
            // empty state. These lead the list (above Dashboard/Insights).
            UIApplicationShortcutItem(
                type: "com.awslabs.ferretscan.scanFolder",
                localizedTitle: "Scan a Folder",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "folder.badge.plus")),
            UIApplicationShortcutItem(
                type: "com.awslabs.ferretscan.scanPhotos",
                localizedTitle: "Scan Photos",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "photo.badge.magnifyingglass")),
            UIApplicationShortcutItem(
                type: "com.awslabs.ferretscan.openDashboard",
                localizedTitle: "Dashboard",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "gauge.with.dots.needle.33percent")),
            UIApplicationShortcutItem(
                type: "com.awslabs.ferretscan.openInsights",
                localizedTitle: "Insights",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "chart.line.uptrend.xyaxis")),
        ]
        // Allowed folder places only, the same ones the launch restore re-opens: a place
        // whose access was lost would make the shortcut open nothing. (`places()` already
        // reports every folder as not set up while Keep access between launches is off.)
        let allowedFolders = settings.places(probe: true)
            .filter { $0.kind.isFolder && $0.kind != .appFolder && $0.status == .allowed }.count
        if let title = PlacesFlow.rescanShortcutTitle(allowedFolders: allowedFolders) {
            shortcuts.insert(
                UIApplicationShortcutItem(
                    type: "com.awslabs.ferretscan.scanLastFolder",
                    // Several places can be allowed, so "Last Folder" would misname the
                    // shortcut then; the type string stays for the router.
                    localizedTitle: title,
                    localizedSubtitle: nil,
                    icon: UIApplicationShortcutIcon(systemImageName: "arrow.clockwise")),
                at: 0)
        }
        UIApplication.shared.shortcutItems = shortcuts
    }
}

/// Applies an appearance override to the host UIWindow so it cascades to every
/// presented sheet and full-screen cover (which SwiftUI's preferredColorScheme
/// does not reliably reach, and cannot revert to System). Invisible; updates the
/// window's overrideUserInterfaceStyle whenever the chosen style changes.
private struct WindowStyleApplier: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: .zero)
        v.isHidden = true
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // Defer so the view is in the window hierarchy when we walk to the window.
        DispatchQueue.main.async {
            uiView.window?.overrideUserInterfaceStyle = style
            // Also set it on all connected foreground windows, so sheets/covers
            // hosted in the same scene flip immediately.
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes
            where scene.activationState == .foregroundActive {
                for window in scene.windows { window.overrideUserInterfaceStyle = style }
            }
        }
    }
}
