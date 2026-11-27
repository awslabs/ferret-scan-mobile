// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Everything that must happen when a content scan finishes, in one place.
///
/// This existed only inside `ContentView`'s `.onChange(of: vm.isDetecting)`, which meant
/// it ran only while the Scan tab was MOUNTED. A scan started from Home therefore
/// completed correctly and then recorded nothing — no Insights record, so Home's dials
/// (which read `insightsStore`, not the view model) stayed empty and the scan looked like
/// it had silently failed. That was the "Scan My Device finds nothing" bug.
///
/// Extracted rather than copied: there are six side effects here, and a second copy is
/// six chances for the two entry points to disagree about what a finished scan means.
/// Same reasoning as `FileFindings.isVerifiedClean` — one definition, used everywhere.
enum ScanCompletion {

    /// Record the scan and refresh everything derived from it.
    ///
    /// `startResetGeneration` is the Insights generation captured when the scan STARTED.
    /// If the user cleared history mid-scan the generation has moved on, and recording
    /// now would silently resurrect what they just deleted — the guard SPEC.md documents
    /// as shipped behaviour.
    ///
    /// Returns whether a record was written, so a caller can tell "scan finished, nothing
    /// stored because the user opted out" from "scan finished and stored".
    @MainActor
    @discardableResult
    static func finish(vm: ScanViewModel,
                       settings: ScanSettings,
                       insightsStore: InsightsStore,
                       startResetGeneration: Int) -> Bool {
        var recorded = false

        // Nothing is written when history is off — not written-then-deleted. The
        // difference matters on a device someone else may later hold.
        if vm.hasScanned, settings.saveScanHistory, let location = vm.recordLocationPath,
           insightsStore.resetGeneration == startResetGeneration {
            // A photos-only device scan must record under the SAME Insights location as
            // the manual "Scan Photos" route, or the one photo library occupies two
            // locations. `latestPerLocation` then sums both, so `currentExposure` — the
            // app-icon badge, Home's Overall card and the widget — double-counts the camera
            // roll, and `knownSignatures` cannot match across the two keys, so every photo
            // finding is re-reported as newly discovered. The manual route uses
            // PhotoOCRScanner.insightsFolderPath ("photos://scan"), which locationKey maps
            // to "Photos"; a device scan's synthetic "/Photos" URL does not.
            // `recordLocationPath` is one folder's path, or the joined paths of a
            // multi-folder device scan, so that set of folders is its own location.
            let recordedPath = vm.isPhotoOnlyResults
                ? PhotoOCRScanner.insightsFolderPath
                : location
            insightsStore.recordScan(folderPath: recordedPath,
                                     folderName: vm.folderName,
                                     totalFiles: vm.documents.count,
                                     findingsByPath: vm.findingsByPath)
            recorded = true
        }

        // Badge, widget and reminder all read from the store, so they follow the record
        // rather than the scan — keeping the icon, Home and the widget on one number.
        NotificationManager.setBadge(insightsStore.currentExposure.total)
        writeWidgetData(insightsStore: insightsStore)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif

        settings.lastScanDate = Date()
        if settings.reminderEnabled {
            NotificationManager.scheduleReminderIfNeeded(lastScanDate: settings.lastScanDate,
                                                         intervalDays: settings.reminderDays)
        }
        return recorded
    }

    /// Publish the aggregate snapshot the home-screen widget reads.
    ///
    /// Aggregates only — counts and "N locations", never a folder name or a value. See
    /// `InsightsStore.makeWidgetData`.
    @MainActor
    static func writeWidgetData(insightsStore: InsightsStore) {
        WidgetData.write(insightsStore.makeWidgetData())
    }
}
