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
        // Which source is being read, so the button can say something true while it
        // works — a scan that sits on "Scanning…" for two minutes reads as hung.
        //
        // A folder scan is two steps, and each carries its own counts. One
        // "Scanning iCloud Drive…" beside a spinner used to cover both, and over a
        // large iCloud Drive (where a file not on the device is downloaded before it
        // is read) that was minutes with nothing moving: it read as hung all the same.

        /// Listing the folders. The total is not known until the walk ends, so these
        /// are counts that go up: files found so far, and how many can be scanned.
        case findingFiles(name: String, progress: ListingProgress)
        /// Scanning what the listing found: files done, of how many.
        case scanningFolder(name: String, done: Int, total: Int)
        case scanningPhotos(done: Int, total: Int)
        case finished

        var isRunning: Bool {
            switch self {
            case .findingFiles, .scanningFolder, .scanningPhotos: return true
            case .idle, .finished: return false
            }
        }
    }

    @Published private(set) var phase: Phase = .idle

    /// Set the phase only when it differs. The loops below re-read the counts ten times
    /// a second, and assigning an equal value would still tell every observer to redraw.
    private func show(_ next: Phase) {
        if phase != next { phase = next }
    }

    /// What the photo pass actually managed to do, so the result is auditable instead of
    /// implied. Reported even when it went fine, because "we read 0 of your 4 photos" and
    /// "your 4 photos are clean" are completely different facts that looked identical
    /// before: both showed no findings and no explanation.
    @Published private(set) var photoOutcome: PhotoOutcome?

    struct PhotoOutcome: Equatable {
        /// The photos the scan set out to look at (the most recent ones, up to the limit).
        let requested: Int
        /// Photos that held text, which was read and scanned.
        let withText: Int
        /// Photos that were opened and held no text at all. They WERE looked at; there
        /// was simply nothing in them to scan. Not a gap.
        ///
        /// This count used to be left out, and Home said "12 of 200 photos read" for a
        /// library of 12 screenshots and 188 ordinary pictures: it read as 188 photos the
        /// app could not read. Worse, a library with no text in it at all was told "None
        /// of your 200 photos could be read", an iCloud explanation for photos that had
        /// been read perfectly well.
        let noText: Int
        /// Photos whose image could not be loaded at all (mostly: stored only in iCloud,
        /// which is not downloaded on purpose). These are the gap.
        let unreadable: Int
        let withFindings: Int
        /// The photos that store where they were taken, in the order they were checked.
        /// Any photo that was opened can be one, with text or without.
        ///
        /// The photos and not a count, so the list Home opens holds exactly the photos
        /// its line counts, and can show each one's picture: a library photo has no
        /// name, and its label in the results ("Photo 9") says nothing about which
        /// photo it is. They are not findings, and no coordinate is among them: the
        /// engine is asked whether each photo's position is a location, and only its
        /// answer is kept (PhotoLocation, LocatedPhoto).
        let locatedPhotos: [LocatedPhoto]

        /// Whether the photo library was even looked at. Distinguishes "not asked" from
        /// "asked and found nothing", which read identically before.
        let attempted: Bool

        /// The newest camera photos this scan opened and how many of them store a
        /// location: what the details screen reads the camera's setting from
        /// (CameraLocation.swift). nil when the scan did not look at photo locations.
        /// A `var` with a value so every place that builds an outcome without one still
        /// compiles.
        var newestCameraPhotos: NewestCameraPhotos? = nil

        /// Photos the scan actually looked at, with text or without.
        var checked: Int { withText + noText }

        /// How many of them store where they were taken.
        var withLocation: Int { locatedPhotos.count }

        /// The line about those photos, which opens them (a row on the scan details
        /// screen); nil when there are none.
        var locationLine: String? {
            PhotoLocationText.homeLine(withLocation: withLocation, checked: checked)
        }

        /// nil when nothing needs saying. Non-nil is a caveat the user must see.
        ///
        /// Only a photo that could not be OPENED is a gap. A photo with no text in it was
        /// looked at, and a scan stopped part-way has its own message; neither is "could
        /// not be read".
        var caveat: String? {
            if !attempted {
                // "Tap to set it up", not "Tap Scan My Device": this caveat is itself the
                // button (a row on the scan details screen, which opens the places
                // screen), and once a folder is allowed Scan My Device scans instead of
                // opening the places screen, so that instruction led nowhere.
                return "Photos were not scanned because Ferret Scan isn't allowed to read them. "
                     + "Tap to set it up."
            }
            if requested == 0 {
                return "No photos were found in your library, so none were scanned."
            }
            if unreadable >= requested {
                return "None of your \(requested) photos could be read. Photos stored only in "
                     + "iCloud are not downloaded, so they can't be scanned."
            }
            if unreadable > 0 {
                return "\(unreadable) of \(requested) photos couldn't be read (stored only in "
                     + "iCloud), so they weren't scanned."
            }
            return nil
        }

        /// What the scan did with the photos, as short phrases: how many were looked at,
        /// then how many of those held text. The scan details screen shows them on its
        /// Photos row. Empty when the library was not looked at or held no photos (the
        /// caveat covers those).
        ///
        /// "200 photos checked · 12 had text · 188 had no text" answers the two questions
        /// "12 of 200 photos read" left open: were they all looked at, and why do only 12
        /// appear in the results.
        var summary: [String] {
            guard attempted, requested > 0 else { return [] }
            var parts = [checked == requested
                ? "\(pluralized(requested, "photo")) checked"
                : "\(checked) of \(pluralized(requested, "photo")) checked"]
            guard checked > 0 else { return parts }
            if withText == 0 {
                parts.append(checked == 1 ? "it had no text" : "none had text")
            } else if noText == 0 {
                parts.append(checked == 1 ? "it had text" : "all had text")
            } else {
                parts.append("\(withText) had text")
                parts.append("\(noText) had no text")
            }
            return parts
        }
    }

    /// The settings the scan on screen ran with, or nil before the first one finished.
    ///
    /// Home compares them with the settings as they are now. When they differ, the
    /// results are not what a scan would report today, and Home says so and leaves the
    /// tap to the user (SettingsRefresh). Read when the scan starts, so a setting changed
    /// while it runs counts as changed afterwards.
    @Published private(set) var scannedWith: DeviceScanOptions?

    /// The folder places the scan on screen read, each by the name the user knows it by,
    /// for the details screen ("What was scanned"). Empty when it read no folder.
    @Published private(set) var scannedPlaces: [String] = []

    /// When the scan on screen finished; nil before the first one did.
    @Published private(set) var finishedAt: Date?

    /// The user stopped the scan on screen before it finished, so it did not check
    /// everything it set out to. The details screen says so beside what it did check.
    @Published private(set) var stoppedEarly = false

    /// Set when a scan could not run, in the user's terms. Never a raw engine string.
    @Published var blockedMessage: String?

    /// The places the last scan could NOT read (access lost, folder missing), so Home can
    /// say which ones were left out. The same places are named in the results' skipped
    /// list and make that result read as partial; see `recordSkipped`.
    @Published private(set) var skippedPlaces: [ScanPlace] = []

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
    ///
    /// Judged from each place's PROBED status, not from whether a bookmark resolves: a
    /// grant revoked in Settings still resolves, so counting it made the button start a
    /// scan that could read nothing instead of offering Allow again (issue #78).
    static func hasAnySource(settings: ScanSettings) -> Bool {
        #if os(iOS)
        let photosAllowed = PhotoLibraryAccess.current.canScan
        #else
        let photosAllowed = false
        #endif
        return PlacesFlow.hasAnySource(photosAllowed: photosAllowed, places: settings.places(probe: true))
    }

    /// Name every place this scan could not read in the skipped list, and mark the result
    /// partial through the flag every results surface already honours: the results bar
    /// says "results are partial" instead of the clean headline, the risk banner and Home
    /// say so, and the exported report states the gap. No new notion of "partial".
    ///
    /// Called once the result is final (after the photo merge, which rebuilds the totals).
    /// Idempotent per place: an entry already listed is not added again.
    static func recordSkipped(_ places: [ScanPlace], in vm: ScanViewModel) {
        let listed = Set(vm.skippedFiles.map { $0.path })
        let entries = places.compactMap { PlacesFlow.skippedEntry(for: $0) }
            .filter { !listed.contains($0.path) }
        guard !entries.isEmpty else { return }
        vm.skippedFiles = (vm.skippedFiles + entries)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // Counted in both totals, as findDocuments counts an unreadable root, so the
        // dashboard's skipped tier and "N skipped" include the place.
        vm.skipped += entries.count
        vm.totalFiles += entries.count
        vm.listingTruncated = true
    }

    /// Run every available source, folders first.
    ///
    /// Order is deliberate: a folder scan is fast and its findings are the ones a user
    /// can act on immediately (a file they can delete), whereas a photo pass over 200
    /// images takes long enough that they may background the app. Front-loading the
    /// cheap source means the results screen has something in it early.
    ///
    /// Photo results are MERGED (`appendExternalResults`) into this scan's folder results,
    /// so one scan produces one answer instead of the second source silently replacing the
    /// first. When this scan read no folder they are loaded instead, so an earlier scan's
    /// folder results are never passed off as part of this one.
    ///
    /// Only ALLOWED places are read. A place that needs attention (access lost, folder
    /// missing) is named in the skipped list and makes the result partial (issue #78).
    func runDeviceScan(vm: ScanViewModel,
                       photos: PhotoOCRScanner,
                       settings: ScanSettings,
                       insightsStore: InsightsStore) async {
        guard !phase.isRunning else { return }
        blockedMessage = nil
        photoOutcome = nil
        skippedPlaces = []
        scannedPlaces = []
        stoppedEarly = false
        cancelled = false

        guard !settings.allDetectorsDisabled else {
            blockedMessage = "All detectors are disabled. Enable at least one in Settings to scan."
            return
        }

        // From here to every way out, the results are still being put together: the
        // files first, then the photos merged into them. The dashboard shows the scan's
        // progress for as long as this is set, not numbers that climb and then jump
        // (ScanViewModel.resultsStillComing). After the two guards above on purpose: a
        // call they turn away has started nothing and must not clear a running scan's flag.
        vm.resultsStillComing = true
        defer { vm.resultsStillComing = false }

        // What this scan runs with, kept for Home once it has finished (`scannedWith`).
        let options = settings.deviceScanOptions

        // Cancel on the Scan tab reaches the content scan through the view model, and
        // this coordinator, waiting on it, saw the wait end and carried on: the files
        // stopped, the photo pass started anyway, and the result read as a finished scan.
        // The view model counts its cancels; one that happened since this scan began is a
        // stop, treated like Stop on Home (`cancel`). Read before the listing starts,
        // and nothing in this method cancels the view model except `cancel` itself.
        let cancelsAtStart = vm.cancelCount
        func noticeStopFromScanTab() {
            guard !cancelled, vm.cancelCount != cancelsAtStart else { return }
            cancelled = true
            photos.cancelScan()
        }

        // Captured BEFORE any scanning, because that is the only window the guard can
        // protect: ScanCompletion refuses to record when the generation moved, i.e. when the
        // user cleared history WHILE the scan was running. Reading it after the scan (as this
        // did) always compared the value to itself, so the guard could never fire and a
        // mid-scan Clear History was silently undone by the record that followed.
        let startResetGeneration = insightsStore.resetGeneration

        var scannedAnything = false

        // ── Places ───────────────────────────────────────────────────────────────
        // Every place's status, re-read NOW rather than trusted from launch: the user can
        // revoke a grant in Settings > Privacy & Security > Files and Folders, delete or
        // move the folder, or sign out of iCloud while the app is in the background, and
        // Apple says the app "must be ready to handle failures" there
        // (developer.apple.com/documentation/uikit/providing-access-to-directories).
        // `resolveBookmarks()` first: it refreshes stale bookmarks, which the probe then
        // reads.
        // The app's own folder first, in a build that shares it with the user: covered
        // without any grant, so a device scan there always has at least one folder
        // source. A build that does not share it (a released one) reads only what the
        // user allowed: that folder is no place there, and its user can put nothing in
        // it (PlaceAvailability.sharesAppFolder). `resolveBookmarks()` stays
        // user-grants-only (the quick action and macOS restore mean "folders the user
        // allowed").
        #if os(iOS)
        let roots = ScanSettings.appFolderRoots() + settings.resolveBookmarks()
        #else
        let roots = settings.resolveBookmarks()
        #endif
        let places = settings.places(probe: true)
        // A place that needs attention is left out of the walk and reported instead
        // (`recordSkipped`, below), and Home's banner offers Allow again.
        skippedPlaces = places.filter { $0.status.needsAttention }
        NotificationCenter.default.post(name: .placesDidChange, object: nil)

        // ── Folders ──────────────────────────────────────────────────────────────
        // Every allowed folder place, in one pass. The user granted each of them once so
        // that this button would cover them all (issue #78).
        let folders = PlacesFlow.scanRoots(roots, places: places)
        // Whether THIS scan produced folder results for the photos to merge into. When it
        // did not, the view model may still hold an EARLIER scan's folder results (a place
        // that has since lost access), and merging would present those as this scan's.
        var scannedFolders = false
        if !folders.isEmpty {
            scannedFolders = true
            // Place names ("iCloud Drive"), not folder names ("com~apple~CloudDocs").
            let name = PlacesFlow.scanningName(roots: folders, places: places)
            scannedPlaces = PlacesFlow.scanningNames(roots: folders, places: places)
            phase = .findingFiles(name: name, progress: ListingProgress())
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
            //
            // Both waits pass the view model's counts on to the phase, the way the
            // photo wait below always has, so Home shows a number that moves.
            vm.selectFolders(folders)
            while vm.isScanning && !cancelled {
                show(.findingFiles(name: name, progress: vm.listingProgress))
                try? await Task.sleep(nanoseconds: 100_000_000)
            }

            if cancelled {
                // Stop means stop. Falling through here reported "No scannable files found
                // in <folder>" — a factual claim about the folder — when the truth is the
                // walk was interrupted before it finished. The user then has a scan they
                // cancelled telling them their folder is empty.
                //
                // Back to idle on the way out: returning with the phase still on the
                // folder step left Home on a progress row whose Stop did nothing.
                phase = .idle
                return
            }
            if vm.documents.isEmpty {
                blockedMessage = "No scannable files found in \(name)."
            } else {
                vm.scanContents()
                while vm.isDetecting && !cancelled {
                    show(.scanningFolder(name: name, done: vm.detectDone, total: vm.detectTotal))
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                // The wait above also ends when the Scan tab's Cancel stopped the scan.
                noticeStopFromScanTab()
                scannedAnything = true
            }
        }

        // ── Photo library ────────────────────────────────────────────────────────
        #if os(iOS)
        if !PhotoLibraryAccess.current.canScan {
            // Reported, not skipped in silence. A device scan that never looked at the
            // photo library previously produced no photo rows and no explanation, which
            // reads as "your photos are clean" — the false-clean claim again.
            photoOutcome = PhotoOutcome(requested: 0, withText: 0, noText: 0, unreadable: 0,
                                        withFindings: 0, locatedPhotos: [], attempted: false)
        }
        if PhotoLibraryAccess.current.canScan && !cancelled {
            // Same configure() every other photo entry point calls — without it the
            // scanner runs with an empty checks list, which the engine reads as
            // "all detectors", silently ignoring the user's Settings.
            //
            // From `options`, the settings this scan started with, and not from the
            // settings as they are by now. Settings can be opened while the files are
            // being scanned, and a change made there used to reach the photos and not
            // the files: one result at two report levels, kept as "scanned with" the
            // first. A change made during a scan counts as made after it.
            photos.configure(checks: options.scan.checks,
                             sensitivity: options.scan.sensitivity,
                             allDetectorsDisabled: options.scan.allDetectorsDisabled)
            let assets = PhotoLibraryAccess.recentImages(limit: options.photoScanLimit)
            photoOutcome = PhotoOutcome(requested: assets.count, withText: 0, noText: 0,
                                        unreadable: 0, withFindings: 0, locatedPhotos: [],
                                        attempted: true)
            if !assets.isEmpty {
                phase = .scanningPhotos(done: 0, total: assets.count)
                photos.scan(assets: assets)
                while photos.isScanning && !cancelled {
                    phase = .scanningPhotos(done: Int(photos.progress * Double(assets.count)),
                                            total: assets.count)
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    noticeStopFromScanTab()
                }
                // Bridge into the same dashboard the folder scan feeds, so Home's status
                // and the results screen describe the whole device rather than whichever
                // source happened to run last.
                let findings = photos.results.map(\.findings)
                if scannedFolders {
                    vm.appendExternalResults(sourceName: "Photos",
                                             results: findings,
                                             totalScanned: photos.scannedCount,
                                             cleanNames: photos.cleanLabels,
                                             scannedWith: photos.detectionOptions)
                } else {
                    // No folder was read this time, so the photos ARE the whole answer:
                    // load, do not merge into whatever an earlier scan left loaded.
                    vm.loadExternalResults(sourceName: "Photos",
                                           results: findings,
                                           totalScanned: photos.scannedCount,
                                           cleanNames: photos.cleanLabels,
                                           scannedWith: photos.detectionOptions)
                    // loadExternalResults keeps these three from the earlier folder scan.
                    // This result has no listing and no file reads, so they describe
                    // nothing in it; left set, a clean photo scan read as partial.
                    vm.listingTruncated = false
                    vm.unlistedFiles = 0
                    vm.filesFailedToScan = 0
                }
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
                // And how to show the photo a row is about, once its values are revealed.
                // The scanner keeps the picture of every photo with findings.
                vm.photoPictureProvider = { [photos] path in photos.pictures(forPath: path) }
                // Every photo lands in exactly one of the three counts: held text and
                // was scanned, was opened and held none, or could not be opened. The
                // photos that store a location are named beside those counts, and are
                // some of the photos that were opened.
                photoOutcome = PhotoOutcome(requested: assets.count,
                                            withText: photos.scannedCount,
                                            noText: photos.noTextCount,
                                            unreadable: photos.unreadableCount,
                                            withFindings: photos.results.count,
                                            locatedPhotos: photos.locatedPhotos,
                                            attempted: true,
                                            newestCameraPhotos: photos.newestCameraPhotos)
                scannedAnything = true
            }
        }
        #else
        _ = scannedFolders   // no photo-library pass on the Mac, so nothing merges into it
        #endif

        if !scannedAnything {
            if blockedMessage == nil {
                // When places were left out, "nothing to scan yet" would be false: there
                // is something, Ferret Scan just lost it. Home's banner has the fix.
                blockedMessage = skippedPlaces.isEmpty
                    ? "Nothing to scan yet. Add a folder or allow Photos access."
                    : "Nothing was scanned. Allow your places again to include them."
            }
            scannedWith = options
            finishedAt = Date()
            phase = .finished
            return
        }

        // After the photo merge, which rebuilds the totals: name what was left out and
        // mark the result partial, so it never reads as clean.
        Self.recordSkipped(skippedPlaces, in: vm)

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
        stoppedEarly = cancelled
        scannedWith = options
        // The results are this scan's wherever they are shown. The Scan tab shows them
        // too and cannot see this coordinator, so the view model carries it.
        vm.noteDeviceScanFinished(with: options)
        finishedAt = Date()
        phase = .finished
    }

    #if DEBUG
    // MARK: - UI-test seed

    /// Put this coordinator and `vm` in the state a finished device scan leaves them in,
    /// with made-up results that fill every part of Home's card and of the scan details
    /// screen: files with findings, files not fully examined, files left out, photos
    /// that could not be read, photos that store a location, and a scan that ran at
    /// "High risk only".
    ///
    /// The only way a UI test reaches that card. A real device scan needs the photo
    /// library and folders with files in them, and a simulator in CI has neither, so no
    /// UI test ever saw the finished state. Nothing here runs the engine, reads a file
    /// or asks for a permission: the located photos have identifiers no library holds,
    /// so their pictures would show as no longer available.
    ///
    /// Compiled out of Release entirely, and driven by the `-seedDeviceScan` launch
    /// argument. With `-reportEverything` beside it the settings differ from the ones
    /// this scan "ran with", so the changed-setting note shows too.
    func seedFinishedScan(vm: ScanViewModel, settings: ScanSettings) {
        guard phase == .idle else { return }

        let folder = "/DeviceScanSample/Downloads"
        func file(_ name: String, finding type: String? = nil, masked: String = "",
                  notExamined cause: String? = nil) -> FileFindings {
            let findings = type.map {
                [Finding(type: $0, validator: $0.lowercased(), confidence: .high,
                         confidenceScore: 95, line: 2, masked: masked, matchText: "",
                         rationale: "", verdict: "likely_real")]
            } ?? []
            return FileFindings(path: "\(folder)/\(name)", name: name,
                                incomplete: cause != nil,
                                notExamined: cause.map { [NotExaminedInfo(cause: $0, detail: "")] } ?? [],
                                error: "", findings: findings)
        }

        // 1423 files: three with a high-risk finding, two not fully examined, the rest
        // clean. Twelve photos held text and were clean. Every finding is high risk,
        // because this scan "ran" at High risk only.
        var files = [
            file("passwords.txt", finding: "SECRETS", masked: "••••••••••••"),
            file("tax-return-2025.pdf", finding: "SSN", masked: "•••-••-••••"),
            file("contacts.csv", finding: "CREDIT_CARD", masked: "••••-••••-••••-••••"),
            file("scan-0042.pdf", notExamined: "no body text (metadata still scanned)"),
            file("export.docx", notExamined: "coverage cut short"),
        ]
        files += (1...1418).map { file("notes-\($0).txt") }
        // The settings as they are, except the report level: this scan ran at the
        // level a new install starts with.
        let now = settings.deviceScanOptions
        let ranWith = DeviceScanOptions(
            scan: ScanOptions(recursive: now.scan.recursive, includeHidden: now.scan.includeHidden,
                              checks: now.scan.checks,
                              allDetectorsDisabled: now.scan.allDetectorsDisabled,
                              sensitivity: .highOnly),
            photoScanLimit: now.photoScanLimit)
        vm.loadExternalResults(sourceName: "Photos", results: files,
                               totalScanned: files.count + 12,
                               cleanNames: (1...12).map { "Photo \($0)" },
                               scannedWith: ranWith.scan.detection)
        vm.folders = [URL(fileURLWithPath: folder, isDirectory: true)]
        // 340 files the listing left out, each one in the list the "Left out" row opens.
        vm.skippedFiles = (1...340).map { index in
            let name = index % 4 == 0 ? "backup-\(index).zip" : "clip-\(index).mp4"
            return SkippedFile(path: "\(folder)/\(name)", name: name,
                               ext: index % 4 == 0 ? ".zip" : ".mp4", size: 0,
                               sizeHuman: index % 4 == 0 ? "340 MB" : "48 MB",
                               reason: "Unsupported file type")
        }
        vm.skipped = vm.skippedFiles.count

        // 200 photos asked for: 163 opened (12 with text), 37 stored only in iCloud.
        // 143 of the ones opened store where they were taken.
        let day: TimeInterval = 86_400
        let located = (0..<143).map { index in
            LocatedPhoto(assetIdentifier: "device-scan-sample-\(index)", label: "Photo \(index + 1)",
                         taken: Date(timeIntervalSinceNow: -Double(index) * day), hasFindings: false)
        }
        // Eight of the ten newest camera photos store one, so the screen says the
        // camera is probably still adding it and shows the steps.
        photoOutcome = PhotoOutcome(requested: 200, withText: 12, noText: 151, unreadable: 37,
                                    withFindings: 0, locatedPhotos: located, attempted: true,
                                    newestCameraPhotos: NewestCameraPhotos(considered: 10, withLocation: 8))
        scannedPlaces = [PlaceKind.appFolder.title, PlaceKind.downloads.title,
                         PlaceKind.iCloudDrive.title]
        skippedPlaces = []
        stoppedEarly = false
        blockedMessage = nil

        scannedWith = ranWith
        // As a real device scan ends: the results are a device scan's for the Scan tab too.
        vm.noteDeviceScanFinished(with: ranWith)
        finishedAt = Date()
        phase = .finished
    }
    #endif
}
