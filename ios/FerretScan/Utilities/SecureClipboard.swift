// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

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
