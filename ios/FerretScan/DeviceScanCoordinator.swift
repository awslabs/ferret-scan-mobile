// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftUI
#if os(iOS)
import Photos
#endif

/// One button, both sources.
///
/// The app used to ask the user what to scan — a folder picker or a photo picker — which
/// assumes they know where their secrets are. That is the thing they came here to find
/// out. So Home now asks one question ("is there anything on my device?") and this drives
/// the two engines that can answer it.
///
/// WHAT IT CANNOT DO, and why the setup step exists at all: iOS gives an app no way to
/// enumerate Downloads, iCloud Drive, or anything else outside its own container. There
/// is no permission to request — the only route to a folder is a security-scoped grant
/// the user picks once, which is then persisted as a bookmark. So a genuine "scan
/// everything" button is impossible on this platform; the closest honest thing is "scan
/// everything you've pointed me at, plus your photo library", and to say so plainly.
///
/// Photos are the half that DOES work like an antivirus: one OS permission covers the
/// whole library, and screenshots of logins and IDs are where secrets most often sit.
@MainActor
final class DeviceScanCoordinator: ObservableObject {

    enum Phase: Equatable {
        case idle
        /// Which source is being read, so the button can say something true while it
        /// works — a scan that sits on "Scanning…" for two minutes reads as hung.
        case scanningFolder(name: String)
        case scanningPhotos(done: Int, total: Int)
        case finished

        var isRunning: Bool {
            switch self {
            case .scanningFolder, .scanningPhotos: return true
            case .idle, .finished: return false
            }
        }
    }

    @Published private(set) var phase: Phase = .idle

    /// What the photo pass actually managed to do, so the result is auditable instead of
    /// implied. Reported even when it went fine, because "we read 0 of your 4 photos" and
    /// "your 4 photos are clean" are completely different facts that looked identical
    /// before: both showed no findings and no explanation.
    @Published private(set) var photoOutcome: PhotoOutcome?

    struct PhotoOutcome {
        let requested: Int
        let read: Int
        let unreadable: Int
        let withFindings: Int

        /// nil when nothing needs saying. Non-nil is a caveat the user must see.
        /// Whether the photo library was even looked at. Distinguishes "not asked" from
        /// "asked and found nothing", which read identically before.
        let attempted: Bool

        var caveat: String? {
            if !attempted {
                return "Photos were not scanned — access hasn't been allowed. "
                     + "Tap Scan My Device to set it up."
            }
            if requested == 0 {
                return "No photos were found in your library, so none were scanned."
            }
            if read == 0 {
                return "None of your \(requested) photos could be read. Photos stored only in "
                     + "iCloud are not downloaded, so they can't be scanned."
            }
            if unreadable > 0 {
                return "\(unreadable) of \(requested) photos couldn't be read (stored only in "
                     + "iCloud), so they weren't scanned."
            }
            return nil
        }
    }

    /// Set when a scan could not run, in the user's terms. Never a raw engine string.
    @Published var blockedMessage: String?

    /// Set by `cancel()`. The two engines each have their own `cancelScan()`, but this
    /// coordinator ALSO drives polling loops that wait on them, and those loops would
    /// spin forever on a cancelled scan — so the intent has to be visible here too.
    private var cancelled = false

    /// Stop whatever is running, at the source and in the loops waiting on it.
    ///
    /// A photo pass over 200 images is long enough that "let me out" is a requirement,
    /// not a nicety — and a progress bar with no way to stop it is the thing that makes
    /// people force-quit an app and not come back. Partial results are KEPT: the user
    /// gets what was found before they stopped, which is more useful than discarding it,
    /// and the results screen still reports how many sources were examined.
    func cancel(vm: ScanViewModel, photos: PhotoOCRScanner) {
        cancelled = true
        vm.cancelScan()
        photos.cancelScan()
    }

    /// Whether a one-tap scan is possible at all, i.e. at least one source is available.
    /// When false, the button opens setup instead of scanning — the SAME button, so Home
    /// never shows a dead control or a second competing call to action.
    static func hasAnySource(settings: ScanSettings) -> Bool {
        #if os(iOS)
        if PhotoLibraryAccess.current.canScan { return true }
        #endif
        return !settings.resolveBookmarks().isEmpty
    }

