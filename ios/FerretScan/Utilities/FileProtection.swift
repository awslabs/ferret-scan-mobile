// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// At-rest hardening for the short-lived scratch copies the app writes before
/// handing a file to the Go engine (materialized iCloud/File-Provider copies and
/// OCR text dumps). Both paths must protect the copy identically — a divergence
/// would leave revealed plaintext less protected on one path — so the single
/// hardening step lives here and is called from both.
///
/// PLATFORM POSTURE (docs/macos-design.md §5.4): iOS has per-file Data
/// Protection classes; macOS does not (the `URLFileProtection` attribute exists
/// from macOS 11 but is only meaningfully enforced on Apple-silicon internal
/// storage). On macOS the enforceable primitives are POSIX permissions (0700
/// dir / 0600 file — scratch already lives in the per-app sandbox container's
/// temp dir, not world-readable /tmp) plus Time Machine exclusion, with
/// **FileVault as the documented at-rest assumption**. The protection-class set
/// is still attempted, tolerated on failure. Per-file encryption of scratch
/// stays rejected on both platforms: the Go engine needs a raw plaintext path.
enum FileProtection {
    /// Exclude `directory` from backups and harden `file` at rest (see the
    /// platform posture above). Best-effort: failures are swallowed (the copy
    /// is transient and deleted right after the scan), matching the prior
    /// inline behavior.
    static func harden(directory: URL, file: URL) {
        var res = URLResourceValues()
        res.isExcludedFromBackup = true
        var dirURL = directory
        try? dirURL.setResourceValues(res)
        #if os(macOS)
        restrictPosix(directory: directory, file: file)
        #endif
        try? (file as NSURL).setResourceValue(
            URLFileProtection.complete, forKey: .fileProtectionKey)
    }

    /// Harden a PERSISTENT file (one the app keeps between launches, e.g. the
    /// scan-history JSON). Excludes the file itself from backups and applies
    /// the platform's at-rest posture — on iOS `.completeUntilFirstUserAuthentication`
    /// (readable after first unlock so a normal launch can open it, unlike the
    /// `.complete` class used for transient scratch); on macOS owner-only POSIX
    /// permissions + the tolerated protection-class attempt. Best-effort:
    /// failures are swallowed (the file is re-hardened on every write). Call
    /// AFTER the file exists on disk.
    static func hardenPersistent(file: URL) {
        var url = file
        var res = URLResourceValues()
        res.isExcludedFromBackup = true
        try? url.setResourceValues(res)
        #if os(macOS)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: file.path)
        #endif
        try? (file as NSURL).setResourceValue(
            URLFileProtection.completeUntilFirstUserAuthentication,
            forKey: .fileProtectionKey)
    }

    #if os(macOS)
    /// Owner-only access on the scratch dir + file — the enforceable macOS
    /// primitive (the sandbox container already isolates per app AND per user;
    /// this narrows any same-user process reading through an unexpected path).
    private static func restrictPosix(directory: URL, file: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                               ofItemAtPath: directory.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: file.path)
    }
    #endif
}
