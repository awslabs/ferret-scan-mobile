// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// When two scan roots overlap — the same folder chosen twice, or a folder and one of
/// its own subfolders (On My iPhone and On My iPhone > Downloads) — walking both lists
/// the shared files twice, and the results then report every finding in them twice.
///
/// This decides overlap the way the Go finder (mobile-shared/finder.go) actually walks:
/// it never follows symlinks below the root, always skips subfolders when not
/// recursive, and skips hidden subfolders unless hidden files are included. So a
/// folder COVERS another exactly when the walk of the first lists every file the walk
/// of the second would.
///
/// Paths are compared canonically: standardized and with symlinks resolved, because
/// one folder can arrive spelled two ways (`/private/var/...` from a bookmark,
/// `/var/...` from a picker), and by whole path components, so `/a/Down` never counts
/// as containing `/a/Downloads`.
enum RootOverlap {

    /// One spelling per folder, so two URLs for the same folder compare equal.
    static func canonicalPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        // Never compare with a trailing slash ("/a/" vs "/a"), except the root itself.
        if path.count > 1, path.hasSuffix("/") { return String(path.dropLast()) }
        return path
    }

    /// Whether `inner` is `outer` itself or somewhere inside it.
    static func isSameOrInside(_ inner: String, _ outer: String) -> Bool {
        if inner == outer { return true }
        let prefix = outer.hasSuffix("/") ? outer : outer + "/"
        return inner.hasPrefix(prefix)
    }

    /// Whether walking `outer` already lists every file a walk of `inner` would.
    ///
    /// - The same folder always covers itself.
    /// - A folder covers a subfolder only in a recursive walk (otherwise the walk stops
    ///   at the folder's own files and the subfolder's files are not listed).
    /// - It does not cover a subfolder reached THROUGH a hidden folder unless hidden
    ///   files are included: the walk never enters `.private/Taxes`, so a root the user
    ///   chose there must still be walked on its own.
    static func covers(_ outer: String, _ inner: String, recursive: Bool, includeHidden: Bool) -> Bool {
        if inner == outer { return true }
        guard recursive, isSameOrInside(inner, outer) else { return false }
        if includeHidden { return true }
        let prefix = outer.hasSuffix("/") ? outer : outer + "/"
        let below = inner.dropFirst(prefix.count).split(separator: "/")
        return !below.contains { $0.count > 1 && $0.hasPrefix(".") }
    }

    /// Number of path components: an ancestor always has fewer than its descendants,
    /// so walking in this order lets every folder be covered by one already walked.
    static func depth(_ canonical: String) -> Int {
        canonical.split(separator: "/").count
    }

    /// Roots in walk order: shallowest first, otherwise in the order given. Walking an
    /// ancestor before its descendants is what lets a covered descendant be skipped
    /// instead of walked and then thrown away.
    static func walkOrder(_ roots: [URL]) -> [URL] {
        roots.enumerated()
            .map { (offset: $0.offset, url: $0.element, depth: depth(canonicalPath($0.element))) }
            .sorted { $0.depth != $1.depth ? $0.depth < $1.depth : $0.offset < $1.offset }
            .map(\.url)
    }

    /// The canonical key of a file the finder listed under `root`. The finder reports
    /// paths spelled with the root as it was given and never resolves anything below
    /// it, so swapping in the root's canonical spelling is exact — and avoids resolving
    /// symlinks once per file in a 50,000-file folder.
    static func fileKey(_ path: String, root: URL, canonicalRoot: String) -> String {
        let given = root.path
        if path == given { return canonicalRoot }
        let prefix = given.hasSuffix("/") ? given : given + "/"
        guard path.hasPrefix(prefix) else { return canonicalPath(URL(fileURLWithPath: path)) }
        let rest = path.dropFirst(prefix.count)
        return canonicalRoot == "/" ? "/" + rest : canonicalRoot + "/" + rest
    }
}
