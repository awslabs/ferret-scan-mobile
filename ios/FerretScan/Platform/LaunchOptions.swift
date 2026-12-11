// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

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

    /// -reportEverything widens the sensitivity to `.everything` for this launch.
    ///
    /// Needed because the default is now high-risk-only, and the demo fixtures' findings
    /// are mostly medium confidence — so a seeded scan reports nothing and any test about
    /// findings has no data to work with.
    /// NOTE: applying this WRITES `sensitivity` to UserDefaults (the setter persists), so it
    /// changes the setting for that container until something changes it back. Acceptable
    /// because `debugArgs` is DEBUG-only and the caller is `#if DEBUG` — it cannot reach a
    /// Release build — and the simulator container it runs in is disposable. Do not reuse
    /// this pattern for a hook that might run on a real device someone uses.
    static var reportEverything: Bool { debugArgs.contains("-reportEverything") }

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

    /// -seedDeviceScan (iOS) shows Home as a finished device scan leaves it, with made-up
    /// results (`DeviceScanCoordinator.seedFinishedScan`): the ONLY way a UI test reaches
    /// the row under Review and the scan details screen, because a device scan needs a
    /// photo library and folders with files in them, and a CI simulator has neither.
    /// Nothing is scanned, read or recorded in the history. With -reportEverything
    /// beside it, the settings differ from the ones that scan "ran with", so the
    /// changed-setting note shows too. Inert in Release.
    static var seedDeviceScan: Bool { debugArgs.contains("-seedDeviceScan") }

    /// -openFirstPhoto (with -seedPhotos, macOS): once the seeded results land,
    /// push the first photo's detail — reaches the pushed-detail state for
    /// screenshot verification without UI scripting (which needs Accessibility).
    static var openFirstPhoto: Bool { debugArgs.contains("-openFirstPhoto") }

    /// -revealPhotos (with -openFirstPhoto): auto-reveal the first photo's
    /// findings, the precondition for the AI second-opinion row.
    static var revealPhotos: Bool { debugArgs.contains("-revealPhotos") }

    /// -aiStub: install a canned FindingVerifier so the AI second-opinion UI
    /// renders deterministically without Apple Intelligence being enabled.
    static var aiStub: Bool { debugArgs.contains("-aiStub") }

    /// -aiStubUnavailable: force an UNAVAILABLE AI capability, so the
    /// "why it can't run" explanation is testable on any machine.
    static var aiStubUnavailable: Bool { debugArgs.contains("-aiStubUnavailable") }

    /// -forceLaunchPad: show Home's "Scan Something" tiles even when history
    /// exists (on macOS they are first-run onboarding and hide afterwards). Purely
    /// presentational, so a test can exercise the tile route without touching the
    /// machine's real scan history.
    static var forceLaunchPad: Bool { debugArgs.contains("-forceLaunchPad") }

    /// -centerWindow (macOS): ignore the restored window frame and center on the
    /// MAIN screen. A frame persisted on a secondary display otherwise makes
    /// screenshot verification capture that display's contents instead.
    static var centerWindow: Bool { debugArgs.contains("-centerWindow") }

    /// -noAutoDashboard suppresses the post-scan dashboard so UI tests can assert
    /// on the document list directly (production always auto-opens it).
    static var noAutoDashboard: Bool { debugArgs.contains("-noAutoDashboard") }

    /// -showPlacesSetup presents the first-launch places screen ("Where should Ferret
    /// Scan look?") even when it was shown before or a UI suite is running: the one way a
    /// UI test reaches it.
    static var showPlacesSetup: Bool { debugArgs.contains("-showPlacesSetup") }

    /// -locationServices <0|1> pins what `LocationServicesSwitch` reports (iOS), so a UI
    /// test can see the scan details screen with the device's Location Services on and
    /// off without changing the simulator's own setting. nil reads the real switch.
    static var locationServices: Bool? { value(after: "-locationServices").map { $0 == "1" } }

    /// -icloudAvailable <0|1> pins what `PlaceAvailability` reports, so a UI test can
    /// assert both the signed-in and the signed-out places list without controlling the
    /// machine's real iCloud state. Read by PlaceAvailability; nil runs the real check.
    static var icloudAvailable: Bool? { value(after: "-icloudAvailable").map { $0 == "1" } }

    /// -appFolderShared <0|1> pins what `PlaceAvailability.sharesAppFolder` reports, so a
    /// UI test can see the places list of a released build (0: the app's own folder is no
    /// place) in the Debug build the suites run, which shares that folder. Read by
    /// PlaceAvailability; nil reads the build's own Info.plist.
    static var appFolderShared: Bool? { value(after: "-appFolderShared").map { $0 == "1" } }

    /// This launch must NOT open on the first-launch places screen.
    ///
    /// Every UI suite launches through `makeAppUnderTest()`, which sets FERRET_UI_TESTING,
    /// and each test expects to land somewhere specific: the tab bar, Home's Settings
    /// button, a seeded results list. A sheet over that would fail them, and because the
    /// "shown once" flag persists in the simulator's container, WHICH test met it would
    /// depend on run order. So: never under a UI suite (unless -showPlacesSetup), never in
    /// the app that hosts the unit tests (XCTestConfigurationFilePath, the same signal
    /// FerretScanApp uses to skip its notification prompt), never with a hook that targets
    /// a screen, and -skipPlacesSetup for anything else. DEBUG only, like every hook here.
    static var suppressPlacesSetup: Bool {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["FERRET_UI_TESTING"] == "1" || env["XCTestConfigurationFilePath"] != nil { return true }
        #endif
        let args = debugArgs
        let screenHooks = ["-skipPlacesSetup", "-seedDemo", "-seedLarge", "-seedPhotos", "-demoFolder",
                           "-openDashboard", "-openInsights", "-openAllFindings", "-openSkipped", "-openFile",
                           "-seedDeviceScan"]
        return screenHooks.contains { args.contains($0) }
    }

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
