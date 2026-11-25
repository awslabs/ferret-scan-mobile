// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Ensures a file is fully present on local disk before the Go engine reads it.
///
/// Files picked from iCloud Drive, third-party File Providers, or "On My iPhone"
/// may be **placeholders** that are not fully downloaded. Reading such a path
/// raw yields partial/empty content — which is exactly why scanning the same
/// document in place produced fewer findings than scanning a local copy.
///
/// We use NSFileCoordinator with `.forUploading`, which forces the provider to
/// materialize (download) the item and hands us a fully-present URL. We copy
/// that into an app-owned temp file and scan the copy, so the engine always
/// sees complete bytes.
enum FileMaterializer {

    /// A materialized local copy plus a cleanup closure to remove it.
    struct Materialized {
        let localURL: URL
        let cleanup: () -> Void
    }

    /// Pure decision: is a file with these iCloud resource values certainly
    /// fully on local disk? Non-ubiquitous: yes. Ubiquitous: only when the
    /// downloading status is `.current`. Unknown (nil): no.
    static func isFullyLocal(isUbiquitous: Bool?,
                             status: URLUbiquitousItemDownloadingStatus?) -> Bool {
        guard let isUbiquitous else { return false }
        return isUbiquitous ? status == .current : true
    }

    /// Whether `url` is confirmed fully local, so scanning the raw path cannot
    /// read a partial placeholder. Any resource-lookup failure counts as not
    /// confirmed. A reachable file whose volume does not report the
    /// ubiquitous key (nil, as on ordinary local volumes) is not in iCloud.
    static func isConfirmedLocal(_ url: URL) -> Bool {
        guard (try? url.checkResourceIsReachable()) == true,
              let v = try? url.resourceValues(forKeys: [
                  .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
              ]) else { return false }
        return isFullyLocal(isUbiquitous: v.isUbiquitousItem ?? false,
                            status: v.ubiquitousItemDownloadingStatus)
    }

    /// Materialize `source` (a security-scoped URL) into an app-owned temp copy.
    /// The caller must already hold the folder's security scope. Returns nil on
    /// failure. The caller may fall back to the raw path only when
    /// `isConfirmedLocal` is true; otherwise the file must be reported unreadable.
    ///
    /// `root` is where the per-file `scan-<UUID>` directory is created. A
    /// `ScanViewModel` passes its own scratch root so purging one view model's
    /// copies cannot delete another's in-flight file; the default is the shared
    /// temp directory.
    static func materialize(_ source: URL,
                            under root: URL = FileManager.default.temporaryDirectory) -> Materialized? {
        let coordinator = NSFileCoordinator()
        var coordError: NSError?
        var copied: URL?

        // .forUploading triggers a download of non-materialized items and gives
        // us a snapshot URL guaranteed to have the full contents.
        coordinator.coordinate(readingItemAt: source, options: [.forUploading], error: &coordError) { readURL in
            let dest = root
                .appendingPathComponent("scan-\(UUID().uuidString)", isDirectory: true)
                .appendingPathComponent(source.lastPathComponent)
            do {
                try FileManager.default.createDirectory(
                    at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: readURL, to: dest)
                copied = dest
            } catch {
                copied = nil
            }
        }

        if coordError != nil { return nil }
        guard let localURL = copied else { return nil }

        let dir = localURL.deletingLastPathComponent()
        // Encrypt at rest + exclude from backups (shared with the OCR scratch path).
        FileProtection.harden(directory: dir, file: localURL)

        return Materialized(localURL: localURL, cleanup: {
            try? FileManager.default.removeItem(at: dir)
        })
    }
}
