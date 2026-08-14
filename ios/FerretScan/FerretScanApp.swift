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
        // Request notification permission (badge + reminder).
        NotificationManager.requestPermission()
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
            // Enhanced roadmap). Reset History (Insights) also zeroes it.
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
        if settings.rememberLastFolder && settings.resolveBookmark() != nil {
            shortcuts.insert(
                UIApplicationShortcutItem(
                    type: "com.awslabs.ferretscan.scanLastFolder",
                    localizedTitle: "Scan Last Folder",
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

/// DEBUG-only launch hooks used to preview screens and drive UI tests without
/// the system folder picker (e.g. `-seedLarge -autoScan -openAllFindings`).
///
/// These exist ONLY so screenshots and XCUITests can reach deep screens
/// deterministically. Every accessor reads from `debugArgs`, which is empty in
/// Release builds — so in a shipped app all of these are inert no-ops and the
/// demo-seeding code below is compiled out entirely.
enum LaunchOptions {
    /// Launch arguments, but ONLY in DEBUG. In Release this is always empty, so
    /// every hook returns its "off" value and cannot be triggered.
    private static var debugArgs: [String] {
        #if DEBUG
        return ProcessInfo.processInfo.arguments
        #else
        return []
        #endif
    }

    private static func value(after flag: String) -> String? {
        let args = debugArgs
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// -demoFolder <path> opens a folder on launch (the app's own Documents
    /// container is not security-scoped, so no bracketing is needed there).
    static var demoFolder: URL? { value(after: "-demoFolder").map { URL(fileURLWithPath: $0) } }

    /// -autoScan runs the content scan automatically once the demo folder loads.
    static var autoScan: Bool { debugArgs.contains("-autoScan") }

    /// -openFile <name> pushes the detail view for a file after auto-scan.
    static var openFile: String? { value(after: "-openFile") }

    /// -reveal turns on raw-value reveal in the auto-opened detail view.
    static var reveal: Bool { debugArgs.contains("-reveal") }

    /// -expandFirst expands the first finding row in the detail view.
    static var expandFirst: Bool { debugArgs.contains("-expandFirst") }

    /// -openSkipped / -openAllFindings auto-present those sheets; -openDashboard /
    /// -openInsights jump to that tab (consumed in RootTabView).
    static var openSkipped: Bool { debugArgs.contains("-openSkipped") }
    static var openAllFindings: Bool { debugArgs.contains("-openAllFindings") }
    static var openDashboard: Bool { debugArgs.contains("-openDashboard") }
    static var openInsights: Bool { debugArgs.contains("-openInsights") }

    /// -seedDemo/-seedLarge imply the Scan tab (the document-list flow the demo
    /// data drives), so tests land on the right screen after the tab refactor.
    static var startOnScanTab: Bool {
        debugArgs.contains("-seedDemo") || debugArgs.contains("-seedLarge")
            || debugArgs.contains("-openAllFindings") || debugArgs.contains("-openSkipped")
    }

    /// -seedPhotos auto-presents the Photo Scan sheet and injects synthetic scanned
    /// results into it — the ONLY way to UI-test the photo flow, since the system
    /// PhotosPicker is out-of-process and XCUITest can't drive it. The Scan tab
    /// hosts the sheet, so this also implies starting there. Inert in Release.
    static var seedPhotos: Bool { debugArgs.contains("-seedPhotos") }

    /// -noAutoDashboard suppresses the post-scan dashboard so UI tests can assert
    /// on the document list directly (production always auto-opens it).
    static var noAutoDashboard: Bool { debugArgs.contains("-noAutoDashboard") }

    /// -groupBy <type|findings> presets the group mode (preview only).
    static var groupBy: String? { value(after: "-groupBy") }

    /// -theme <system|light|dark> presets appearance (preview only).
    static var theme: String? { value(after: "-theme") }

    /// -seedDemo writes a self-contained demo folder into the app's temp dir and
    /// returns its URL. Used by UI tests so they don't depend on external paths.
    /// -seedLarge writes a bigger, varied folder to exercise grouping/search.
    /// Compiled out of Release builds entirely.
    static var seedDemoFolder: URL? {
        #if DEBUG
        let args = debugArgs
        let large = args.contains("-seedLarge")
        guard large || args.contains("-seedDemo") else { return nil }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DemoDocs", isDirectory: true)
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        // NOTE: these are AWS-reserved documentation example values (the same
        // AKIAIOSFODNN7EXAMPLE key AWS uses in its own docs), not real secrets —
        // they exist so the demo has something for the scanner to detect.
        var files: [String: String] = [
            "contacts.csv": "name,email,card\nJordan,jordan@example.com,5500-0000-0000-0004\n",
            "config.yaml": "db:\n  password: hunter2\n", // pragma: allowlist secret
            "secrets.json": "{\"apiKey\":\"AKIAIOSFODNN7EXAMPLE\"}\n", // pragma: allowlist secret
            "plain.txt": "ordinary harmless text\n",
            "archive.zip": "PK\u{03}\u{04}binary",     // skipped (unsupported)
            "clip.mkv": "\u{00}\u{00}video bytes",       // skipped (unsupported)
        ]

        if large {
            // A spread of types + sizes so grouping and sorting are visible.
            for i in 1...12 { files["report-\(i).txt"] = String(repeating: "lorem ipsum ", count: i * 20) }
            for i in 1...6 { files["data-\(i).csv"] = "a,b,c\n" + String(repeating: "1,2,3\n", count: i * 5) }
            for i in 1...5 { files["notes-\(i).md"] = "# Note \(i)\ncall 206-555-01\(i)3\n" }
            for i in 1...4 { files["service-\(i).go"] = "package main // token AKIAIOSFODNN7EXAMPLE\n" } // pragma: allowlist secret
            for i in 1...4 { files["settings-\(i).json"] = "{\"i\":\(i)}\n" }
            for i in 1...3 { files["deploy-\(i).yaml"] = "env: prod\nkey: value\(i)\n" }
        }

        for (name, body) in files {
            try? body.data(using: .utf8)?.write(to: dir.appendingPathComponent(name))
        }
        return dir
        #else
        return nil
        #endif
    }
}
