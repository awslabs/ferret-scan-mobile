// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// At-rest hardening for the short-lived scratch copies the app writes before
/// handing a file to the Go engine (materialized iCloud/File-Provider copies and
/// OCR text dumps). Both paths must protect the copy identically — a divergence
/// would leave revealed plaintext less protected on one path — so the single
/// hardening step lives here and is called from both.
enum FileProtection {
    /// Exclude `directory` from iCloud/iTunes backups and set complete file
    /// protection on `file` (encrypted at rest, unreadable while the device is
    /// locked). Best-effort: failures are swallowed (the copy is transient and
    /// deleted right after the scan), matching the prior inline behavior.
    static func harden(directory: URL, file: URL) {
        var res = URLResourceValues()
        res.isExcludedFromBackup = true
        var dirURL = directory
        try? dirURL.setResourceValues(res)
        try? (file as NSURL).setResourceValue(
            URLFileProtection.complete, forKey: .fileProtectionKey)
    }

    /// Harden a PERSISTENT file (one the app keeps between launches, e.g. the
    /// scan-history JSON). Excludes the file itself from iCloud/iTunes backups
    /// and sets `.completeUntilFirstUserAuthentication` — encrypted at rest, yet
    /// still readable after the first unlock so a normal foreground launch (or a
    /// background write) can open it, unlike the `.complete` class used for
    /// transient scratch. Best-effort: failures are swallowed (the file is
    /// re-hardened on every write). Call AFTER the file exists on disk.
    static func hardenPersistent(file: URL) {
        var url = file
        var res = URLResourceValues()
        res.isExcludedFromBackup = true
        try? url.setResourceValues(res)
        try? (file as NSURL).setResourceValue(
            URLFileProtection.completeUntilFirstUserAuthentication,
            forKey: .fileProtectionKey)
    }
}
