// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftUI

/// Drives the folder scan + delete flow and publishes state to the UI.
@MainActor
final class ScanViewModel: ObservableObject {
    /// The folders this result set covers. One for a folder picked in the Scan tab or
    /// on the Mac; several for a device scan over every remembered folder (issue #78:
    /// iOS cannot discover folders, so covering more of the device means the user
    /// grants more than one). Every root's security scope is held while files under
    /// it are read, and results stay keyed by absolute path, so two roots never collide.
    @Published var folders: [URL] = []
    /// The first folder, or nil. Kept as the single-folder view for callers that mean
    /// "the folder" (the Mac picker replaces it; Settings re-saves it; a photos-only
    /// result set stores its synthetic "/Photos" label here). Setting it replaces the
    /// whole list.
    var folder: URL? {
        get { folders.first }
        set { folders = newValue.map { [$0] } ?? [] }
    }
    @Published var recursive: Bool = true
    @Published var documents: [FoundDocument] = []
    @Published var skippedFiles: [SkippedFile] = []
    @Published var totalFiles: Int = 0
    @Published var skipped: Int = 0
    @Published var isScanning: Bool = false
    @Published var lastDelta: (new: Int, removed: Int)?
    @Published var errorMessage: String?

    // Detection results, keyed by document path.
    @Published var findingsByPath: [String: FileFindings] = [:]
    @Published var isDetecting: Bool = false
    @Published var detectProgress: Double = 0        // 0…1 across the batch
    /// The same progress as counts, for "37 of 1240 files": files scanned so far and
    /// files to scan in the content scan in flight (`isDetecting`). Afterwards they
    /// hold the last scan's counts, and zero after a cancel.
    @Published private(set) var detectDone: Int = 0
    @Published private(set) var detectTotal: Int = 0
    /// The running counts of the folder listing in flight (`isScanning`): files looked
    /// at so far and how many of them can be scanned. The total is not known until the
    /// listing ends, so this is a count that goes up, not a fraction. After the listing
    /// it holds that listing's totals.
    @Published private(set) var listingProgress = ListingProgress()
    /// Files that could not be read/scanned this pass (materialize or decode
    /// failure). Non-zero ⇒ the scan results are PARTIAL — surfaced so a scan
    /// failure is never silently counted as a clean file. Reset each content scan.
    @Published var filesFailedToScan: Int = 0
    /// The folder listing hit a facade cap, so `documents` is not every scannable
    /// file and the results are PARTIAL. Set by the finder, reset with the folder.
    @Published var listingTruncated: Bool = false
    /// Scannable files counted but not listed (so never scanned); see
    /// `FindResult.unlistedFiles`. Zero when only the skipped/error lists were cut.
    @Published var unlistedFiles: Int = 0

    /// A scan that fills this result set in more than one pass is still running, so what
    /// is loaded is part of its result and not the result.
    ///
    /// Set by the device scan for its whole run: it lists the folders, scans the files,
    /// then reads the photo library and merges the photos in. `isScanning` and
    /// `isDetecting` each cover one of those steps and are false between them and
    /// during the photo pass. The dashboard reads this to keep showing the scan's
    /// progress until the last pass has landed (`dashboardProgress`).
    @Published var resultsStillComing = false

    /// The scan that is still producing the results on screen, for the dashboard; nil
    /// when none is, and the dashboard shows the results (DashboardProgress).
    var dashboardProgress: DashboardProgress? {
        DashboardProgress.current(listing: isScanning, listingName: folderName,
                                  listingProgress: listingProgress,
                                  scanningFiles: isDetecting, done: detectDone, total: detectTotal,
                                  moreResultsComing: resultsStillComing)
    }

    // MARK: - What the results were scanned with

    /// The detectors and the report level the results on screen were scanned with; nil
    /// while nothing has been scanned.
    ///
    /// The "Scanned with" line under a verdict is written from this and not from the
    /// settings. A setting can change without the results being scanned again: a device
    /// scan's results wait for the next device scan, and a scan with every detector off
    /// is refused. The line then described a scan that had not run.
    ///
    /// Set where a scan starts or its results are loaded, so it is about the rows on
    /// screen: `scanContents()`, `loadExternalResults`, `appendExternalResults`.
    @Published private(set) var scannedWith: DetectionOptions?

    /// The settings of the device scan these results came from; nil when they came from
    /// anything else (a folder picked in the Scan tab, Scan Photos, the Mac).
    ///
    /// A device scan's results are replaced only by a device scan (ScanOptions.swift).
    /// Home knows one ran from its own coordinator. The Scan tab shows the same results
    /// and has only this view model to ask, so the device scan leaves its settings here
    /// when it finishes (`noteDeviceScanFinished`), and anything else that replaces the
    /// results clears them.
    @Published private(set) var deviceScanOptions: DeviceScanOptions?

    /// The device scan calls this once its results are final, with the settings it ran
    /// with.
    func noteDeviceScanFinished(with options: DeviceScanOptions) {
        deviceScanOptions = options
    }

    /// The results on screen are a device scan's: one that finished, or one that is
    /// still putting them together (`resultsStillComing`). The Scan tab leaves these to
    /// the device scan, as Home does for a scan "running or finished": a pass of its own
    /// in the middle of one would scan the files with other settings than the photos
    /// get.
    var holdsDeviceScan: Bool { deviceScanOptions != nil || resultsStillComing }

    /// A device scan has finished and its results are still the ones on screen. Home's
    /// card shows "Review" and the details row only then: after a scan of its own on the
    /// Scan tab, or a folder loaded there, the results are not the device scan's and the
    /// card would describe a scan they did not come from. `holdsDeviceScan` is not this:
    /// it is also true while the results are still being put together.
    var showsFinishedDeviceScan: Bool { hasScanned && deviceScanOptions != nil }

    /// The level the results on screen were scanned at, which is what a zero-findings
    /// claim, the clean headline and a report's own line have to say. `sensitivity` is
    /// the level the NEXT scan runs at: it moves the moment Settings closes, while a
    /// device scan's results wait for the next device scan, so after a changed setting
    /// the headline said "No findings" at a level the files were not scanned at.
    /// Falls back to the applied level when nothing recorded one (before any scan).
    var resultsSensitivity: FindingSensitivity { scannedWith?.sensitivity ?? sensitivity }

    /// How many times a scan was cancelled or the session was reset, since the view
    /// model was made. The device scan notes it when it starts and compares it as it goes,
    /// because Cancel on the Scan tab stops the content scan through the view model and
    /// the coordinator waiting on it cannot otherwise tell a stop from a finish.
    private(set) var cancelCount = 0

    /// How the scan on screen was narrowed, for the "Scanned with" line: "9 of 12
    /// detectors · high-risk findings only". nil when it was not narrowed, and before
    /// any scan. `detectorCount` is how many detectors the engine has
    /// (`ScanSettings.allChecks`).
    func coverageCaveat(detectorCount: Int) -> String? {
        scannedWith?.coverageCaveat(detectorCount: detectorCount)
    }

    /// The detectors and the level the next scan runs with, as `applySettings` left them.
    private var appliedDetection: DetectionOptions {
        DetectionOptions(checks: checks, allDetectorsDisabled: allDetectorsDisabled,
                         sensitivity: sensitivity)
    }

    /// One-line partial-coverage notice for a truncated listing, or nil. Shared by
    /// the iOS and macOS banners and Home's summary so all three say the same thing.
    var listingTruncatedNotice: String? {
        guard listingTruncated else { return nil }
        if unlistedFiles > 0 {
            return "Folder too large — \(pluralized(unlistedFiles, "file")) not scanned, results are partial"
        }
        return "Folder listing was cut short — results are partial"
    }

    /// The Insights store to keep in sync when AI adjusts a finding's confidence,
    /// so history matches the dashboard. Weak — the store owns its own lifetime;
    /// set once by RootTabView. Optional so the VM works standalone (tests/photos).
    weak var insightsStore: InsightsStore?

    /// On-device AI second opinions, keyed by a file-qualified finding id
    /// (`"<path>#<finding.id>"` — Finding.id alone isn't unique across files).
    /// In-memory only, never persisted (mirrors the revealed-value privacy model),
    /// and cleared on background / when scan results are replaced. RAISE-ONLY: an
    /// AI verdict may only RAISE a finding's displayed confidence (highRisk); a
    /// likelyTest opinion is advisory and never lowers the band. The engine's
    /// original confidence is always preserved on the Finding itself.
    @Published var aiVerdicts: [String: AIVerdict] = [:]
    @Published var isVerifyingAI: Bool = false
    /// File-qualified ids of findings that were sent to the AI but got no verdict
    /// back (the model failed/abstained even after retry). Drives the honest
    /// "Not checked by AI" per-row marker and the "checked N of M — tap to retry"
    /// banner, so a coverage gap is explicit, not a silent blank. Same lifetime as
    /// aiVerdicts (in-memory, cleared on re-mask / results replacement).
    @Published var aiUnchecked: Set<String> = []
    /// Live progress while verifying: (# findings judged so far, total sent).
    @Published var aiProgress: (done: Int, total: Int) = (0, 0)

