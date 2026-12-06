// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

// The settings a scan's answer depends on, and what closing Settings does about them.
//
// Closing Settings used to scan again every time, whether or not a setting had changed.
// From Home that meant listing and scanning every folder again with no progress row and
// no Stop: all the user saw was the "N clean" count under Review climbing by itself
// (found on a real iPhone). After a device scan it was also the wrong scan. It read the
// folders and not the photos, so the two halves of one result ended up at different
// report levels, and the photo rows left the results list while their findings stayed in
// the totals.
//
// Two rules replace it:
//   1. Closing Settings scans again only when a setting that changes a scan's answer was
//      changed while Settings was open.
//   2. A device scan's results are replaced only by a device scan. Home says the
//      settings changed and leaves the tap to the user: a device scan is long, and
//      stopping one that started by itself would replace complete results with partial
//      ones.
//
// Pure and free of SwiftUI, so the unit suite pins it in the iOS bundle and in the Mac
// bundle alike.

/// The settings that change what a folder scan reports: which files are listed, which
/// detectors run and how much is reported. Two equal values give the same answer for
/// the same files, so scanning again is only worth it when they differ.
struct ScanOptions: Equatable {
    let recursive: Bool
    let includeHidden: Bool
    /// The detectors left on, in the form the engine is given (`ScanSettings.enabledChecks`).
    let checks: [String]
    /// Beside `checks` because its empty list means "all on" and "all off" alike.
    let allDetectorsDisabled: Bool
    let sensitivity: FindingSensitivity
}

/// The same for a device scan, which also reads the photo library.
struct DeviceScanOptions: Equatable {
    let scan: ScanOptions
    /// How many of the most recent photos are checked (`ScanSettings.photoScanLimit`).
    let photoScanLimit: Int
}

extension ScanSettings {
    /// The scan settings as they are now.
    var scanOptions: ScanOptions {
        ScanOptions(recursive: recursive,
                    includeHidden: includeHidden,
                    checks: enabledChecks,
                    allDetectorsDisabled: allDetectorsDisabled,
                    sensitivity: sensitivity)
    }

    /// The device scan settings as they are now.
    var deviceScanOptions: DeviceScanOptions {
        DeviceScanOptions(scan: scanOptions, photoScanLimit: photoScanLimit)
    }
}

/// What closing Settings does to the scan on screen.
enum SettingsRefresh {
    /// Whether closing Settings is a reason to scan again.
    ///
    /// `before` is what the settings were when Settings opened, `after` what they are
    /// now. Looking at Settings and closing it changes nothing, so it scans nothing.
    ///
    /// `before` is nil only when the opening was not seen. Then it scans again, as it
    /// always did: results that disagree with the settings and say nothing about it are
    /// worse than a pass that was not needed.
    static func shouldRescan(hasResults: Bool, before: ScanOptions?, after: ScanOptions) -> Bool {
        guard hasResults else { return false }
        guard let before else { return true }
        return before != after
    }

    /// Whether the settings were changed after the device scan on screen ran, so its
    /// results are no longer what a scan would report now. False before any device scan.
    static func changedSinceScan(scannedWith: DeviceScanOptions?, now: DeviceScanOptions) -> Bool {
        guard let scannedWith else { return false }
        return scannedWith != now
    }
}

/// The words for it, here so the unit suite pins them.
enum SettingsChangeText {
    /// Home's line under Review while the settings differ from the ones the device scan
    /// on screen ran with. "Scan again" is the button right below it.
    static let homeLine = "Settings changed after this scan. Scan again to apply them."
}
