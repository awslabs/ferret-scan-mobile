// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftUI

/// Drives the folder scan + delete flow and publishes state to the UI.
@MainActor
final class ScanViewModel: ObservableObject {
    @Published var folder: URL?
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
    /// Files that could not be read/scanned this pass (materialize or decode
    /// failure). Non-zero ⇒ the scan results are PARTIAL — surfaced so a scan
    /// failure is never silently counted as a clean file. Reset each content scan.
    @Published var filesFailedToScan: Int = 0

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
    var folderName: String { folder?.lastPathComponent.displaySafe ?? "No folder selected" }
    var hasFolder: Bool { folder != nil }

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

    /// Delete leftover exported reports (`FerretScan-Report-*`) from the temp dir.
    /// Reports are normally deleted the moment the share sheet closes
    /// (ReportGenerator.cleanup); this is the crash/kill backstop and is called
    /// only at LAUNCH — never on backgrounding, since a share sheet (e.g. AirDrop)
    /// may still be streaming a report when the app backgrounds.
    nonisolated static func purgeLeftoverReports() {
        let tmp = FileManager.default.temporaryDirectory
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: nil)) ?? []
        for url in entries where url.lastPathComponent.hasPrefix(ReportGenerator.reportPrefix) {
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
    }

    deinit {
        // LifecycleToken.cancel() is thread-safe, so it's fine from a
        // nonisolated deinit.
        lifecycleObservers.forEach { $0.cancel() }
        ScanViewModel.purgeScratch()
    }

    /// The task running the content scan, held so it can be cancelled mid-flight.
    private var scanTask: Task<Void, Never>?

    /// Cancel an in-progress content scan. Idempotent — no-op when not detecting.
    /// Mirrors Android's ScanViewModel.cancel().
    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        isDetecting = false
        detectProgress = 0
        Telemetry.send(.scanCancelled)
    }

    /// Reset the entire scan session: clear folder, findings, AI overlays, and
    /// derived state so the app returns to the "choose a folder" empty screen.
    /// Mirrors Android's resetScan().
    func resetScan() {
        cancelScan()
        folder = nil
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
        ScanViewModel.purgeScratch()
    }

    /// Scan configuration, supplied by ScanSettings. Held so re-scans (after
    /// delete, or the reveal round-trip) reuse the same options.
    private(set) var checks: [String] = []
    private(set) var includeHidden: Bool = false
    var hideLowConfidence: Bool = false

    /// Record a newly picked folder and kick off a scan.
    func selectFolder(_ url: URL?) {
        guard let url else { return }
        folder = url
        documents = []
        findingsByPath = [:]
        aiVerdicts = [:]        // results replaced → stale AI overlays must not carry over
        aiUnchecked = []
        ScanViewModel.purgeScratch()
        errorMessage = nil
        scan()
    }

    /// Apply the latest settings before a scan.
    func applySettings(recursive: Bool, includeHidden: Bool, checks: [String],
                       hideLowConfidence: Bool, allDetectorsDisabled: Bool = false) {
        self.recursive = recursive
        self.includeHidden = includeHidden
        self.checks = checks
        self.hideLowConfidence = hideLowConfidence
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
    @discardableResult
    private func guardDetectorsEnabled() -> Bool {
        if allDetectorsDisabled {
            showDetectorsDisabledAlert = true
            return false
        }
        return true
    }

    /// Re-run the finder over the current folder. When `thenScanContents` is
    /// true, a content scan is started once the find completes (used after a
    /// settings change so the whole pipeline reflects the new options).
    func scan(thenScanContents: Bool = false) {
        guard let folder else { return }
        // Re-entrancy guard: ignore a new find while one is already running, so
        // overlapping passes can't interleave writes to documents/counts.
        guard !isScanning else { return }
        isScanning = true
        errorMessage = nil

        let previousPaths = Set(documents.map(\.path))
        let recursive = self.recursive
        let includeHidden = self.includeHidden
        Task {
            // Security-scoped access must bracket every read of the folder.
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }

            let result = await Task.detached {
                DocumentFinder.find(in: folder, recursive: recursive, includeHidden: includeHidden)
            }.value

            self.documents = result.documents.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self.skippedFiles = result.skippedFiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self.totalFiles = result.totalFiles
            self.skipped = result.skipped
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
        guard let folder, !documents.isEmpty else { return }
        // Refuse to scan when every detector is disabled — otherwise the engine
        // reads the empty checks list as "run all" and reports a misleading verdict.
        guard guardDetectorsEnabled() else { return }
        // Re-entrancy guard: a second content scan while one is running would
        // reset findingsByPath/progress and interleave writes with the first.
        guard !isDetecting else { return }
        isDetecting = true
        detectProgress = 0
        findingsByPath = [:]
        filesFailedToScan = 0
        // Results are being replaced — drop any AI overlays from the previous scan
        // so a stale verdict can't re-key onto a new finding that happens to share a
        // Finding.id (ordinal|validator|type|line|masked — confidence/value excluded).
        aiVerdicts = [:]
        aiUnchecked = []

        let paths = documents.map(\.path)
        let checks = self.checks
        let hideLow = self.hideLowConfidence
        let total = paths.count
        let scanStart = Date()
        let docExts = documents.map(\.ext)   // for coarse file-type presence telemetry
        scanTask = Task {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }

            var collected: [String: FileFindings] = [:]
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
                    scanMaterializedStrict(path: path, checks: checks)
                }.value
                switch outcome {
                case .scanned(let r0):
                    let r = FileFindings(path: path, name: path.displaySafeFileName,
                                         findingCount: r0.findingCount, high: r0.high, medium: r0.medium,
                                         low: r0.low, incomplete: r0.incomplete, error: r0.error,
                                         findings: r0.findings)
                    collected[path] = hideLow ? r.filteringLowConfidence() : r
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
                self.detectProgress = Double(done) / Double(total)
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
    func revealValues(for path: String) {
        guard let folder else { return }
        Telemetry.send(.revealUsed)   // event only — never what was revealed
        let checks = self.checks
        let hideLow = self.hideLowConfidence
        Task {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            let scanned = await Task.detached {
                scanMaterialized(path: path, checks: checks, showMatch: true)
            }.value
            // If the app left the foreground while this reveal was in flight, the
            // scenePhase handler already ran its mask over the (then-still-masked)
            // findings — so DON'T persist the raw values now, or a revealed secret
            // would sit in memory while suspended, unmasked until the next mask pass.
            guard self.sceneActive else { return }
            if let r0 = scanned {
                // Key by the original path (scan ran on a local copy).
                let r = FileFindings(path: path, name: r0.name, findingCount: r0.findingCount,
                                     high: r0.high, medium: r0.medium, low: r0.low,
                                     incomplete: r0.incomplete, error: r0.error, findings: r0.findings)
                self.findingsByPath[path] = hideLow ? r.filteringLowConfidence() : r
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
        let verdicts = await verifier.verify(inputs, force: force, onProgress: { done in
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
        guard let store = insightsStore, let folder else { return }
        let b = effectiveBreakdown()
        store.applyEffectiveConfidence(folderPath: folder.path, high: b.high,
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
            Finding(type: f.type, validator: f.validator, confidence: f.confidence,
                    confidenceScore: f.confidenceScore, line: f.line, masked: f.masked,
                    matchText: "", rationale: f.rationale, verdict: f.verdict,
                    ordinal: f.ordinal)
        }
        findingsByPath[path] = FileFindings(
            path: current.path, name: current.name, findingCount: current.findingCount,
            high: current.high, medium: current.medium, low: current.low,
            incomplete: current.incomplete, error: current.error, findings: remasked)
    }

    /// Load results from a non-folder scan (e.g. Photo OCR) so the dashboard and
    /// Insights treat them like any other scan. `sourceName` labels the scan
    /// (e.g. "Photos") in place of a folder name. `totalScanned` is the number of
    /// sources actually read (e.g. photos with readable text) — pass it so the
    /// dashboard's "Files Scanned" and "Clean Files" counts are correct; if fewer
    /// results than that were passed, the remainder are treated as clean.
    func loadExternalResults(sourceName: String, results: [FileFindings], totalScanned: Int? = nil) {
        folder = URL(fileURLWithPath: "/\(sourceName)")   // synthetic label only
        var docs = results.map {
            FoundDocument(path: $0.path, name: $0.name, ext: "", size: 0, sizeHuman: "")
        }
        var byPath: [String: FileFindings] = [:]
        for r in results { byPath[r.path] = r }
        // Pad with clean placeholders so documents.count == totalScanned and the
        // dashboard's clean-file math (documents.count - filesWithHits) is right.
        let scanned = max(totalScanned ?? results.count, results.count)
        if scanned > results.count {
            for i in 0..<(scanned - results.count) {
                let path = "photo:clean:\(i)"
                docs.append(FoundDocument(path: path, name: "Clean photo", ext: "", size: 0, sizeHuman: ""))
                byPath[path] = FileFindings(path: path, name: "Clean photo", findingCount: 0,
                                            high: 0, medium: 0, low: 0, incomplete: false,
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
    }
}
