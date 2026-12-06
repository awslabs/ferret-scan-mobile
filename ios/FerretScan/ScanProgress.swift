// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

// What a folder scan says while it runs.
//
// A folder scan has two steps, and until now only the second said how far along it was,
// and only on the Scan tab: Home's "Scan My Device" showed a spinner beside "Scanning
// iCloud Drive…" for both. Over a large iCloud Drive that is minutes with nothing
// moving, because a file that is not on the device is downloaded before it is read,
// and it looked as if the app had stopped.
//
// - Finding files: the walk that lists what is in the folders. The engine decides file
//   by file what it can scan, so the total is not known until the walk ends. This step
//   shows counts that go up, never a percentage of a total nobody has yet.
// - Scanning: the content scan over the files the walk found. The total is known, so
//   this step shows "N of M files" and a percentage.
//
// Pure and free of SwiftUI, so the unit suite pins the wording in the iOS bundle and in
// the Mac bundle alike.

/// The counts of a folder walk that is still running.
struct ListingProgress: Equatable {
    /// Every regular file the walk has looked at so far.
    var filesSeen: Int = 0
    /// How many of those the engine can scan.
    var documents: Int = 0
}

/// The latest counts of one walk, written by the engine's thread and read by the main
/// actor.
///
/// A box, not a callback into the view model, on purpose: the engine reports from its
/// own thread while the walk is running, and one main-actor hop per report can land out
/// of order or after the walk has ended. The walk writes here (two integers under a
/// lock, so it is never kept waiting) and the view model reads at its own pace.
final class ListingProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ListingProgress()

    func set(_ progress: ListingProgress) {
        lock.lock()
        value = progress
        lock.unlock()
    }

    func get() -> ListingProgress {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

enum ScanProgressText {

    // MARK: - Finding files

    /// The line beside the spinner while the folders are listed. The same words on
    /// Home, on the Scan tab and on the Mac.
    static func findingTitle(name: String) -> String {
        "Finding documents in \(name)…"
    }

    /// The counts under it; nil until the walk has seen a file, so the line never
    /// reads "0 files seen".
    ///
    /// "Seen" is the word the results header uses for the same number once the listing
    /// ends ("1240 files seen · 60 skipped"), so the count the user watched go up is
    /// the one they then read. The second number is said only when it differs: most
    /// folders hold a few files the engine cannot scan (archives, some videos), and it
    /// is the total the scan that follows counts up to.
    static func findingDetail(_ progress: ListingProgress) -> String? {
        guard progress.filesSeen > 0 else { return nil }
        let seen = "\(pluralized(progress.filesSeen, "file")) seen so far"
        guard progress.documents != progress.filesSeen else { return seen }
        return "\(seen) · \(progress.documents) to scan"
    }

    // MARK: - Scanning

    /// The line above the bar on Home while the files are scanned. Home names the
    /// places, because one button there covers several.
    static func scanningTitle(name: String) -> String {
        "Scanning \(name)"
    }

    /// The line above the bar on the Scan tab and on the Mac, where the folder is
    /// already named in the header above the list.
    static let contentScanTitle = "Scanning for sensitive data…"

    /// "37 of 1240 files · 2%"; nil when there is nothing to count.
    static func scanningDetail(done: Int, total: Int) -> String? {
        guard let percent = percent(done: done, total: total) else { return nil }
        return "\(min(max(done, 0), total)) of \(pluralized(total, "file")) · \(percent)%"
    }

    /// 0…1 for the bar; nil when the total is not known, which draws a spinner instead.
    static func fraction(done: Int, total: Int) -> Double? {
        guard total > 0 else { return nil }
        return Double(min(max(done, 0), total)) / Double(total)
    }

    /// The whole percentage, rounded DOWN so it reads 100% only when every file is done:
    /// 1239 of 1240 is 99%, not a finished-looking 100%. Integer arithmetic, because
    /// 0.29 * 100 is 28.999… in floating point and would read 28%.
    static func percent(done: Int, total: Int) -> Int? {
        guard total > 0 else { return nil }
        return min(max(done, 0), total) * 100 / total
    }
}
