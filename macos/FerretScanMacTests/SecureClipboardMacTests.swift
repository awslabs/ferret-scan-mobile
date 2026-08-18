// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import AppKit
@testable import FerretScan

/// Pins the macOS clipboard contract (docs/macos-design.md §5.3) — the honest
/// downgrade from iOS's OS-enforced expiry, engineered to its practical limit:
/// changeCount-guarded clears (never clobber a newer copy), the persisted
/// pending state that powers the terminate clear + launch reaper, and the
/// ConcealedType marking for clipboard managers.
///
/// NOTE: NSPasteboard.general is a machine-global resource — these tests write
/// to and clear the real pasteboard (there is deliberately no injection seam;
/// the general pasteboard IS the contract under test).
@MainActor
final class SecureClipboardMacTests: XCTestCase {

    private let defaults = UserDefaults.standard

    override func setUp() {
        super.setUp()
        defaults.removeObject(forKey: SecureClipboard.Keys.deadline)
        defaults.removeObject(forKey: SecureClipboard.Keys.changeCount)
    }

    override func tearDown() {
        defaults.removeObject(forKey: ScanSettings.Keys.clipboardClear)
        defaults.removeObject(forKey: SecureClipboard.Keys.deadline)
        defaults.removeObject(forKey: SecureClipboard.Keys.changeCount)
        NSPasteboard.general.clearContents()
        super.tearDown()
    }

    func testCopyWritesValueAndConcealedTypeAndPendingState() {
        defaults.set(60, forKey: ScanSettings.Keys.clipboardClear)
        SecureClipboard.copy("test-value-1")

        let pb = NSPasteboard.general
        XCTAssertEqual(pb.string(forType: .string), "test-value-1")
        XCTAssertNotNil(pb.string(forType: SecureClipboard.concealedType),
                        "copies must carry org.nspasteboard.ConcealedType so "
                        + "well-behaved clipboard managers skip them")
        XCTAssertNotNil(defaults.object(forKey: SecureClipboard.Keys.deadline) as? Date,
                        "the expiry deadline must be persisted (launch-reaper input)")
        XCTAssertEqual(defaults.object(forKey: SecureClipboard.Keys.changeCount) as? Int,
                       pb.changeCount)
    }

    func testNeverModePersistsChangeCountWithoutDeadline() {
        // "Never" honestly means "until overwritten or quit": no timer, but the
        // changeCount is recorded so terminate/launch cleanup can still honor it.
        defaults.set(0, forKey: ScanSettings.Keys.clipboardClear)
        SecureClipboard.copy("test-value-2")

        XCTAssertNil(defaults.object(forKey: SecureClipboard.Keys.deadline) as? Date)
        XCTAssertNotNil(defaults.object(forKey: SecureClipboard.Keys.changeCount) as? Int)
    }

    func testClearNeverClobbersANewerCopy() {
        defaults.set(60, forKey: ScanSettings.Keys.clipboardClear)
        SecureClipboard.copy("secret-old")
        let ourCount = NSPasteboard.general.changeCount

        // The user copies something else before the expiry fires.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("user-newer-copy", forType: .string)

        SecureClipboard.clearIfStillOurs(expected: ourCount)

        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "user-newer-copy",
                       "an expiry firing after the user copied something else must NOT "
                       + "clear their newer copy (changeCount guard)")
    }

    func testClearRemovesOurStillPresentCopy() {
        defaults.set(60, forKey: ScanSettings.Keys.clipboardClear)
        SecureClipboard.copy("secret-to-expire")
        let ourCount = NSPasteboard.general.changeCount

        SecureClipboard.clearIfStillOurs(expected: ourCount)

        XCTAssertNil(NSPasteboard.general.string(forType: .string),
                     "a still-ours pasteboard must be cleared at expiry")
        XCTAssertNil(defaults.object(forKey: SecureClipboard.Keys.changeCount),
                     "pending state must be forgotten after the clear")
    }

    func testLaunchReaperClearsACrashLeftover() {
        // Simulate a crash: pending state persisted, expiry never ran.
        defaults.set(0, forKey: ScanSettings.Keys.clipboardClear)
        SecureClipboard.copy("crash-leftover-secret")

        SecureClipboard.reapAtLaunch()

        XCTAssertNil(NSPasteboard.general.string(forType: .string),
                     "the next launch must clear a copy a dead process left on the "
                     + "pasteboard — the clipboard analog of the scratch reaper")
        XCTAssertNil(defaults.object(forKey: SecureClipboard.Keys.changeCount))
    }

    func testLaunchReaperLeavesForeignPasteboardAlone() {
        defaults.set(0, forKey: ScanSettings.Keys.clipboardClear)
        SecureClipboard.copy("ours")
        // Someone else wrote after us; the pending changeCount no longer matches.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("someone-elses", forType: .string)

        SecureClipboard.reapAtLaunch()

        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "someone-elses",
                       "the reaper must never clear content the app didn't put there")
    }
}