    /// Whether the app scene is currently active (foreground). Set by ContentView
    /// on scenePhase changes. An async reveal that lands AFTER the app backgrounds
    /// must NOT persist raw values — this flag lets the reveal continuation drop
    /// them instead, so a late-landing reveal can't retain a secret while suspended.
    /// `@Published` so multi-window surfaces (All Findings) can clear their local
    /// reveal tracking when the app deactivates — on macOS scenePhase doesn't
    /// reliably fire on deactivate, so views observe this instead.
    @Published var sceneActive: Bool = true

    /// True once a scan-for-contents pass has run over the current folder.
    var hasScanned: Bool { !findingsByPath.isEmpty }

    /// Offer the remembered folder rather than dumping its contents?
    ///
    /// Lives here, not in the view, so the rule is testable — it is the condition that
    /// decides whether the Scan tab opens on a directory the user never chose.
    ///
    /// Every clause matters: a folder picked in THIS session must still show its listing
    /// (that is the pick → review → scan flow), findings must keep it (results are the
    /// thing the user asked for), and an in-flight scan must not be interrupted by the
    /// launcher appearing over its progress.
    var shouldOfferRestoredFolder: Bool {
        folderWasRestored && !hasScanned && !isScanning && !isDetecting
    }

    /// The loaded folder came from a saved bookmark, not from a pick in this session.
    ///
    /// Cleared as soon as a scan produces results, because at that point the listing is
    /// evidence rather than an unrequested directory dump.
    @Published var folderWasRestored = false

    /// Stable AI-verdict key for a finding in a given file.
    func aiKey(path: String, finding: Finding) -> String { finding.qualifiedID(inFileAt: path) }

    /// The AI second opinion for a finding, if one exists.
    func aiVerdict(for finding: Finding, inFileAt path: String) -> AIVerdict? {
        aiVerdicts[aiKey(path: path, finding: finding)]
    }

    /// The confidence to DISPLAY for a finding: the AI's suggestion if present,
    /// else the engine's original.
    func effectiveConfidence(_ finding: Finding, inFileAt path: String) -> Confidence {
        aiVerdicts[aiKey(path: path, finding: finding)]?.suggestedConfidence ?? finding.confidence
    }

    /// Effective (AI-adjusted) confidence breakdown across the WHOLE current scan
    /// (every file), plus a map of signature-key → effective band, for pushing into
    /// the Insights record so history matches the dashboard. The Insights record
    /// for a folder AGGREGATES all its files (see InsightsStore.recordScan), so this
    /// must aggregate all files too — syncing a single file's numbers would erase
    /// the others from current exposure. Bands are keyed by `FindingSignature.bandKey`
    /// (matches InsightsStore's rewrite key + FindingSignature identity; confidence
    /// excluded from identity).
    func effectiveBreakdown() -> (high: Int, medium: Int, low: Int, bands: [String: String]) {
        var high = 0, medium = 0, low = 0
        var bands: [String: String] = [:]
        for (path, file) in findingsByPath {
            for f in file.findings {
                let c = effectiveConfidence(f, inFileAt: path)
                switch c { case .high: high += 1; case .medium: medium += 1; case .low: low += 1 }
                bands[FindingSignature.bandKey(filePath: path, validator: f.validator,
                                               type: f.type, line: f.line, masked: f.masked)] = c.rawValue
            }
        }
        return (high, medium, low, bands)
    }

    /// Count findings across all files whose EFFECTIVE confidence matches `band`.
    private func effectiveCount(_ band: Confidence) -> Int {
        findingsByPath.reduce(0) { acc, kv in
            acc + kv.value.findings.filter { effectiveConfidence($0, inFileAt: kv.key) == band }.count
        }
    }

    /// Total findings across every scanned document.
    var totalFindings: Int { findingsByPath.values.reduce(0) { $0 + $1.findingCount } }
    var filesWithHits: Int { findingsByPath.values.filter { $0.findingCount > 0 }.count }
    /// Files that contain at least one HIGH (effective) finding — the red tier of
    /// File Health — vs. files that have findings but none high (the orange tier).
    var filesWithHigh: Int {
        findingsByPath.reduce(0) { acc, kv in
            acc + (kv.value.findings.contains { effectiveConfidence($0, inFileAt: kv.key) == .high } ? 1 : 0)
        }
    }
    var filesWithFindingsNoHigh: Int { filesWithHits - filesWithHigh }

    /// Files the engine could honestly clear — counted, not inferred by subtraction.
    ///
    /// The dashboard used `documents.count - filesWithHits`, which silently counted
    /// every unreadable or partially-read file as clean: arithmetic cannot tell the
    /// difference between "nothing to find" and "could not look". See
    /// `FileFindings.isVerifiedClean`.
    var filesVerifiedClean: Int { findingsByPath.values.filter { $0.isVerifiedClean }.count }

    /// Files that were attempted but not fully read (engine error or partial
    /// coverage). Used for messaging, where overlap does not matter: a file can have
    /// findings AND be incomplete.
    var filesNotFullyExamined: Int { findingsByPath.values.filter { $0.notFullyExamined }.count }

    /// The subset with NO findings — the ones that would otherwise pass for clean.
    ///
    /// Separate from the count above because the dashboard's stacked bar needs
    /// mutually exclusive tiers or it overflows its own width. A file with findings
    /// that was also cut short stays in the findings tiers: the matches it did
    /// surface are the more actionable fact, and the file's own detail screen still
    /// carries the partial-coverage caveat.
    var filesNotExaminedWithoutFindings: Int {
        findingsByPath.values.filter { $0.findingCount == 0 && $0.notFullyExamined }.count
    }

    /// Files offered for scanning that produced no result at all — the `.unreadable`
    /// outcome, which is recorded in `skippedFiles` but never lands in
    /// `findingsByPath`.
    ///
    /// These are why the dashboard could not keep inferring clean by subtraction.
    /// `documents.count - filesWithHits` swept them into the green tier, which is
    /// precisely what the fail-loud comment on the `.unreadable` branch says must not
    /// happen ("must NOT be silently dropped (which would count it as clean)") — the
    /// branch did its job and the dashboard arithmetic undid it. Surfaced with the
    /// skipped tier so the bar still sums to the file total.
    var filesWithNoResult: Int { max(0, documents.count - findingsByPath.count) }
    var totalHigh: Int { effectiveCount(.high) }
    var totalMedium: Int { effectiveCount(.medium) }
    var totalLow: Int { effectiveCount(.low) }
    /// The current scan's threat level, derived from the shared ThreatLevel logic.
    var threatLevel: ThreatLevel {
        .from(hasScanned: hasScanned, high: totalHigh, medium: totalMedium, low: totalLow)
    }

    /// The picked folder's name, neutralized for display. This one property is the
    /// source for the whole folder-name fan-out — the scan header, the empty-state
    /// copy, the PDF report's "Folder:" line, and (via InsightsStore.recordScan)
    /// every PERSISTED scan record shown in Home and Insights. Sanitizing here
    /// covers all of them, including the records already on their way to disk.
    var folderName: String { Self.folderName(for: folders) }
    var hasFolder: Bool { !folders.isEmpty }

