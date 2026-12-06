// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// The two progress displays of a folder scan, shared by the iOS Scan tab and the Mac so
// the two cannot drift. What they say is decided in ScanProgress.swift (ScanProgressText),
// where it is unit-tested; these only lay it out. Home's device-scan card has its own
// row (HomeView.progressRow) because it also carries the Stop button.

/// The folder listing in flight: a spinner, the folder being listed, and the count of
/// files seen so far. The count is the only thing that moves while a large folder is
/// listed, so it is what tells a slow listing from a stuck one.
struct ListingProgressView: View {
    let folderName: String
    let progress: ListingProgress

    var body: some View {
        VStack(spacing: 8) {
            ProgressView(ScanProgressText.findingTitle(name: folderName))
            if let detail = ScanProgressText.findingDetail(progress) {
                // Monospaced digits, so the line does not shift as the numbers change.
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("ListingProgressDetail")
            }
        }
    }
}

/// The content scan in flight: the bar, and under it "37 of 1240 files · 2%".
struct ContentScanProgressView: View {
    /// 0…1, as `ScanViewModel.detectProgress` publishes it.
    let fraction: Double
    let done: Int
    let total: Int
    /// The scan bar is tight and uses a caption; the full-screen placeholder has room.
    var titleFont: Font = .caption

    var body: some View {
        ProgressView(value: fraction) {
            Text(ScanProgressText.contentScanTitle)
                .font(titleFont)
        } currentValueLabel: {
            if let detail = ScanProgressText.scanningDetail(done: done, total: total) {
                Text(detail)
                    .monospacedDigit()
                    .accessibilityIdentifier("ContentScanProgressDetail")
            }
        }
    }
}
