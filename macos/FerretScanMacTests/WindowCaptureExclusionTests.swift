// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import AppKit
import SwiftUI
@testable import FerretScan

/// The window capture exclusion must be UNCONDITIONAL.
///
/// `NSWindow.sharingType = .none` is what keeps a window showing revealed
/// findings out of another process's screen capture — screen recording, and
/// Zoom/Slack screen sharing (docs/macos-design.md §5.2). Nothing tested it, and
/// an `-allowScreenCapture` opt-out that disabled it for demos was added and then
/// had to be removed by hand; nothing would have caught it coming back.
///
/// These tests pin the rule two ways: the behaviour on a real NSWindow, and the
/// absence of any escape hatch in the source. The second matters because the
/// dangerous form of this regression is a flag that looks harmless — "DEBUG only,
/// demo only" — on the one protection whose whole value is being absolute.
final class WindowCaptureExclusionTests: XCTestCase {

    /// A window carrying the modifier ends up excluded from capture.
    @MainActor
    func testHostWindowIsExcludedFromCapture() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: Color.clear.macWindowPrivacy())
        host.frame = window.contentView?.bounds ?? .zero
        window.contentView?.addSubview(host)

        // The modifier applies the exclusion on a later main-queue turn (it has to
        // wait for the view to be in a window). A single drain is not enough under
        // load — SwiftUI may not have attached the hosting view yet — so poll.
        var excluded = false
        for _ in 0..<40 {
            if window.sharingType == .none { excluded = true; break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertTrue(excluded,
                      "a window hosting findings must be excluded from other-process "
                      + "capture; sharingType was \(window.sharingType.rawValue)")
    }

    /// No opt-out may exist. A DEBUG-only flag is still a shipped code path in
    /// every developer build, and this is the protection that must not be
    /// conditional — so the assertion is on the source, not on behaviour under a
    /// flag that should not exist in the first place.
    func testNoOptOutExistsInTheSource() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()          // FerretScanMacTests
            .deletingLastPathComponent()          // macos
            .appendingPathComponent("FerretScanMac/MacWindowPrivacy.swift")
        let source = try String(contentsOf: url, encoding: .utf8)

        for hatch in ["allowScreenCapture", "LaunchOptions", "#if DEBUG"] {
            XCTAssertFalse(source.contains(hatch),
                           "MacWindowPrivacy must not reference \(hatch) — the capture "
                           + "exclusion is unconditional, with no demo/debug bypass")
        }
        // And it must actually still set it, in both view lifecycle callbacks.
        // Count CODE lines only — the doc comment names the API too.
        let setters = source
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return !t.hasPrefix("//") && t.contains("sharingType = .none")
            }
        XCTAssertEqual(setters.count, 2,
                       "sharingType = .none must be set in both makeNSView and updateNSView; "
                       + "found \(setters.count): \(setters)")
    }
}