    /// Run every available source, folders first.
    ///
    /// Order is deliberate: a folder scan is fast and its findings are the ones a user
    /// can act on immediately (a file they can delete), whereas a photo pass over 200
    /// images takes long enough that they may background the app. Front-loading the
    /// cheap source means the results screen has something in it early.
    ///
    /// Photo results are MERGED (`appendExternalResults`), not loaded, so one scan
    /// produces one answer instead of the second source silently replacing the first.
    func runDeviceScan(vm: ScanViewModel,
                       photos: PhotoOCRScanner,
                       settings: ScanSettings,
                       insightsStore: InsightsStore) async {
        guard !phase.isRunning else { return }
        blockedMessage = nil
        photoOutcome = nil
        cancelled = false

        guard !settings.allDetectorsDisabled else {
            blockedMessage = "All detectors are disabled. Enable at least one in Settings to scan."
            return
        }

        // Captured BEFORE any scanning, because that is the only window the guard can
        // protect: ScanCompletion refuses to record when the generation moved, i.e. when the
        // user cleared history WHILE the scan was running. Reading it after the scan (as this
        // did) always compared the value to itself, so the guard could never fire and a
        // mid-scan Clear History was silently undone by the record that followed.
        let startResetGeneration = insightsStore.resetGeneration

        var scannedAnything = false

        // ── Folders ──────────────────────────────────────────────────────────────
        // Every remembered folder, in one pass. The user granted each of them once so
        // that this button would cover them all (issue #78).
        let folders = settings.resolveBookmarks()
        if !folders.isEmpty {
            let name = ScanViewModel.folderName(for: folders)
            phase = .scanningFolder(name: name)
            vm.applySettings(recursive: settings.recursive,
                             includeHidden: settings.includeHidden,
                             checks: settings.enabledChecks,
                             sensitivity: settings.sensitivity,
                             allDetectorsDisabled: settings.allDetectorsDisabled)
            // selectFolders() ENUMERATES (it calls scan() internally) and clears
            // `documents` first. That enumeration is async, so calling scanContents()
            // straight after it scanned an EMPTY list and produced no findings — the
            // "set it up, scan, nothing happens" bug. Wait for the walk to land, THEN
            // scan the contents, then wait for that.
            vm.selectFolders(folders)
            while vm.isScanning && !cancelled { try? await Task.sleep(nanoseconds: 100_000_000) }

            if cancelled {
                // Stop means stop. Falling through here reported "No scannable files found
                // in <folder>" — a factual claim about the folder — when the truth is the
                // walk was interrupted before it finished. The user then has a scan they
                // cancelled telling them their folder is empty.
                return
            }
            if vm.documents.isEmpty {
                blockedMessage = "No scannable files found in \(name)."
            } else {
                vm.scanContents()
                while vm.isDetecting && !cancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
                scannedAnything = true
            }
        }

        // ── Photo library ────────────────────────────────────────────────────────
        #if os(iOS)
        if !PhotoLibraryAccess.current.canScan {
            // Reported, not skipped in silence. A device scan that never looked at the
            // photo library previously produced no photo rows and no explanation, which
            // reads as "your photos are clean" — the false-clean claim again.
            photoOutcome = PhotoOutcome(requested: 0, read: 0, unreadable: 0,
                                        withFindings: 0, attempted: false)
        }
        if PhotoLibraryAccess.current.canScan && !cancelled {
            // Same configure() every other photo entry point calls — without it the
            // scanner runs with an empty checks list, which the engine reads as
            // "all detectors", silently ignoring the user's Settings.
            photos.configure(checks: settings.enabledChecks,
                             sensitivity: settings.sensitivity,
                             allDetectorsDisabled: settings.allDetectorsDisabled)
            let assets = PhotoLibraryAccess.recentImages(limit: settings.photoScanLimit)
            photoOutcome = PhotoOutcome(requested: assets.count, read: 0, unreadable: 0,
                                        withFindings: 0, attempted: true)
            if !assets.isEmpty {
                phase = .scanningPhotos(done: 0, total: assets.count)
                photos.scan(assets: assets)
                while photos.isScanning && !cancelled {
                    phase = .scanningPhotos(done: Int(photos.progress * Double(assets.count)),
                                            total: assets.count)
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
                // Bridge into the same dashboard the folder scan feeds, so Home's status
                // and the results screen describe the whole device rather than whichever
                // source happened to run last.
                let findings = photos.results.map(\.findings)
                vm.appendExternalResults(sourceName: "Photos",
                                         results: findings,
                                         totalScanned: photos.scannedCount,
                                         cleanNames: photos.cleanLabels,
                                         scannedAt: photos.sensitivity)
                // Teach the dashboard how to unmask a photo finding. Without this the
                // merged rows are permanently masked, which is why the review used to
                // need a SEPARATE "Photos with findings" route — a split the user should
                // never have seen, since it exposed our two scan pipelines rather than
                // anything about their device.
                //
                // Captures `photos` strongly on purpose: the provider must outlive the
                // scan (it is called later, when a row is tapped), and the scanner is the
                // only thing holding the OCR text reveal depends on.
                vm.photoRevealProvider = { [photos] path in
                    await photos.revealedFindings(forPath: path)
                }

                vm.photoRemaskHandler = { [photos] in photos.maskAllRevealed() }
                photoOutcome = PhotoOutcome(requested: assets.count,
                                            read: photos.scannedCount,
                                            unreadable: photos.unreadableCount,
                                            withFindings: photos.results.count,
                                            attempted: true)
                scannedAnything = true
            }
        }
        #endif

        if !scannedAnything {
            if blockedMessage == nil {
                blockedMessage = "Nothing to scan yet. Add a folder or allow Photos access."
            }
            phase = .finished
            return
        }

        // The step that was missing entirely. Home's dials read `insightsStore`, not the
        // view model, and recording used to happen only inside ContentView's onChange —
        // which never runs for a scan launched from Home. Without this the scan worked
        // and appeared to do nothing.
        //
        ScanCompletion.finish(vm: vm, settings: settings, insightsStore: insightsStore,
                              startResetGeneration: startResetGeneration)
        if cancelled {
            // Say so, rather than letting a short scan read as a complete one. The
            // findings that WERE collected are kept and recorded; what the user must not
            // conclude is that the device came back clean.
            blockedMessage = "Scan stopped. Showing what was found before you stopped it."
        }
        phase = .finished
    }
}
