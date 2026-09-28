// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// How the app under test is LAUNCHED — the one thing every UI test here must go
/// through instead of constructing `XCUIApplication()` directly.
///
/// On macOS, `XCUIApplication()` (the app-under-test launched by Xcode/testmanagerd)
/// produces an app with **no window at all**, so every window assertion in the macOS
/// suite times out and only menu-bar assertions pass. Measured on macOS 26.6.2:
///
/// - the accessibility snapshot reports `windows == 0`, `buttons == 0`, `menuBars == 1`;
/// - `CGWindowListCopyWindowInfo` filtered to the app's own pid shows 13 windows, all of
///   them menu-bar strips 30–33px tall, and no content window of any size;
/// - the app's Window menu lists `Dashboard` and `All Findings` but has no entry for the
///   main window, independently confirming the `WindowGroup` window was never created;
/// - the app is neither hung nor crashed (`sample` shows a normal AppKit run loop with
///   XCTAutomationSupport injected and answering snapshot requests), and it is not an
///   accessibility problem — a control probe against TextEdit in the same automation
///   session returns `windows == 1`.
///
/// The very same build launched through LaunchServices — `open -n`, or
/// `XCUIApplication(url:)` — gets a normal 900x652 window whose tree contains the real
/// identifiers (`LaunchTile_Photos`, `Reveal`, `PhotoHeader_Photo 1`). So this is a
/// launch-mechanism defect, not a product defect: nothing is wrong with the app a human
/// runs, and the fix belongs here rather than in `FerretScanMacApp`.
///
/// `url:` and not `bundleIdentifier:` on purpose. Both launch through LaunchServices and
/// both honor `launchArguments`, but a bundle-id launch resolves through the LaunchServices
/// database and can pick a DIFFERENT copy of the app — silently testing a stale binary,
/// the one failure mode worse than a red suite. The URL is derived from the test bundle's
/// own location, so it is always the binary that was just built beside it.
///
/// MECHANISM (verified via the objc runtime, not guessed): SwiftUI's own app delegate
/// class `_TtC7SwiftUI11AppDelegate` carries an ivar named
/// `shouldPresentInitialWindowOnLaunch`. SwiftUI itself is deciding not to present the
/// initial window under this launch, which is why nothing in this app's code explains it
/// and why no product-side change is the right fix. Note also that `MacAppDelegate` is
/// only the FALLBACK delegate: `NSApp.delegate` is SwiftUI's class, which implements
/// `applicationDidFinishLaunching:` itself, so ours never receives that selector — do not
/// try to fix window presentation from there.
///
/// DO NOT "fix" this by making the app force a window open at launch. `FerretScanMacTests`
/// is a HOSTED unit bundle (`TEST_HOST = …/FerretScanMac.app/Contents/MacOS/FerretScanMac`),
/// so the unit suite runs inside the app, launched the same windowless way. If a window
/// were made to materialize under a testmanagerd launch, `MacRootView.onAppear { onLaunch() }`
/// would fire inside the unit-test process, and `onLaunch()` restores a remembered folder
/// via `settings.resolveBookmark()` and calls `vm.selectFolder(…)` — a REAL scan writing
/// real scan history, Dock badge and widget state during `make test`. The unit suite is
/// currently safe precisely because that host has no window.
///
/// Ruled out while diagnosing, so nobody re-spends the time: window capture exclusion
/// (`NSWindow.sharingType`), a stale saved window frame on a secondary display, saved-state
/// restoration (that directory is empty), entitlements (`get-task-allow` and the
/// `testmanagerd` mach-lookup exceptions are present), our own DEBUG launch flags (no
/// arguments at all still yields zero windows), and slow startup (40s wait).
/// `.restorationBehavior(.disabled)` was never tried: it needs macOS 15 and the target
/// floor is 14.0.
extension XCTestCase {

    /// The app under test, launched the way that actually produces a window.
    ///
    /// Also tells the app it is under a UI suite (`FERRET_UI_TESTING`), so it skips the
    /// notification permission prompt. An ENVIRONMENT variable, not a launch argument,
    /// because tests assign `launchArguments = [...]` wholesale and would erase it.
    static func makeAppUnderTest() -> XCUIApplication {
        let app: XCUIApplication
        #if os(macOS)
        if let url = builtMacAppURL {
            app = XCUIApplication(url: url)
        } else {
            // Falling back to `XCUIApplication()` would reintroduce the windowless launch
            // and read as a broken product, so say plainly what went wrong instead.
            XCTFail("Could not locate FerretScanMac.app next to the test bundle at "
                    + "\(Bundle(for: self).bundleURL.path). The macOS UI suite must launch "
                    + "the app by URL — see AppUnderTest.swift for why.")
            app = XCUIApplication()
        }
        #else
        // iOS launches the app-under-test normally; the defect above is macOS-only.
        app = XCUIApplication()
        #endif
        app.launchEnvironment["FERRET_UI_TESTING"] = "1"
        return app
    }

    #if os(macOS)
    /// The built `FerretScanMac.app` beside the test bundle. Found by walking up rather
    /// than by a fixed number of levels or a hard-coded `Debug`, so it survives a
    /// different configuration or a change in the runner's internal layout.
    private static var builtMacAppURL: URL? {
        var dir = Bundle(for: self).bundleURL
        for _ in 0..<8 {
            dir = dir.deletingLastPathComponent()
            let candidate = dir.appendingPathComponent("FerretScanMac.app")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }
    #endif
}
