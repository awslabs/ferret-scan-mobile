// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if canImport(UIKit)
import UIKit
import UniformTypeIdentifiers

/// Copies a value to the system pasteboard, honoring the user's
/// clipboard-auto-clear setting (Settings → "Clear clipboard after"). A value of
/// 0 means "keep until overwritten"; otherwise the pasteboard item is given a
/// native expiration date so iOS drops it after the interval — so a copied raw
/// finding value doesn't linger where other apps / Universal Clipboard can read
/// it. Reads the persisted setting directly so callers (e.g. FindingRow) don't
/// need a ScanSettings reference.
///
/// Every copy is marked `.localOnly`: a revealed finding value must never sync
/// off this device via Universal Clipboard / Handoff to the user's other Apple
/// devices. `.localOnly` is set on both paths (setItems always takes options;
/// the string setter cannot, so the "keep" path also routes through setItems).
enum SecureClipboard {
    static func copy(_ value: String) {
        let seconds = (UserDefaults.standard.object(forKey: ScanSettings.Keys.clipboardClear) as? Int) ?? 60
        var options: [UIPasteboard.OptionsKey: Any] = [.localOnly: true]
        if seconds > 0 {
            options[.expirationDate] = Date().addingTimeInterval(TimeInterval(seconds))
        }
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: value]],
            options: options)
    }
}

#else
import AppKit

/// The macOS clipboard contract — an HONEST DOWNGRADE from iOS, recorded in the
/// SPEC §5 platform divergence register (docs/macos-design.md §5.3):
/// `NSPasteboard` has neither `.expirationDate` (OS-enforced expiry) nor
/// `.localOnly` (Universal Clipboard exclusion). What this implementation
/// enforces instead, engineered to the practical limit:
///
///  - **App-enforced expiry**: a timer clears the pasteboard at the deadline
///    IFF `changeCount` still matches the copy (never clobbers something the
///    user copied afterwards).
///  - **Terminate clear**: `applicationWillTerminate` clears a still-matching
///    copy (the timer dies with the process).
///  - **Launch reaper**: the (deadline, changeCount) pair is persisted; after a
///    crash/force-quit the next launch clears a still-matching pasteboard or
///    re-arms the remaining expiry — the clipboard analog of the scratch
///    launch reaper. "Never" (0) persists the changeCount too, so it honestly
///    means "until overwritten or quit".
///  - **`org.nspasteboard.ConcealedType`** marks the value so well-behaved
///    clipboard managers neither retain nor display it.
///
/// Universal Clipboard CANNOT be excluded per-item on macOS — the Settings
/// footer says so instead of over-promising.
enum SecureClipboard {
    /// Persisted pending-clear state (the launch reaper's input).
    enum Keys {
        static let deadline = "clipboard.pendingClearDeadline"
        static let changeCount = "clipboard.pendingClearChangeCount"
    }

    /// Password-manager convention: managers that honor it won't retain/display.
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func copy(_ value: String) {
        let seconds = (UserDefaults.standard.object(forKey: ScanSettings.Keys.clipboardClear) as? Int) ?? 60
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
        pb.setString("", forType: concealedType)
        let count = pb.changeCount

        let defaults = UserDefaults.standard
        defaults.set(count, forKey: Keys.changeCount)
        if seconds > 0 {
            let deadline = Date().addingTimeInterval(TimeInterval(seconds))
            defaults.set(deadline, forKey: Keys.deadline)
            scheduleClear(after: TimeInterval(seconds), expected: count)
        } else {
            // "Never": no timer — but the changeCount is still recorded so the
            // terminate clear / launch reaper can honor "until overwritten or quit".
            defaults.removeObject(forKey: Keys.deadline)
        }
    }

    /// Clear the pasteboard if it still holds our copy (changeCount unchanged).
    static func clearIfStillOurs(expected: Int) {
        if NSPasteboard.general.changeCount == expected {
            NSPasteboard.general.clearContents()
        }
        forgetPending()
    }

    /// Call from `applicationWillTerminate`: the expiry timer dies with the
    /// process, so a still-matching copy is cleared on the way out.
    static func clearOnTerminate() {
        guard let count = pendingChangeCount() else { return }
        clearIfStillOurs(expected: count)
    }

    /// Call once at launch. Heals the crash/force-quit hole the in-process
    /// timer leaves: if the pasteboard still holds the copy a previous process
    /// armed, clear it (deadline passed or "Never"-mode leftover) or re-arm the
    /// remaining time.
    static func reapAtLaunch() {
        guard let count = pendingChangeCount() else { return }
        guard NSPasteboard.general.changeCount == count else { forgetPending(); return }
        if let deadline = UserDefaults.standard.object(forKey: Keys.deadline) as? Date,
           deadline > Date() {
            scheduleClear(after: deadline.timeIntervalSinceNow, expected: count)
        } else {
            NSPasteboard.general.clearContents()
            forgetPending()
        }
    }

    private static func scheduleClear(after seconds: TimeInterval, expected: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            clearIfStillOurs(expected: expected)
        }
    }

    private static func pendingChangeCount() -> Int? {
        UserDefaults.standard.object(forKey: Keys.changeCount) as? Int
    }

    private static func forgetPending() {
        UserDefaults.standard.removeObject(forKey: Keys.deadline)
        UserDefaults.standard.removeObject(forKey: Keys.changeCount)
    }
}
#endif
