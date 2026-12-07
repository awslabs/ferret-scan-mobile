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
//      settings changed (on the row under Review, and by name on the details screen it
//      opens) and leaves the tap to the user: a device scan is long, and stopping one
//      that started by itself would replace complete results with partial ones.
//
// The Scan tab shows the same results and did not follow rule 2: closing its Settings,
// its Rescan, pull-to-refresh and "Refresh file list" each ran a pass over the files
// alone. It follows it now (ContentView, `showsDeviceScan`), and the view model holds
// the two things that make the rule checkable from any screen: what the results were
// scanned with (`DetectionOptions`, `ScanViewModel.scannedWith`) and whether they are a
// device scan's (`ScanViewModel.deviceScanOptions`).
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

    /// The part of these a "Scanned with" line names.
    var detection: DetectionOptions {
        DetectionOptions(checks: checks, allDetectorsDisabled: allDetectorsDisabled,
                         sensitivity: sensitivity)
    }
}

/// The part of a scan's settings its findings depend on: which detectors ran and how
/// much is reported. A folder scan has these beside what it lists (`ScanOptions`). A
/// photo scan has only these, because it lists nothing.
///
/// Results keep the ones they were scanned with (`ScanViewModel.scannedWith`), and the
/// "Scanned with" line under a verdict is written from them. It used to be written from
/// the settings as they are now. A setting can be changed without the results being
/// scanned again (a device scan's results wait for the next device scan), and the line
/// then described a scan that had not run: results scanned at "High risk only" lost the
/// line the moment the level was set to "Everything", and read as a full scan.
struct DetectionOptions: Equatable {
    /// The detectors left on, in the form the engine is given. Empty means all of them.
    let checks: [String]
    /// Beside `checks` because its empty list means "all on" and "all off" alike.
    let allDetectorsDisabled: Bool
    let sensitivity: FindingSensitivity

    /// How the scan was narrowed, for the line under a verdict, so a partial scan never
    /// reads as a full one: "9 of 12 detectors · high-risk findings only". nil when
    /// every detector ran and everything was reported.
    ///
    /// `detectorCount` is how many detectors the engine has (`ScanSettings.allChecks`),
    /// never a number written here. Zero means it is not known, and the line then names
    /// the report level alone.
    func coverageCaveat(detectorCount: Int) -> String? {
        var parts: [String] = []
        if detectorCount > 0 {
            if allDetectorsDisabled {
                parts.append("0 of \(detectorCount) detectors")
            } else if !checks.isEmpty && checks.count < detectorCount {
                parts.append("\(checks.count) of \(detectorCount) detectors")
            }
        }
        // Name the band or bands actually withheld. "low-confidence hidden" understated
        // "High risk only", which also withholds the medium band: a report that leaves
        // out medium findings while saying only the lows were hidden misstates what it
        // covers.
        switch sensitivity {
        case .highOnly: parts.append("high-risk findings only")
        case .balanced: parts.append("low-confidence hidden")
        case .everything: break
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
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

// The words for it are with the rest of what Home's details row says: "settings changed"
// on the row, and on the details screen the setting by name with both values
// (ScanDetails.swift, `ScanSettingsText.changeNote`).