    /// One folder: its name. Two: "A and B". More: "A and 2 more folders". Every name
    /// goes through `displaySafe`, like the single-folder label always did.
    nonisolated static func folderName(for folders: [URL]) -> String {
        // A place at its known location is named as the user knows it: the iCloud Drive
        // root is a folder literally called "com~apple~CloudDocs", which nobody should
        // read in a scan title. Any other folder keeps its own name.
        let names = folders.map { url in
            PlaceKind.knownKind(forPath: url.standardizedFileURL.path)?.title
                ?? url.lastPathComponent.displaySafe
        }
        switch names.count {
        case 0: return "No folder selected"
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names[0]) and \(names.count - 1) more folders"
        }
    }

    /// The Insights location this result set is recorded under. One folder: its path,
    /// unchanged. Several: their sorted paths joined, so the same SET of folders is one
    /// stable location, and a later scan of one of them alone is a different location.
    /// Recording a multi-folder scan under its first folder's path would make that
    /// single-folder scan report the other folders' findings as resolved.
    var recordLocationPath: String? {
        guard !folders.isEmpty else { return nil }
        if folders.count == 1 { return folders[0].path }
        return folders.map(\.path).sorted().joined(separator: "\n")
    }

    // MARK: - What the loaded results actually cover
    //
    // The results list is SHARED: Home's device scan, "Scan a Folder" and "Scan Photos"
    // all load into this one view model. It was described as a folder regardless, so a
    // device scan covering a folder AND the camera roll announced only the folder — the
    // photos silently absent from the description of a scan they were half of.
    //
    // Derived from the loaded rows rather than from `folder`, because for a photos-only
    // scan `folder` is a SYNTHETIC path ("/Photos") invented to fill this slot. Counting
    // rows is true in every case, including the mixed one that has no honest folder name.

    /// Results that came ONLY from the photo library, so `folder` is the synthetic
    /// "/Photos" path rather than anywhere on disk.
    var isPhotoOnlyResults: Bool {
        !documents.isEmpty && documents.allSatisfy { $0.path.hasPrefix("photo:") }
    }

    /// Camera-roll rows, findings-bearing and clean alike (both use the `photo:` prefix).
    var photoResultCount: Int { documents.filter { $0.path.hasPrefix("photo:") }.count }

    /// Rows that came from the filesystem.
    var fileResultCount: Int { documents.count - photoResultCount }

    /// Icon for the loaded results: a folder only when it really was just a folder.
    var resultsSourceIcon: String {
        if photoResultCount > 0 && fileResultCount > 0 { return "square.stack.3d.up.fill" }
        if photoResultCount > 0 { return "photo.fill" }
        return "folder.fill"
    }

    /// Headline naming the source(s). Never claims a folder name for photos.
    var resultsSourceTitle: String {
        if photoResultCount > 0 && fileResultCount > 0 { return "\(folderName) + Photos" }
        if photoResultCount > 0 { return "Photos" }
        return folderName
    }

    /// "21 files · 32 photos" — both halves visible when both were scanned, so a mixed
    /// scan cannot read as a file-only one.
    var resultsSourceDetail: String {
        var parts: [String] = []
        if fileResultCount > 0 { parts.append(pluralized(fileResultCount, "file")) }
        if photoResultCount > 0 { parts.append(pluralized(photoResultCount, "photo")) }
        // `documents.count`, NOT `totalFiles`. Those differ — `totalFiles` is the engine's
        // found count and includes skipped files — and the dashboard's "Files Scanned"
        // tile, the search prompt and the scan button all use `documents.count`. One
        // displayed definition of "how many files", or the same scan reports two numbers
        // on two screens.
        if parts.isEmpty { parts.append(pluralized(documents.count, "file")) }
        return parts.joined(separator: " · ")
    }

    /// Remove every scratch copy this app has materialized (the `scan-<UUID>`
    /// directories under the temp dir). Materialized plaintext is deleted per file
    /// as each scan finishes, so this is a defense-in-depth sweep for anything a
    /// crash/kill left behind; it is safe to call on launch, on backgrounding, and
    /// from `deinit`.
    ///
    /// `nonisolated` so `deinit` (which cannot touch `@MainActor` state) can call
    /// it; it only touches the filesystem by path.
    nonisolated static func purgeScratch() {
        let tmp = FileManager.default.temporaryDirectory
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: nil)) ?? []
        for url in entries where url.lastPathComponent.hasPrefix("scan-") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Remove ONE view model's scratch copies: everything under its own root.
    ///
    /// The per-instance paths (deinit, reset, picking a new folder) used to call the
    /// global sweep above, which deleted every `scan-*` directory, including the
    /// in-flight copy of a scan another view model was running (the photo
    /// dashboard VM, a second window). That file then read as "Could not be read".
    /// The process-wide moments (launch, backgrounding, terminate) still use the
    /// global sweep, and it still covers these roots because they share the
    /// `scan-` prefix.
    nonisolated static func purgeScratch(root: URL) {
        try? FileManager.default.removeItem(at: root)
    }

    /// This view model's own scratch root, `tmp/scan-vm-<UUID>`. Every file it
    /// materializes goes under here, so `purgeScratch(root:)` removes only its
    /// copies. An immutable Sendable `let`, so `deinit` can read it; the scan
    /// tasks copy it into a local before going detached, like `checks`.
    let scratchRoot: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("scan-vm-\(UUID().uuidString)", isDirectory: true)

    /// Delete leftover exported reports (`FerretScan-Report-*`) from the temp dir.
    /// Reports are normally deleted the moment the share sheet closes
    /// (ReportGenerator.cleanup); this is the crash/kill backstop and is called
    /// only at LAUNCH — never on backgrounding, since a share sheet (e.g. AirDrop)
    /// may still be streaming a report when the app backgrounds.
    nonisolated static func purgeLeftoverReports() {
        let tmp = FileManager.default.temporaryDirectory
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: nil)) ?? []
        // Reports live in their own directory now; top-level `FerretScan-Report-*`
        // files are swept too, for leftovers from builds before that move.
        for url in entries where url.lastPathComponent.hasPrefix(ReportGenerator.reportPrefix)
            || url.lastPathComponent == ReportGenerator.reportsDirectoryName {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Authoritative re-mask trigger. A view-level `scenePhase` observer (in
    /// ContentView) only fires for the view that owns it — so revealing a value and
    /// then backgrounding from a *covering* surface (e.g. the All Findings sheet,
    /// which hosts its own NavigationStack) could leave raw values in the store,
    /// unmasked, while the app is suspended AND captured in the app-switcher
    /// snapshot. Observe the app lifecycle directly here so re-masking happens no
    /// matter which view/sheet is on screen. `willResignActive` fires BEFORE the
    /// snapshot (during .inactive), so revealed secrets are gone before iOS
    /// captures the thumbnail — same guarantee the scenePhase handler intended,
    /// now independent of the view hierarchy. Mirrors PhotoScanCache's observer.
    /// Tokens for the lifecycle observers (via the AppLifecycle platform seam),
    /// so they can be cancelled in deinit. Observers are keyed by the returned
    /// token (NOT by `self`), so without this they'd linger after the VM is gone —
    /// harmless (the [weak self] block no-ops) but an unbounded leak for any VM
    /// created more than once (e.g. the per-presentation photo dashboard VM).
    private var lifecycleObservers: [LifecycleToken] = []

    init() {
        // Re-mask on the BROAD privacy set (deactivate, and on macOS also screen
        // lock / screensaver / sleep / memory pressure — docs/macos-design.md
        // §5.1). Masking is safe to over-trigger.
        lifecycleObservers.append(contentsOf: AppLifecycle.observeMaskTriggers { [weak self] in
            self?.maskAllRevealed()
        })
        // Clear the reveal-persist guard ONLY on genuine suspension that has a
        // paired restorer (iOS willResign/memory; macOS deactivate/sleep) — see
        // observeSceneInactive. Kept separate from masking so lock/screensaver/
        // memory-pressure can re-mask WITHOUT wedging sceneActive false for the
        // session (the bug the split fixes).
        lifecycleObservers.append(contentsOf: AppLifecycle.observeSceneInactive { [weak self] in
            self?.sceneActive = false
        })

        // Restore the flag HERE, not only in a view.
        //
        // The clearers above are asymmetric with their restorer: ContentView's
        // `.onChange(of: scenePhase)` was the ONLY thing that set `sceneActive` back
        // to true. A resign-active is always followed by a become-active, so that path
        // recovered — but a MEMORY WARNING is not a scene-phase transition at all. The
        // app stays `.active` throughout, `onChange` never fires, and nothing restored
        // the flag. From that moment every reveal hit the `guard self.sceneActive`
        // in `revealValues` and was silently discarded for the rest of the session:
        // the row spun for the 8s failsafe and reverted to masked.
        //
        // Owning recovery in the VM makes it independent of which view (or tab) is
        // rendered, and pairs each clearer with a restorer on the same layer.
        // Pinned by ios/FerretScanTests/SceneActiveMemoryWarningTests.swift.
        lifecycleObservers.append(contentsOf: AppLifecycle.observeSceneActive { [weak self] in
            // Only the flag: do NOT un-mask anything. Values stay masked until the
            // user explicitly reveals again, which is the privacy contract.
            self?.sceneActive = true
        })
    }

    /// Re-mask every file that currently has revealed raw values. Idempotent and
    /// cheap when nothing is revealed (maskValues is a no-op then).
    func maskAllRevealed() {
        for path in findingsByPath.keys { maskValues(for: path) }
        // Also clear the PHOTO reveal cache. `maskValues` only re-masks the copies in
        // findingsByPath; the raw OCR values a photo reveal produced live inside the
        // PhotoOCRScanner that installed `photoRevealProvider`, which this object has no
        // other handle on. Without this, re-masking left the raw values recoverable for as
        // long as that scanner was alive.
        photoRemaskHandler?()
    }

    /// Installed alongside `photoRevealProvider` so re-masking can reach the scanner's own
    /// cache of revealed values. Set to nil when no photo source is loaded.
    var photoRemaskHandler: (() -> Void)?

    deinit {
        // LifecycleToken.cancel() is thread-safe, so it's fine from a
        // nonisolated deinit.
        lifecycleObservers.forEach { $0.cancel() }
        ScanViewModel.purgeScratch(root: scratchRoot)
    }

    /// The task running the content scan, held so it can be cancelled mid-flight.
    private var scanTask: Task<Void, Never>?

    /// Cancel an in-progress content scan. Idempotent — no-op when not detecting.
    /// Mirrors Android's ScanViewModel.cancel().
    func cancelScan() {
        cancelCount += 1
        scanTask?.cancel()
        scanTask = nil
        isDetecting = false
        detectProgress = 0
        detectDone = 0
        detectTotal = 0
        Telemetry.send(.scanCancelled)
    }

    /// Reset the entire scan session: clear folder, findings, AI overlays, and
    /// derived state so the app returns to the "choose a folder" empty screen.
    /// Mirrors Android's resetScan().
    func resetScan() {
        cancelScan()
        folders = []
        documents = []
        skippedFiles = []
        findingsByPath = [:]
        aiVerdicts = [:]
        aiUnchecked = []
        totalFiles = 0
        skipped = 0
        lastDelta = nil
        errorMessage = nil
        filesFailedToScan = 0
        listingTruncated = false
        unlistedFiles = 0
        scannedWith = nil
        deviceScanOptions = nil
        ScanViewModel.purgeScratch(root: scratchRoot)
    }

    /// Scan configuration, supplied by ScanSettings. Held so re-scans (after
    /// delete, or the reveal round-trip) reuse the same options.
    private(set) var checks: [String] = []
    private(set) var includeHidden: Bool = false
    /// How much to report; see `FindingSensitivity`. Replaces a hide-low Bool.
    var sensitivity: FindingSensitivity = .highOnly

    /// The scan-time filter, as one value. Captured into detached tasks instead of a bare
    /// level, so every site applies the same predicate rather than re-deriving it.
    var policy: FindingPolicy { FindingPolicy(sensitivity: sensitivity) }

    /// Record a newly picked folder and kick off a scan.
    /// - Parameter restored: true when the app re-opened a REMEMBERED folder rather than
    ///   the user picking one. Both enumerate identically, but they must not LOOK the
    ///   same: a restored folder presented its whole file listing on launch, so the tab
    ///   opened on a directory the user had not chosen in this session, above a button
    ///   offering to scan files they never asked about. Tracked here rather than in the
    ///   view because the view cannot tell the two apart after the fact.
    func selectFolder(_ url: URL?, restored: Bool = false) {
        guard let url else { return }
        selectFolders([url], restored: restored)
    }

    /// Record a set of folders and kick off ONE enumeration over all of them. Used by the
    /// device scan and the launch restore, which cover every remembered folder; the
    /// Scan tab and the Mac picker go through `selectFolder`. An empty list is ignored.
    func selectFolders(_ urls: [URL], restored: Bool = false) {
        guard !urls.isEmpty else { return }
        folderWasRestored = restored
        folders = urls
        documents = []
        findingsByPath = [:]
        aiVerdicts = [:]        // results replaced → stale AI overlays must not carry over
        aiUnchecked = []
        // Nothing is scanned yet, and what is loaded from here on is this listing, not
        // the device scan that may have been on screen.
        scannedWith = nil
        deviceScanOptions = nil
        ScanViewModel.purgeScratch(root: scratchRoot)
        errorMessage = nil
        scan()
    }

    /// Enumerate every root and merge the listings into one. Counts add up and
    /// `truncated` is true if any root was cut. A root that could not be read at all
    /// is handled two ways, because one unreadable folder among readable ones must
    /// neither hide the others' results nor pass in silence:
    /// - `fatalError` is set only when EVERY root failed. That is the one case where
    ///   the "Couldn't read that folder" alert, which offers to pick another folder, is
    ///   the truth; with several roots it would also discard the readable ones' results.
    /// - With several roots, the unreadable one is listed in `skippedFiles` with the
    ///   reason, counted in both totals so `unlistedFiles` stays exact, so the
    ///   "N skipped" sheet names the folder and the scan reads as partial.
    ///
    /// Overlapping roots — the same folder twice, or a folder and its own subfolder —
    /// are listed ONCE (RootOverlap). Without this every file in the overlap was listed
    /// twice and every finding in it reported twice. Two layers:
    /// - A root already covered by a root walked cleanly (no fatal error, not truncated)
    ///   is not walked at all. Roots are walked shallowest first so ancestors come first.
    ///   A root covered only by one that failed or was cut is still walked, so nothing
    ///   the user chose goes unlisted because a larger folder could not be read in full.
    /// - Every listed file is keyed by its canonical path, and a file already listed is
    ///   dropped with its count, so the totals stay exact for whatever got past the first.
    ///
    /// `progress`, when given, is kept current with the running counts across all the
    /// roots while the walk runs: the roots already merged plus the one being walked.
    /// The result does not depend on it.
    nonisolated static func findDocuments(in roots: [URL], recursive: Bool,
                                          includeHidden: Bool,
                                          progress: ListingProgressBox? = nil) async -> FindResult {
        var merged = FindResult()
        var unreadableRoots = 0
        var cleanlyWalked: [String] = []
        var seenDocuments = Set<String>()
        var seenSkipped = Set<String>()
        for root in RootOverlap.walkOrder(roots) {
            let canonical = RootOverlap.canonicalPath(root)
            if cleanlyWalked.contains(where: {
                RootOverlap.covers($0, canonical, recursive: recursive, includeHidden: includeHidden)
            }) {
                continue
            }
            // This root's running counts sit on top of the roots merged so far.
            let mergedFiles = merged.totalFiles
            let mergedDocuments = merged.totalFiles - merged.skipped
            let report: (@Sendable (Int, Int) -> Void)?
            if let progress {
                report = { filesSeen, documents in
                    progress.set(ListingProgress(filesSeen: mergedFiles + filesSeen,
                                                 documents: mergedDocuments + documents))
                }
            } else {
                report = nil
            }
            let result = await Task.detached {
                DocumentFinder.find(in: root, recursive: recursive, includeHidden: includeHidden,
                                    onProgress: report)
            }.value
            var repeatedDocuments = 0
            for doc in result.documents {
                let key = RootOverlap.fileKey(doc.path, root: root, canonicalRoot: canonical)
                if seenDocuments.insert(key).inserted {
                    merged.documents.append(doc)
                } else {
                    repeatedDocuments += 1
                }
            }
            var repeatedSkipped = 0
            for file in result.skippedFiles {
                let key = RootOverlap.fileKey(file.path, root: root, canonicalRoot: canonical)
                if seenSkipped.insert(key).inserted {
                    merged.skippedFiles.append(file)
                } else {
                    repeatedSkipped += 1
                }
            }
            // A repeated file was counted in this root's totals too; take it back out.
            merged.totalFiles += max(0, result.totalFiles - repeatedDocuments - repeatedSkipped)
            merged.skipped += max(0, result.skipped - repeatedSkipped)
            merged.truncated = merged.truncated || result.truncated
            if result.fatalError == nil && !result.truncated {
                cleanlyWalked.append(canonical)
            }
            guard let error = result.fatalError else { continue }
            unreadableRoots += 1
            if merged.fatalError == nil { merged.fatalError = error }
            if roots.count > 1 {
                merged.skippedFiles.append(SkippedFile(
                    path: root.path, name: root.lastPathComponent, ext: "", size: 0, sizeHuman: "",
                    reason: "Couldn’t read this folder — it may have moved, or its access was "
                          + "revoked. Pick it again in Scan My Device setup."))
                merged.totalFiles += 1
                merged.skipped += 1
            }
        }
        if unreadableRoots < roots.count { merged.fatalError = nil }
        return merged
    }

    /// Apply the latest settings before a scan.
    func applySettings(recursive: Bool, includeHidden: Bool, checks: [String],
                       sensitivity: FindingSensitivity, allDetectorsDisabled: Bool = false) {
        self.recursive = recursive
        self.includeHidden = includeHidden
        self.checks = checks
        self.sensitivity = sensitivity
        self.allDetectorsDisabled = allDetectorsDisabled
    }

    /// Set by `applySettings` from ScanSettings. `checks == []` is ambiguous
    /// (means both "all enabled" and "all disabled", and the engine runs all on
    /// empty), so the scan flow reads this flag to refuse a scan when the user has
    /// turned every detector off — otherwise the scan would silently run ALL
    /// detectors and report a misleading verdict.
    private(set) var allDetectorsDisabled: Bool = false

    /// Set true when a scan is refused because every detector is disabled. Distinct
    /// from `errorMessage` (which is the folder-READ-failure channel, shown in a
    /// "Couldn't read that folder" alert with folder-picker buttons — the wrong
    /// framing for a settings problem). Drives its own alert that points the user to
    /// Settings.
    @Published var showDetectorsDisabledAlert = false

    /// Guard: refuse to scan when every detector is disabled, surfacing a clear
    /// message instead of silently scanning with all of them. Returns true when it
    /// is safe to proceed. Mirrors Android's guardDetectorsEnabled().
    ///
    /// `detection` is what the scan is about to run with (`scanContents()`).
    @discardableResult
    private func guardDetectorsEnabled(_ detection: DetectionOptions) -> Bool {
        if detection.allDetectorsDisabled {
            showDetectorsDisabledAlert = true
            return false
        }
        return true
    }

    /// How often the listing's running counts are published, in nanoseconds: often
    /// enough to look live, seldom enough that a screen observing this object redraws
    /// a few times a second rather than once per file.
    static let listingProgressInterval: UInt64 = 100_000_000

    /// Publish a reading of the listing in flight. Only ever upward: with overlapping
    /// folders a file listed twice is taken back out when its folder ends, and a count
    /// that steps down mid-walk reads as files going missing. The listing's own totals
    /// replace the running counts when it ends.
    private func noteListingProgress(_ reading: ListingProgress) {
        guard isScanning, reading.filesSeen > listingProgress.filesSeen else { return }
        listingProgress = reading
    }

    /// Re-run the finder over the current folder. When `thenScanContents` is
    /// true, a content scan is started once the find completes (used after a
    /// settings change so the whole pipeline reflects the new options).
    func scan(thenScanContents: Bool = false) {
        guard !folders.isEmpty else { return }
        // Photo results have no folder to re-find. `folder` is a synthetic "/Photos" URL
        // invented so the results header had something to name, so enumerating it returns
        // nothing, empties `documents`, and can raise "Couldn't read that folder" — losing
        // the photo findings the user just produced. Reachable in one tap from Home's
        // Settings dismiss and the Scan tab's "Refresh file list".
        guard !isPhotoOnlyResults else { return }
        // A device scan's results are not listed again in part. The listing replaces
        // the rows: the photo rows would leave the list while their findings stayed in
        // the totals, and the places that scan could not read would stop being named,
        // so a partial result would read as a whole one. Only a device scan replaces
        // them, and it starts from `selectFolders`, which lets go of them first.
        guard deviceScanOptions == nil else { return }
        // Re-entrancy guard: ignore a new find while one is already running, so
        // overlapping passes can't interleave writes to documents/counts.
        guard !isScanning else { return }
        isScanning = true
        errorMessage = nil
        listingProgress = ListingProgress()

        let previousPaths = Set(documents.map(\.path))
        let recursive = self.recursive
        let includeHidden = self.includeHidden
        let roots = folders
        Task {
            // Security-scoped access must bracket every read of every root.
            let scoped = roots.map { $0.startAccessingSecurityScopedResource() }
            defer {
                for (root, started) in zip(roots, scoped) where started {
                    root.stopAccessingSecurityScopedResource()
                }
            }

            // The walk returns nothing until it has seen every file. Publish its
            // running counts meanwhile, so a long walk shows a number that moves.
            let running = ListingProgressBox()
            let ticker = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: ScanViewModel.listingProgressInterval)
                    // Checked again after the sleep, with no suspension before the
                    // write: once the walk has ended, a late tick writes nothing.
                    guard !Task.isCancelled else { return }
                    self.noteListingProgress(running.get())
                }
            }

            let result = await Self.findDocuments(in: roots, recursive: recursive,
                                                  includeHidden: includeHidden,
                                                  progress: running)
            ticker.cancel()

            // The listing's own totals, which the running counts were heading for.
            self.listingProgress = ListingProgress(filesSeen: result.totalFiles,
                                                   documents: result.totalFiles - result.skipped)
            self.documents = result.documents.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self.skippedFiles = result.skippedFiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self.totalFiles = result.totalFiles
            self.skipped = result.skipped
            self.listingTruncated = result.truncated
            self.unlistedFiles = result.unlistedFiles
            self.errorMessage = result.fatalError
            self.isScanning = false

            // Compute delta for the banner (skip on first scan).
            if !previousPaths.isEmpty {
                let currentPaths = Set(self.documents.map(\.path))
                let newCount = currentPaths.subtracting(previousPaths).count
                let removedCount = previousPaths.subtracting(currentPaths).count
                if newCount > 0 || removedCount > 0 {
                    self.lastDelta = (new: newCount, removed: removedCount)
                }
            }

            // Chain a content scan when asked, or for the auto-scan preview hook.
            if (thenScanContents || LaunchOptions.autoScan) && !self.documents.isEmpty {
                self.scanContents()
            }
        }
    }

    /// Run the detection engine over every found document, populating
    /// `findingsByPath`. Runs off the main actor so the UI stays responsive.
    func scanContents() {
        guard !folders.isEmpty, !documents.isEmpty else { return }
        // Nothing on disk to scan (a photos-only result set): the engine has no work, and
        // running the pipeline would only clear findingsByPath. Leave the results alone.
        guard !isPhotoOnlyResults else { return }
        // What this pass runs with: the applied settings, except over results that keep
        // their own.
        //
        // Photo rows stay as they are (below), because this pass reads files and no
        // photos. So the files beside them are scanned with what those photos were
        // scanned with, whatever was applied since. A changed setting used to leave one
        // result at two report levels here, under one "Scanned with" line that was wrong
        // about half of it. A device scan's results keep its settings for the same
        // reason even when it found no photo: Home goes on describing them as that scan
        // (`deviceScanOptions`). The device scan applies a changed setting to everything.
        let keepsItsSettings = deviceScanOptions != nil
            || findingsByPath.keys.contains { $0.hasPrefix("photo:") }
        let detection = keepsItsSettings ? (scannedWith ?? appliedDetection) : appliedDetection
        // Refuse to scan when every detector is disabled — otherwise the engine
        // reads the empty checks list as "run all" and reports a misleading verdict.
        guard guardDetectorsEnabled(detection) else { return }
        // Re-entrancy guard: a second content scan while one is running would
        // reset findingsByPath/progress and interleave writes with the first.
        guard !isDetecting else { return }
        isDetecting = true
        detectProgress = 0
        // The scan runs from here, and the results it leaves were scanned with this.
        // The applied settings follow, so the clean headline and a reveal (which read
        // them) describe the same pass as the line that reads `scannedWith`.
        // (`self.`: this function declares a local `checks` further down.)
        self.checks = detection.checks
        self.allDetectorsDisabled = detection.allDetectorsDisabled
        self.sensitivity = detection.sensitivity
        self.scannedWith = detection
        // Photo rows are NOT scannable: `photo:<hash>` is a content-derived key, not a file.
        // Feeding them to the engine made scanMaterializedStrict fail, and the fallback
        // returned a 0-finding row carrying a read error — so every re-scan entry point
        // (Settings dismiss, the results-bar Rescan, a Home settings change) silently
        // replaced real camera-roll findings with error rows, and ScanCompletion then
        // recorded the emptied set to Insights.
        //
        // Captured BEFORE the wipe below. Reading it after produced an always-empty set,
        // i.e. a fix that changed nothing — which is what the regression test caught.
        let preservedPhotos = findingsByPath.filter { $0.key.hasPrefix("photo:") }
        findingsByPath = preservedPhotos
        filesFailedToScan = 0
        // Results are being replaced — drop any AI overlays from the previous scan
        // so a stale verdict can't re-key onto a new finding that happens to share a
        // Finding.id (ordinal|validator|type|line|masked — confidence/value excluded).
        aiVerdicts = [:]
        aiUnchecked = []

        let paths = documents.map(\.path).filter { !$0.hasPrefix("photo:") }
        let checks = self.checks
        let scratchRoot = self.scratchRoot
        let policy = self.policy
        let total = paths.count
        detectDone = 0
        detectTotal = total
        let scanStart = Date()
        let docExts = documents.map(\.ext)   // for coarse file-type presence telemetry
        let roots = folders
        scanTask = Task {
            // Every root's scope, for the whole pass: files are read by absolute path.
            let scoped = roots.map { $0.startAccessingSecurityScopedResource() }
            defer {
                for (root, started) in zip(roots, scoped) where started {
                    root.stopAccessingSecurityScopedResource()
                }
            }

            var collected: [String: FileFindings] = preservedPhotos
            var done = 0
            // Scan one file at a time: materialize (download) the file to a local
            // copy first — File Provider / iCloud items may be placeholders whose
            // raw bytes are incomplete — scan the copy, then delete the copy before
            // the next file (scanMaterialized's `defer { m.cleanup() }`). Peak
            // on-disk plaintext stays ~one file even for a large folder. Results are
            // keyed by the ORIGINAL path so the UI lookup still matches.
            var unreadable: [SkippedFile] = []
            for path in paths {
                // Cooperative cancellation: exit the loop when the task is cancelled
                // (user tapped Cancel). Partial results stay visible.
                if Task.isCancelled { break }
                let outcome: ScanOutcome = await Task.detached {
                    scanMaterializedStrict(path: path, checks: checks, scratchRoot: scratchRoot)
                }.value
                switch outcome {
                case .scanned(let r0):
                    // relabelled(), not a memberwise rebuild: the rebuild here dropped
                    // incompleteReason and notExamined, so the partial-scan reason never
                    // reached the file detail even though the facade forwarded it.
                    let r = r0.relabelled(path: path, name: path.displaySafeFileName)
                    collected[path] = policy.apply(to: r)
                case .unreadable:
                    // FAIL LOUD: a file we could not read/scan must NOT be silently
                    // dropped (which would count it as clean). Record it as skipped
                    // so it surfaces in the Skipped list + the partial-results state.
                    let ext = "." + (path as NSString).pathExtension
                    unreadable.append(SkippedFile(
                        path: path, name: path.displaySafeFileName,
                        ext: ext, size: 0, sizeHuman: "", reason: "Could not be read"))
                }
                done += 1
                self.detectDone = done
                self.detectProgress = total > 0 ? Double(done) / Double(total) : 1
                self.findingsByPath = collected
            }
            // Fail loud: surface files that couldn't be read as skipped + a partial-
            // results count, so a scan failure is never mistaken for a clean file.
            if !unreadable.isEmpty {
                let existing = Set(self.skippedFiles.map(\.path))
                self.skippedFiles = (self.skippedFiles + unreadable.filter { !existing.contains($0.path) })
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }
            self.filesFailedToScan = unreadable.count
            self.isDetecting = false
            self.scanTask = nil
            // If the task was cancelled, skip telemetry (partial results).
            guard !Task.isCancelled else { return }
            // Anonymous, bucketed counts only (no names/paths/values — the
            // Telemetry API cannot carry strings).
            var params: [Telemetry.Param] = [
                .count(.files, total),
                .count(.findings, self.totalFindings),
                .count(.high, self.totalHigh),
                .count(.medium, self.totalMedium),
                .count(.low, self.totalLow),
                .flag(.hadFindings, self.totalFindings > 0),
                .flag(.firstScan, Telemetry.markFirstScanIfNeeded()),
                .choice(.scanDuration(.init(seconds: Date().timeIntervalSince(scanStart)))),
                .choice(.topBand(Telemetry.topBand(high: self.totalHigh,
                                                    medium: self.totalMedium,
                                                    low: self.totalLow))),
            ]
            params.append(contentsOf: Telemetry.fileCategoryFlags(exts: docExts))
            // Breadth of detection — HOW MANY distinct validators fired, never
            // WHICH (naming them per-scan, bound to the install id, would leak the
            // set of sensitive-data categories the device holds). Sensitive tier.
            params.append(.count(.distinctValidatorTypes,
                                 Telemetry.distinctValidatorCount(in: collected.values)))
            Telemetry.send(.folderScanCompleted, params)
            if collected.values.contains(where: { !$0.error.isEmpty }) {
                Telemetry.send(.scanError)
            }
        }
    }

    /// Re-scan a single file with raw values revealed (fetched on demand only).
    /// Re-materializes just this one file, scans it with `showMatch`, and deletes
    /// the copy immediately after (`scanMaterialized`'s `defer { m.cleanup() }`),
    /// so revealed content is never left on disk — matching the per-file scan path.
    /// Supplies revealed findings for a `photo:` path, when something can.
    ///
    /// Photos and files reveal by completely different mechanisms — a file is
    /// re-materialized from disk, a photo is re-scanned from OCR text held in memory by
    /// the PhotoOCRScanner — and only that scanner can do the second one. Rather than
    /// teach this view model about photos (it has no scanner, and shouldn't own one), the
    /// capability is injected by whoever has both: the device scan on Home.
    ///
    /// nil means "no photo reveal available here", which is the correct state for the
    /// plain folder-scan tab. The UI asks `canRevealPhotos` and keeps such rows masked
    /// rather than offering an eye that would do nothing.
    var photoRevealProvider: ((String) async -> [Finding]?)?

    /// Whether photo findings in this result set can be unmasked.
    var canRevealPhotos: Bool { photoRevealProvider != nil }

    /// Supplies the picture behind a `photo:` row, when something still holds it.
    ///
    /// After a device scan the results name a photo "Photo 9 · date" and showed no
    /// picture, so there was no telling which photo a finding was in (found on a real
    /// iPhone). A library photo has no name; the picture is what identifies it. The
    /// scanner that produced the row keeps the picture for as long as its results are
    /// loaded, so it is injected the way `photoRevealProvider` is, by the same owners.
    ///
    /// An array because a photo row is keyed by its text: two photos holding the same
    /// text share one row, and the row is about both. nil, or an empty answer, means no
    /// picture is available (a folder scan, or results whose scanner is gone).
    var photoPictureProvider: ((String) -> [PlatformImage])?

    /// The pictures behind the row at `path`. Empty for anything that is not a photo
    /// row, without asking the provider.
    func photoPictures(for path: String) -> [PlatformImage] {
        guard path.hasPrefix("photo:") else { return [] }
        return photoPictureProvider?(path) ?? []
    }

    func revealValues(for path: String) {
        // Photo findings never had a revealable route in the results list — the view
        // hard-refused a `photo:` path and told the user to "open this photo from the
        // photo scan", which a device scan gives them no way to do. With a provider
        // present they now unmask in place, so ONE results list covers both sources.
        if path.hasPrefix("photo:"), let provider = photoRevealProvider {
            Task {
                guard let revealed = await provider(path) else { return }
                guard self.sceneActive else { return }   // same late-reveal rule as files
                guard let current = self.findingsByPath[path] else { return }
                // withFindings, not a hand-rebuild: this site carried incompleteReason but
                // dropped notExamined, so revealing a photo erased its coverage disclosure.
                self.findingsByPath[path] = current.withFindings(revealed)
            }
            return
        }
        guard !folders.isEmpty else { return }
        Telemetry.send(.revealUsed)   // event only — never what was revealed
        let checks = self.checks
        let scratchRoot = self.scratchRoot
        let policy = self.policy
        let roots = folders
        Task {
            let scoped = roots.map { $0.startAccessingSecurityScopedResource() }
            defer {
                for (root, started) in zip(roots, scoped) where started {
                    root.stopAccessingSecurityScopedResource()
                }
            }
            let scanned = await Task.detached {
                scanMaterialized(path: path, checks: checks, showMatch: true,
                                 scratchRoot: scratchRoot)
            }.value
            // If the app left the foreground while this reveal was in flight, the
            // scenePhase handler already ran its mask over the (then-still-masked)
            // findings — so DON'T persist the raw values now, or a revealed secret
            // would sit in memory while suspended, unmasked until the next mask pass.
            guard self.sceneActive else { return }
            if let r0 = scanned {
                // Key by the original path (scan ran on a local copy).
                // Same fix as the scan path: a reveal must not strip the coverage
                // caveat off a file that has one.
                let r = r0.relabelled(path: path, name: r0.name)
                self.findingsByPath[path] = policy.apply(to: r)
            }
        }
    }

    /// Run the on-device AI second opinion over a file's findings. Requires the
    /// file to be REVEALED (the verifier needs raw values, which live in memory
    /// only). Findings are judged as a batch for speed + cross-finding precision;
    /// results are stored as confidence-adjusting overlays (up or down) keyed per
    /// finding. No-op if AI isn't available. `matchText` never leaves the device
    /// (SystemLanguageModel). Verdicts already produced this session for the
    /// identical content are served from the CachingVerifier's content-keyed cache
    /// (never stale — changed content ⇒ changed key); a Re-check (live verdicts
    /// present) forces the model to genuinely re-run.
    /// - Parameter retryOnly: when true, re-run ONLY the findings that came back
    ///   unchecked last time (the "tap to retry" affordance) — the already-judged
    ///   ones are reused from cache, so a residual gap is closed without
    ///   re-judging the whole file.
    /// - Parameter onlyFindingIDs: when non-nil, judge ONLY these findings (by
    ///   qualifiedID) rather than every revealed finding in the file. Revealing one
    ///   finding materializes the whole file (all matchText populated), so without
    ///   this the AI would opine on entries the user never revealed; the reveal
    ///   surfaces pass the set of entries the user actually revealed so the AI's
    ///   scope matches what's on screen (reveal-first, literally).
    func verifyWithAI(for path: String, retryOnly: Bool = false,
                      onlyFindingIDs: Set<String>? = nil) async {
        guard let verifier = AIVerifier.make(), let file = findingsByPath[path] else { return }
        var anyExisting = false
        let allInputs: [FindingInput] = file.findings.compactMap { f in
            guard !f.matchText.isEmpty else { return nil }   // only revealed values
            let key = aiKey(path: path, finding: f)
            // Scope to the explicitly-revealed entries when a set is provided.
            if let onlyFindingIDs, !onlyFindingIDs.contains(key) { return nil }
            if aiVerdicts[key] != nil { anyExisting = true }
            return FindingInput(id: key, type: f.type,
                                detectorDescription: CheckInfo.detectorDescription(validator: f.validator, type: f.type),
                                rawValue: f.matchText, engineVerdict: f.verdictLabel,
                                engineRationale: f.rationale,
                                contextBefore: f.contextBefore, contextAfter: f.contextAfter,
                                engineConfidence: f.confidence)
        }
        // Retry pass sends only the previously-unchecked findings (force:false so
        // the successes stay cached); a full pass sends everything, forcing a true
        // re-run only when verdicts already exist (an explicit "Re-check").
        let inputs = retryOnly ? allInputs.filter { aiUnchecked.contains($0.id) } : allInputs
        guard !inputs.isEmpty else { return }
        let force = retryOnly ? false : anyExisting

        isVerifyingAI = true
        aiProgress = (0, inputs.count)
        defer { isVerifyingAI = false; aiProgress = (0, 0) }

        let total = inputs.count
        // Weak in BOTH closures. With only the inner one weak, this outer closure still
        // captured `self` strongly, so the verifier held the view model for as long as
        // it held the callback and the inner `weak` protected nothing.
        let verdicts = await verifier.verify(inputs, force: force, onProgress: { [weak self] done in
            // Streamed off the verifier's task group — hop to the main actor to
            // update the published progress the banner reads. Clamp to the total.
            Task { @MainActor [weak self] in self?.aiProgress = (min(done, total), total) }
        })
        for (id, v) in verdicts { aiVerdicts[id] = v }
        // A sent finding with no returned verdict is "unchecked" (model failed/
        // abstained after retry). Recompute the unchecked set for the ids we sent.
        for input in inputs {
            if verdicts[input.id] == nil { aiUnchecked.insert(input.id) }
            else { aiUnchecked.remove(input.id) }
        }
        // Directional impact (aggregate, sensitive-tier counts only): is the AI
        // mostly suppressing false positives (down-rank) or catching under-scored
        // risk (up-rank)? Never per-finding, never combined with type/band.
        var up = 0, down = 0, unchanged = 0
        for v in verdicts.values {
            if v.didUpRank { up += 1 }
            else if v.didDownRank { down += 1 }
            else { unchanged += 1 }
        }
        Telemetry.send(.aiSecondOpinionUsed, [
            .count(.findings, inputs.count),
            .count(.aiUpRanked, up),
            .count(.aiDownRanked, down),
            .count(.aiUnchanged, unchanged),
        ])
        syncEffectiveToInsights()
    }

    /// Count of findings in a file the AI actually returned a verdict for, and
    /// how many were sent (revealed) — drives the "checked N of M" banner.
    /// - Parameter onlyFindingIDs: when non-nil, count ONLY these findings (the
    ///   entries the user revealed), so the banner's total matches the AI's scope.
    func aiCoverage(for path: String, onlyFindingIDs: Set<String>? = nil) -> (checked: Int, total: Int) {
        guard let file = findingsByPath[path] else { return (0, 0) }
        var total = 0, checked = 0
        for f in file.findings where !f.matchText.isEmpty {
            let key = aiKey(path: path, finding: f)
            if let onlyFindingIDs, !onlyFindingIDs.contains(key) { continue }
            total += 1
            if aiVerdicts[key] != nil { checked += 1 }
        }
        return (checked, total)
    }

    /// True when a file was AI-checked but at least one revealed finding came back
    /// unchecked — the banner + retry should show.
    func aiHasUnchecked(for path: String) -> Bool {
        let c = aiCoverage(for: path)
        return c.total > 0 && c.checked < c.total && hasAIVerdicts(for: path)
    }

    /// Whether a specific finding was sent to the AI but got no verdict.
    func aiIsUnchecked(_ finding: Finding, inFileAt path: String) -> Bool {
        aiUnchecked.contains(aiKey(path: path, finding: finding))
    }

    /// Push the WHOLE scan's effective (AI-adjusted) H/M/L into its Insights record
    /// so history reflects the same numbers as the dashboard. Aggregates every file
    /// (the folder's Insights record is an aggregate), so checking/undoing AI on one
    /// file never drops the other files' findings from current exposure. No-op
    /// without a store (e.g. the photo dashboard VM, whose Insights row is handled
    /// separately in PhotoScanView).
    func syncEffectiveToInsights() {
        // The same location key the scan was recorded under (ScanCompletion), or the
        // adjustment would look for a record that was never written.
        guard let store = insightsStore, let location = recordLocationPath else { return }
        let b = effectiveBreakdown()
        store.applyEffectiveConfidence(folderPath: location, high: b.high,
                                       medium: b.medium, low: b.low, bandBySignatureKey: b.bands)
    }

    /// Drop this file's in-memory AI verdicts WITHOUT reverting Insights — used on
    /// re-mask/leave for memory hygiene. The persisted effective confidence in the
    /// Insights record stays (the scan was AI-checked; that's history). Only an
    /// explicit Undo reverts Insights.
    private func dropAIVerdicts(for path: String) {
        let prefix = "\(path)#"
        for key in aiVerdicts.keys where key.hasPrefix(prefix) { aiVerdicts[key] = nil }
        aiUnchecked = aiUnchecked.filter { !$0.hasPrefix(prefix) }
    }

    /// Per-scan **Undo AI**: revert every finding in this file to the engine's
    /// confidence, in the dashboard AND Insights (user-initiated).
    func clearAIVerdicts(for path: String) {
        dropAIVerdicts(for: path)
        syncEffectiveToInsights()   // now engine-only for this file → reverts Insights
    }

    /// Per-finding **Undo**: revert one row to the engine's confidence, in the
    /// dashboard and Insights.
    func clearAIVerdict(for finding: Finding, inFileAt path: String) {
        aiVerdicts[aiKey(path: path, finding: finding)] = nil
        syncEffectiveToInsights()
    }

    /// Whether any finding in this file currently has an AI verdict (drives the
    /// per-scan "Undo AI" affordance).
    func hasAIVerdicts(for path: String) -> Bool {
        let prefix = "\(path)#"
        return aiVerdicts.keys.contains { $0.hasPrefix(prefix) }
    }

    /// Re-mask a revealed file: drop its raw `matchText` back out of the shared
    /// store so a revealed secret is not retained in memory after the user hides it
    /// or leaves the detail screen. The masked shape is preserved from the existing
    /// finding, so the row still renders. Also drops any AI second opinions (they
    /// were derived from the now-hidden raw values). No-op if nothing is revealed.
    func maskValues(for path: String) {
        dropAIVerdicts(for: path)   // memory hygiene only; Insights record stays
        guard let current = findingsByPath[path],
              current.findings.contains(where: { !$0.matchText.isEmpty }) else { return }
        let remasked = current.findings.map { f in
            // Everything but the raw value and its context is kept. `embeddedPart`
            // names a file inside this one, not a value: dropping it here would make
            // a row stop saying which picture it is from once the user hid it.
            Finding(type: f.type, validator: f.validator, confidence: f.confidence,
                    confidenceScore: f.confidenceScore, line: f.line, masked: f.masked,
                    matchText: "", rationale: f.rationale, verdict: f.verdict,
                    ordinal: f.ordinal, embeddedPart: f.embeddedPart)
        }
        // `withFindings` rather than a hand-rolled rebuild: this site used to drop both
        // incompleteReason and notExamined, and re-masking runs on the most common exits
        // (hide, disappear, backgrounding, maskAllRevealed) — so a file's coverage cause was
        // destroyed just by leaving its detail screen, and stayed gone until the next scan.
        findingsByPath[path] = current.withFindings(remasked)
    }

    /// Load results from a non-folder scan (e.g. Photo OCR) so the dashboard and
    /// Insights treat them like any other scan. `sourceName` labels the scan
    /// (e.g. "Photos") in place of a folder name. `totalScanned` is the number of
    /// sources actually read (e.g. photos with readable text) — pass it so the
    /// dashboard's "Files Scanned" and "Clean Files" counts are correct; if fewer
    /// results than that were passed, the remainder are treated as clean.
    /// Merge non-folder results into what is already loaded, instead of replacing it.
    ///
    /// The device scan reads two sources — granted folders and the photo library — and
    /// the user asked one question, so they get one answer. `loadExternalResults`
    /// REPLACES state (correct for "Scan Photos", which is its own scan), so a combined
    /// pass needs this.
    ///
    /// Deliberately additive and idempotent per path: re-merging the same source
    /// overwrites its own entries rather than double-counting, because `findingsByPath`
    /// is keyed by path and photo paths are content-derived (`photo:<hash>`) — the same
    /// image scanned twice lands on the same key.
    /// `cleanNames` names the sources that were read and found clean. Without them the
    /// padding rows were anonymous ("Clean photos", repeated), which told the user nothing
    /// about WHICH photos were cleared — the one thing that makes a clean result
    /// trustworthy rather than a shrug.
    ///
    /// `options` is what the external scanner ran with. The device scan reads its
    /// settings once, when it starts, and gives both halves the same ones, so what the
    /// photo rows were scanned with is also what the file rows beside them were.
    func appendExternalResults(sourceName: String, results: [FileFindings],
                               totalScanned: Int? = nil, cleanNames: [String] = [],
                               scannedWith options: DetectionOptions? = nil) {
        // Merged results are a MIX of sources; the level still has to describe what the
        // clean claim may say, so record the external scanner's level here too.
        if let options { sensitivity = options.sensitivity }
        // `!isPhotoOnlyResults` matters as much as `hasFolder`. After a photos-only device
        // scan, `folder` is the synthetic "/Photos" — so `hasFolder` is true and a SECOND
        // photos-only scan took the merge path and merged the library into its own stale
        // results: findings from photos since deleted survived, and the clean-padding rows
        // accumulated, inflating "files scanned" on every re-run. There is no folder result
        // to preserve in that state, so a fresh photo scan replaces rather than merges.
        guard hasFolder, !isPhotoOnlyResults else {
            // Nothing to merge WITH — this is just a plain external load, and reusing it
            // keeps the padding logic in one place.
            loadExternalResults(sourceName: sourceName, results: results,
                                totalScanned: totalScanned, cleanNames: cleanNames,
                                scannedWith: options)
            return
        }
        // Drop the PREVIOUS photo rows first. A photo scan re-reads the library wholesale,
        // so its results supersede the last photo scan's — while the FOLDER rows beside them
        // must survive, which is the whole point of merging rather than loading.
        //
        // Without this, re-running a device scan accumulated clean-padding rows
        // (`photo:clean:<n>`, keyed by INDEX rather than content) so "files scanned" grew on
        // every run, and findings for photos since deleted stayed forever. The findings rows
        // are content-keyed so they deduped by luck; the padding rows did not, which is why
        // asserting only on `totalFindings` never caught this.
        var docs = documents.filter { !$0.path.hasPrefix("photo:") }
        var byPath = findingsByPath.filter { !$0.key.hasPrefix("photo:") }
        for r in results {
            if byPath[r.path] == nil {
                docs.append(FoundDocument(path: r.path, name: r.name, ext: "", size: 0, sizeHuman: ""))
            }
            byPath[r.path] = r
        }
        // Same padding rationale as loadExternalResults: sources that were read and
        // found nothing must still be counted, or "scanned" under-reports and the
        // clean tier loses the photos it legitimately cleared.
        let scanned = max(totalScanned ?? results.count, results.count)
        if scanned > results.count {
            let existing = docs.filter { $0.path.hasPrefix("photo:clean:") }.count
            for i in existing..<(existing + scanned - results.count) {
                // `photo:clean:` so these rows get the photo icon and the reveal gating
                // that every other photo row gets, rather than looking like documents.
                let path = "photo:clean:\(i)"
                guard byPath[path] == nil else { continue }
                // The real label when we have one. cleanNames is ordered as the scan read
                // them, so index i lines up; the fallback only fires if a caller does not
                // supply names.
                let name = i < cleanNames.count ? cleanNames[i] : "Clean \(sourceName.lowercased())"
                docs.append(FoundDocument(path: path, name: name, ext: "", size: 0, sizeHuman: ""))
                byPath[path] = FileFindings(path: path, name: name,
                                            incomplete: false, error: "", findings: [])
            }
        }
        documents = docs
        findingsByPath = byPath
        totalFiles = docs.count
        // What the rows on screen were scanned with. A caller that names nothing leaves
        // what the file rows were scanned with, or failing that the applied settings,
        // the same assumption the level above makes.
        scannedWith = options ?? scannedWith ?? appliedDetection
    }

    /// - Parameter options: what the EXTERNAL scanner ran with: its detectors and its
    ///   level.
    ///
    ///   The level is required because the results bar and the file detail decide what a
    ///   zero-findings result may claim from it (`resultsSensitivity`). This path never
    ///   set it, so after a photo scan the claim described whatever level the last FOLDER
    ///   scan used — wrong in either direction if the user changed the setting in between.
    ///   The "Scanned with" line had the same fault with the detectors, and reads
    ///   `scannedWith`, which is set here. A caller that names nothing is taken to have
    ///   scanned with the applied settings.
    func loadExternalResults(sourceName: String, results: [FileFindings],
                            totalScanned: Int? = nil, cleanNames: [String] = [],
                            scannedWith options: DetectionOptions? = nil) {
        if let options { sensitivity = options.sensitivity }
        // These results replace whatever was loaded, a device scan's included. The
        // device scan loads its photos through here when it read no folder, and says
        // the results are its own afterwards (`noteDeviceScanFinished`).
        scannedWith = options ?? appliedDetection
        deviceScanOptions = nil
        folder = URL(fileURLWithPath: "/\(sourceName)")   // synthetic label only
        // The user just scanned something deliberately, so the remembered-folder offer is
        // no longer what this tab should be showing.
        folderWasRestored = false
        var docs = results.map {
            FoundDocument(path: $0.path, name: $0.name, ext: "", size: 0, sizeHuman: "")
        }
        var byPath: [String: FileFindings] = [:]
        for r in results { byPath[r.path] = r }
        // Pad with genuinely-clean placeholders so documents.count == totalScanned and
        // the dashboard's "N scanned / N clean" counts reflect every photo read, not
        // just the ones with findings. (They are clean by construction — no findings,
        // no error, not incomplete — so filesVerifiedClean counts them correctly.)
        let scanned = max(totalScanned ?? results.count, results.count)
        if scanned > results.count {
            for i in 0..<(scanned - results.count) {
                let path = "photo:clean:\(i)"
                let name = i < cleanNames.count ? cleanNames[i] : "Clean photo"
                docs.append(FoundDocument(path: path, name: name, ext: "", size: 0, sizeHuman: ""))
                byPath[path] = FileFindings(path: path, name: name, incomplete: false,
                                            error: "", findings: [])
            }
        }
        documents = docs
        skippedFiles = []
        totalFiles = scanned
        skipped = 0
        findingsByPath = byPath
        aiVerdicts = [:]        // fresh external results → no carry-over AI overlays
        aiUnchecked = []
        // These describe the folder listing that these results REPLACE. Left over, a
        // truncated or partly-failed folder scan would mark a complete photo-only result
        // as partial, which is the one thing the partial markers must never do.
        filesFailedToScan = 0
        listingTruncated = false
        unlistedFiles = 0
    }
}
