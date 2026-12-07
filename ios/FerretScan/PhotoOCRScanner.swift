// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import PhotosUI
import Vision
import ImageIO

/// One scanned photo: its findings plus the image itself (so the UI can show a
/// thumbnail and let the user open the full picture to see where a finding is).
struct PhotoResult: Identifiable {
    let id = UUID()
    let label: String
    let image: PlatformImage
    let findings: FileFindings
    /// The OCR'd text, kept in memory (never written to disk) so Reveal can
    /// re-scan the exact same text deterministically — re-running OCR would
    /// produce slightly different output and break finding-id matching.
    ///
    /// Lifetime: for as long as the result is in `results`, INCLUDING while the app
    /// is backgrounded. `maskAll()` does not clear it (see there for why), so unlike
    /// revealed values this is not re-masked on leaving the foreground.
    let ocrText: String

    /// `PHAsset.localIdentifier` for a camera-roll photo; nil when the photo came from the
    /// out-of-process picker, which hands over an image without exposing the library.
    ///
    /// The ONE piece of a photo result that cannot be recomputed later. Everything else a
    /// future action would need — full-resolution pixels, OCR text regions, even the box for
    /// a single substring — is derivable from the asset at the moment of acting. Without the
    /// identity there is no route from a row back to a photo at all, because
    /// `FileFindings.path` is `photo:<hash of the OCR text>`, which identifies TEXT, not an
    /// image.
    ///
    /// Nothing reads this yet. It is captured now because a scan that did not record it
    /// cannot be repaired without re-scanning the library.
    ///
    /// NOTE on the text-hash identity, deliberately left alone here: two different photos
    /// holding the same text collapse onto one `path`, so one row can stand for several
    /// assets. Changing the identity scheme would re-key reveal, the AI-verdict overlay and
    /// the persisted history all at once, so it is a decision for whoever builds the acting
    /// flow — not a change to smuggle in alongside exposing this field.
    let assetIdentifier: String?
}

/// Scans user-selected photos for sensitive data: extracts text on-device with
/// the Vision framework (the same OCR that powers Live Text), writes the text
/// to a protected scratch file, scans it with the engine, and deletes the
/// scratch copy — the same materialize → scan → delete lifecycle as file scans.
///
/// Privacy: photos never leave the device; OCR is on-device (Vision); the
/// extracted text exists on disk only for the duration of the engine call,
/// with complete file protection, excluded from backup.
@MainActor
final class PhotoOCRScanner: ObservableObject {
    @Published var isScanning = false
    @Published var progress: Double = 0
    @Published var results: [PhotoResult] = []
    @Published var scannedCount = 0
    @Published var noTextCount = 0
    /// The full revealed finding set per photo (all raw values), fetched once on
    /// the first reveal. Cache is dropped when nothing is shown, on background,
    /// and on leaving the photo scan — raw values are never retained idle.
    @Published var revealedByPhoto: [UUID: [Finding]] = [:]
    /// Which finding indices are currently DISPLAYED as raw, per photo. Lets the
    /// user reveal/hide one entry at a time (or all via the top toggle).
    @Published var shownByPhoto: [UUID: Set<Int>] = [:]
    /// On-device AI second opinions, keyed by "<photo.id>#<findingIndex>". In-
    /// memory only, never persisted, cleared on mask/background — mirrors the
    /// folder-scan AI overlay (see ScanViewModel.aiVerdicts).
    @Published var aiVerdicts: [String: AIVerdict] = [:]
    @Published var isVerifyingAI = false
    /// Runtime keys of photo findings sent to the AI that got no verdict back
    /// (model failed/abstained after retry) — drives the "Not checked by AI"
    /// marker + retry banner. Same lifetime as aiVerdicts.
    @Published var aiUnchecked: Set<String> = []
    /// Live progress while verifying: (# judged so far, total sent).
    @Published var aiProgress: (done: Int, total: Int) = (0, 0)

    /// The Insights store to keep in sync when AI adjusts a photo finding, so
    /// history matches the photo dashboard. Weak (the store owns its lifetime; set
    /// by PhotoScanView). The push is EXPLICIT — only on verify/undo — so dropping
    /// verdicts for memory hygiene (mask/background/leave) never reverts persisted
    /// history, matching the folder-scan drop-vs-undo distinction.
    weak var insightsStore: InsightsStore?

    /// The folder-path key under which photo scans are recorded in Insights.
    static let insightsFolderPath = "photos://scan"

    /// Whether the app scene is active (foreground). Set by PhotoScanView on
    /// scenePhase changes. A reveal that lands AFTER the app backgrounds must not
    /// cache raw values — this flag lets the reveal continuation drop them instead.
    var sceneActive: Bool = true

    /// Tokens for the lifecycle observers (AppLifecycle seam), cancelled in
    /// deinit. This VM is a per-presentation @StateObject (a fresh one per Photo
    /// Scan sheet), so without cancellation the observer blocks would accumulate
    /// across repeated open/close cycles (each [weak self] block no-ops after the
    /// scanner is gone, but they'd never be freed — an unbounded leak).
    private var lifecycleObservers: [LifecycleToken] = []
    // NOTE: `init()` below assigns lifecycleObservers, so keep this stored
    // property declared before it.

    /// Authoritative re-mask trigger, independent of any view's scenePhase (which
    /// only fires for the view that owns it). Revealing photo values and then
    /// backgrounding must drop them before the app-switcher snapshot even if the
    /// photo screen isn't the active scenePhase responder. `willResignActive` fires
    /// during .inactive, before the snapshot. Mirrors ScanViewModel + PhotoScanCache.
    init() {
        // Re-mask on the broad privacy set; clear the reveal-persist guard only
        // on genuine suspension (paired with a restorer) — same split as
        // ScanViewModel, so lock/screensaver/memory-pressure re-mask photo
        // reveals without wedging sceneActive false. See AppLifecycle.
        lifecycleObservers = AppLifecycle.observeMaskTriggers { [weak self] in
            self?.maskAll()
        }
        lifecycleObservers.append(contentsOf: AppLifecycle.observeSceneInactive { [weak self] in
            self?.sceneActive = false
        })
        lifecycleObservers.append(contentsOf: AppLifecycle.observeSceneActive { [weak self] in
            self?.sceneActive = true
        })
    }

    deinit {
        // LifecycleToken.cancel() is thread-safe — fine from a nonisolated deinit.
        lifecycleObservers.forEach { $0.cancel() }
    }

    private(set) var checks: [String] = []
    /// How much to report; see `FindingSensitivity`. Replaces a hide-low Bool.
    var sensitivity: FindingSensitivity = .highOnly

    /// The scan-time filter, as one value. Captured into detached tasks instead of a bare
    /// level, so every site applies the same predicate rather than re-deriving it.
    var policy: FindingPolicy { FindingPolicy(sensitivity: sensitivity) }

    /// The in-flight OCR+scan task, so a long photo scan can be cancelled the
    /// same way a folder scan can (ScanViewModel.cancelScan). OCR over 100 images
    /// is minutes of work; without this the only way out was to quit the app.
    private var scanTask: Task<Void, Never>?

    /// Whether the on-device AI second opinion can run here (gated on OS + device
    /// + the user setting), so the photo UI can hide the affordance when it can't.
    var capabilityAvailable: Bool {
        AIVerifier.isAvailable && aiEnabledInSettings
    }

    /// The user's Settings opt-in, INDEPENDENT of whether the device can run it.
    /// Lets the UI distinguish "you turned this off" (stay silent) from "your
    /// device can't do it right now" (explain why) instead of just vanishing.
    var aiEnabledInSettings: Bool {
        UserDefaults.standard.object(forKey: ScanSettings.Keys.aiSecondOpinion) as? Bool ?? true
    }

    /// The current on-device capability, for the explanatory note.
    var aiCapability: AICapability { AIVerifier.capability }

    /// Stable AI-verdict key for a finding position in a photo.
    func aiKey(_ photo: PhotoResult, index: Int) -> String { "\(photo.id.uuidString)#\(index)" }

    /// The AI second opinion for a photo finding, if one exists.
    func aiVerdict(_ photo: PhotoResult, index: Int) -> AIVerdict? {
        aiVerdicts[aiKey(photo, index: index)]
    }

    /// Per-finding **Undo**: revert one photo finding to the engine's confidence,
    /// in the dashboard AND Insights (explicit user action).
    func clearAIVerdict(_ photo: PhotoResult, index: Int) {
        aiVerdicts[aiKey(photo, index: index)] = nil
        syncEffectiveToInsights()
    }

    /// Per-photo **Undo AI**: revert every AI adjustment on this photo, in the
    /// dashboard AND Insights (explicit user action).
    func clearAIVerdicts(_ photo: PhotoResult) {
        let prefix = "\(photo.id.uuidString)#"
        for key in aiVerdicts.keys where key.hasPrefix(prefix) { aiVerdicts[key] = nil }
        aiUnchecked = aiUnchecked.filter { !$0.hasPrefix(prefix) }
        syncEffectiveToInsights()
    }

    /// The confidence to DISPLAY for a photo finding: the AI's suggestion if
    /// present, else the engine's original.
    private func effectiveConfidence(_ photo: PhotoResult, index: Int, finding: Finding) -> Confidence {
        aiVerdict(photo, index: index)?.suggestedConfidence ?? finding.confidence
    }

    /// Push the effective (AI-adjusted) H/M/L across ALL scanned photos into the
    /// single "photos://scan" Insights record, so history matches the photo
    /// dashboard. Called ONLY on an explicit verify/undo — never on a hygiene drop
    /// (mask/background/leave) — so leaving the screen can't silently revert
    /// AI-adjusted history (mirrors ScanViewModel's drop-vs-undo distinction).
    /// Bands are keyed by `FindingSignature.bandKey` (matches the reader).
    func syncEffectiveToInsights() {
        guard let store = insightsStore else { return }
        var high = 0, medium = 0, low = 0
        var bands: [String: String] = [:]
        for photo in results {
            let path = photo.findings.path
            for (idx, f) in photo.findings.findings.enumerated() {
                let c = effectiveConfidence(photo, index: idx, finding: f)
                switch c { case .high: high += 1; case .medium: medium += 1; case .low: low += 1 }
                bands[FindingSignature.bandKey(filePath: path, validator: f.validator,
                                               type: f.type, line: f.line, masked: f.masked)] = c.rawValue
            }
        }
        store.applyEffectiveConfidence(folderPath: Self.insightsFolderPath, high: high,
                                       medium: medium, low: low, bandBySignatureKey: bands)
    }

    var totalFindings: Int { results.reduce(0) { $0 + $1.findings.findingCount } }

    /// `allDetectorsDisabled` mirrors ScanViewModel: an empty checks list means
    /// "run all" to the engine, so a photo scan with every detector disabled would
    /// silently scan with all of them. When set, `scan` refuses and surfaces a
    /// message instead.
    private(set) var allDetectorsDisabled = false

    func configure(checks: [String], sensitivity: FindingSensitivity, allDetectorsDisabled: Bool = false) {
        self.checks = checks
        self.sensitivity = sensitivity
        self.allDetectorsDisabled = allDetectorsDisabled
    }

    /// What the last scan ran with, as `configure` left it: every scan is configured
    /// right before it starts. Handed to the results with the photos, so their "Scanned
    /// with" line is about this scan and not about the settings as they are when the
    /// line is drawn (`ScanViewModel.scannedWith`).
    var detectionOptions: DetectionOptions {
        DetectionOptions(checks: checks, allDetectorsDisabled: allDetectorsDisabled,
                         sensitivity: sensitivity)
    }

    /// Set when a scan is refused because every detector is disabled — the photo UI
    /// shows this instead of a misleading "no text / clean" result.
    @Published var scanBlockedMessage: String?

    /// Labels of photos that were read and had NO findings.
    ///
    /// Clean photos are deliberately absent from `results` (which holds only photos worth
    /// showing), so the dashboard merge had nothing to name them with and invented
    /// identical "Clean photos" placeholder rows — six of them in a row, saying nothing.
    /// Keeping just the label costs a string per photo and lets a clean photo be as
    /// identifiable as a clean file.
    @Published var cleanLabels: [String] = []

    /// Photos whose BYTES could not be loaded at all, as distinct from photos that were
    /// read and had no text (`noTextCount`).
    ///
    /// They were conflated, and that hid a real failure: if every asset failed to load,
    /// the scan reported the same state as a library full of textless snapshots — 0
    /// findings and nothing to explain it. On the device-scan path the commonest cause is
    /// an asset stored only in iCloud, which `PhotoLibraryAccess.imageData` refuses to
    /// download on purpose, so this is a state the app must be able to REPORT rather than
    /// absorb.
    @Published var unreadableCount = 0

    /// The library photos that store where they were taken, in scan order.
    ///
    /// Set by the device scan's library pass only (`scan(assets:)`), for every photo it
    /// could open, with text or without. What counts is the engine's decision
    /// (PhotoLocation). Each entry is a reference to the photo in the library, so the
    /// list can show its picture, and nothing more: no copy of the picture and no
    /// coordinate is kept (LocatedPhoto).
    ///
    /// The picker and the Mac's file route leave it empty. The system picker can leave a
    /// photo's location out before handing the photo over, so a count there could say
    /// "none" about photos that have one.
    @Published var locatedPhotos: [LocatedPhoto] = []

    /// The newest camera photos the library pass opened, and how many of them store a
    /// location: what the scan details screen reads the camera's setting from
    /// (CameraLocation.swift). The pass reads the library newest first, so these are
    /// the first camera photos it opens.
    ///
    /// nil outside the device scan's library pass, and when the location check is off:
    /// with no answer about a photo's location there is nothing to count.
    @Published var newestCameraPhotos: NewestCameraPhotos?

    /// OCR + scan the picked photos. Each photo's text goes to its own scratch
    /// file so findings stay attributable to the photo they came from.
    func scan(items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        // Refuse when every detector is disabled (empty checks ⇒ engine runs all).
        guard !allDetectorsDisabled else {
            scanBlockedMessage = "All detectors are disabled. Enable at least one detector in Settings to scan."
            return
        }
        scanBlockedMessage = nil
        isScanning = true
        progress = 0
        results = []
        scannedCount = 0
        noTextCount = 0
        cleanLabels = []
        locatedPhotos = []
        newestCameraPhotos = nil
        // New scan → drop all prior reveal/AI state (new photos get fresh UUIDs, so
        // old verdicts/reveals would otherwise linger as dead entries).
        revealedByPhoto = [:]
        shownByPhoto = [:]
        aiVerdicts = [:]
        aiUnchecked = []

        let checks = self.checks
        let total = items.count
        let scanStart = Date()

        scanTask = Task {
            var collected: [PhotoResult] = []
            var noText = 0
            var scanned = 0
            var clean: [String] = []

            for (idx, item) in items.enumerated() {
                if Task.isCancelled { break }
                let label = "Photo \(idx + 1)"

                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = PlatformImage(data: data),
                      let cgImage = image.cgImageCompat else {
                    noText += 1
                    self.progress = Double(idx + 1) / Double(total)
                    continue
                }

                if let result = await ocrAndScan(cgImage: cgImage, imageData: data, label: label,
                                                  checks: checks, sensitivity: sensitivity) {
                    scanned += 1
                    if result.findings.findingCount > 0 {
                        collected.append(PhotoResult(label: label, image: image,
                                                     findings: result.findings, ocrText: result.text,
                                                     assetIdentifier: item.itemIdentifier))
                    } else {
                        // Keep the label of a photo read and cleared, so the dashboard can
                        // NAME it rather than pad with anonymous "Clean photo" rows.
                        clean.append(label)
                    }
                } else {
                    noText += 1
                }
                self.progress = Double(idx + 1) / Double(total)
            }

            self.results = collected
            self.scannedCount = scanned
            self.cleanLabels = clean
            self.noTextCount = noText
            self.isScanning = false
            // Anonymous, bucketed counts only (no images/text/values ever).
            let high = collected.reduce(0) { $0 + $1.findings.high }
            let medium = collected.reduce(0) { $0 + $1.findings.medium }
            let low = collected.reduce(0) { $0 + $1.findings.low }
            Telemetry.send(.photoScanCompleted, [
                .count(.photos, scanned),
                .count(.findings, self.totalFindings),
                .count(.high, high),
                .count(.medium, medium),
                .count(.low, low),
                .flag(.hadFindings, self.totalFindings > 0),
                .flag(.firstScan, Telemetry.markFirstScanIfNeeded()),
                .choice(.scanDuration(.init(seconds: Date().timeIntervalSince(scanStart)))),
                .choice(.topBand(Telemetry.topBand(high: high, medium: medium, low: low))),
                // Breadth only — how many distinct validators fired, never which.
                .count(.distinctValidatorTypes,
                       Telemetry.distinctValidatorCount(in: collected.map(\.findings))),
            ])
        }
    }

#if os(iOS)
    /// Scan the photo LIBRARY (the one-button device scan).
    ///
    /// The third ingest door, alongside `scan(items:)` (user-picked, no permission) and
    /// `scan(fileURLs:)` (Mac files). All three converge on `ocrAndScan`, so identity,
    /// cache-keying and reveal behave identically no matter how the image arrived —
    /// which is what stops "scanned from Home" and "scanned from Photos" disagreeing
    /// about the same picture.
    ///
    /// `label` is a date, not "Photo 3". These images were never chosen by the user, so
    /// an index means nothing to them; a date is the only handle they have for finding
    /// the thing again in Photos.
    ///
    /// Unreadable assets are counted in `unreadableCount` — SEPARATELY from `noTextCount`,
    /// which counts assets that were read fine and simply held no text. The distinction is
    /// the point: "read it, nothing there" is a clean result, "could not read it" is a
    /// coverage gap. Collapsing them (as this comment used to claim the code did) would let
    /// a library the scanner never actually read report as clean. The commonest cause is an
    /// asset that lives only in iCloud — `PhotoLibraryAccess.imageData` refuses to download
    /// it on purpose.
    func scan(assets: [PHAsset]) {
        guard !assets.isEmpty else { return }
        guard !allDetectorsDisabled else {
            scanBlockedMessage = "All detectors are disabled. Enable at least one detector in Settings to scan."
            return
        }
        scanBlockedMessage = nil
        isScanning = true
        progress = 0
        results = []
        scannedCount = 0
        noTextCount = 0
        unreadableCount = 0
        cleanLabels = []
        locatedPhotos = []
        newestCameraPhotos = nil
        revealedByPhoto = [:]
        shownByPhoto = [:]
        aiVerdicts = [:]
        aiUnchecked = []

        let checks = self.checks
        let policy = self.policy
        // Asked once: with the METADATA detector switched off there is no location
        // check to run, so no photo is read for one.
        let checksLocation = PhotoLocation.isChecked(by: checks)
        let total = assets.count
        let scanStart = Date()

        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short

        scanTask = Task {
            var collected: [PhotoResult] = []
            var noText = 0
            var scanned = 0
            var unreadable = 0
            var clean: [String] = []
            var located: [LocatedPhoto] = []
            // The library comes newest first (PhotoLibraryAccess.recentImages), so the
            // first camera photos opened here are the newest ones.
            var newest = NewestCameraPhotos()

            for (idx, asset) in assets.enumerated() {
                if Task.isCancelled { break }
                // "Photo · <date>", not a bare date. A date alone does not say what the
                // row IS, and these rows sit in one list beside filenames like
                // "invoice.md" — where an unlabelled timestamp reads as a mystery. The
                // index is appended because library timestamps COLLIDE: photos imported
                // together share a creation second, so three rows showed the identical
                // date and could not be told apart.
                let label: String
                if let created = asset.creationDate {
                    label = "Photo \(idx + 1) · \(formatter.string(from: created))"
                } else {
                    label = "Photo \(idx + 1)"
                }

                // Counted as UNREADABLE, not as "no text". If PhotoKit hands back nothing
                // (iCloud-only asset, an unsupported encoding, a revoked grant), the app
                // must say so — a scan that read zero photos and reported them clean is
                // the exact false-clean claim the rest of this app is built to prevent.
                guard let data = await PhotoLibraryAccess.imageData(for: asset),
                      let image = PlatformImage(data: data),
                      let cgImage = image.cgImageCompat else {
                    unreadable += 1
                    self.progress = Double(idx + 1) / Double(total)
                    continue
                }

                // Where the photo was taken, when it says. Asked of every photo that
                // could be opened, and BEFORE the text pass: a picture with no text in it
                // is the commonest photo with a location, and it leaves this iteration at
                // `noText` below. The place Photos has for the asset is read first
                // because it costs nothing; a photo with none still has its own file's
                // GPS tags read. The engine decides what counts (PhotoLocation).
                var storesLocation = false
                if checksLocation {
                    let inPhotos = asset.location.flatMap {
                        PhotoLocation.Position(latitude: $0.coordinate.latitude,
                                               longitude: $0.coordinate.longitude)
                    }
                    // Asked only until the newest camera photos are counted, so a long
                    // scan reads this from its first few photos and no more.
                    let countsForCamera = !newest.isFull
                    let answer = await Task.detached(priority: .userInitiated) { () -> (stores: Bool, camera: Bool) in
                        let camera = countsForCamera && PhotoLocation.namesACamera(data)
                        guard let position = inPhotos ?? PhotoLocation.position(in: data) else {
                            return (false, camera)
                        }
                        return (PhotoLocation.isReported(position, checks: checks, policy: policy), camera)
                    }.value
                    storesLocation = answer.stores
                    if answer.camera { newest.add(storesLocation: storesLocation) }
                }

                var hasFindings = false
                if let result = await ocrAndScan(cgImage: cgImage, imageData: data, label: label,
                                                  checks: checks, sensitivity: sensitivity) {
                    scanned += 1
                    if result.findings.findingCount > 0 {
                        hasFindings = true
                        collected.append(PhotoResult(label: label, image: image,
                                                     findings: result.findings, ocrText: result.text,
                                                     assetIdentifier: asset.localIdentifier))
                    } else {
                        clean.append(label)
                    }
                } else {
                    noText += 1
                }
                // Recorded after the text pass, because the list has to know whether the
                // photo also has findings: such a photo shows the sensitive text, so its
                // picture stays hidden there until the user asks (LocatedPhoto).
                if storesLocation {
                    located.append(LocatedPhoto(assetIdentifier: asset.localIdentifier,
                                                label: label, taken: asset.creationDate,
                                                hasFindings: hasFindings))
                }
                self.progress = Double(idx + 1) / Double(total)
            }

            self.results = collected
            self.scannedCount = scanned
            self.noTextCount = noText
            self.unreadableCount = unreadable
            self.cleanLabels = clean
            self.locatedPhotos = located
            self.newestCameraPhotos = checksLocation ? newest : nil
            self.isScanning = false

            let high = collected.reduce(0) { $0 + $1.findings.high }
            let medium = collected.reduce(0) { $0 + $1.findings.medium }
            let low = collected.reduce(0) { $0 + $1.findings.low }
            Telemetry.send(.photoScanCompleted, [
                .count(.photos, scanned),
                .count(.findings, self.totalFindings),
                .count(.high, high),
                .count(.medium, medium),
                .count(.low, low),
                .flag(.hadFindings, self.totalFindings > 0),
                .flag(.firstScan, Telemetry.markFirstScanIfNeeded()),
                .choice(.scanDuration(.init(seconds: Date().timeIntervalSince(scanStart)))),
                .choice(.topBand(Telemetry.topBand(high: high, medium: medium, low: low))),
                .count(.distinctValidatorTypes,
                       Telemetry.distinctValidatorCount(in: collected.map(\.findings))),
            ])
        }
    }
#endif

    /// Largest image FILE (bytes) read for OCR. Larger files are reported as
    /// could-not-scan instead of being loaded whole into memory.
    private static let maxImageFileBytes = 64 * 1024 * 1024
    /// Longest edge (pixels) the OCR bitmap is decoded at. Bigger images are
    /// downsampled by ImageIO while decoding, so a huge image never expands to a
    /// full-size bitmap in memory (6144 px ≈ 150 MB as RGBA).
    private static let maxOCRPixelSize = 6144

    /// Read an image file for OCR with bounded memory: size check first, then a
    /// size-capped CGImageSource decode. Returns nil when it cannot be scanned.
    private static func readImageFile(_ url: URL) -> (data: Data, cgImage: CGImage)? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size <= maxImageFileBytes,
              let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxOCRPixelSize,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return (data, cg)
    }

    /// Scan image FILES (the Mac-native photo inputs: drag-and-drop and the
    /// image open panel — docs/macos-design.md §4 §2.3.1). Reads each file's
    /// bytes and runs the EXACT pipeline `scan(items:)` uses — cache-keyed OCR,
    /// scratch-file scan, content-hash identity — so all three entry doors feed
    /// one flow. Capped at 100 inputs, matching the picker.
    func scan(fileURLs: [URL]) {
        let urls = Array(fileURLs.prefix(100))
        guard !urls.isEmpty else { return }
        guard !allDetectorsDisabled else {
            scanBlockedMessage = "All detectors are disabled. Enable at least one detector in Settings to scan."
            return
        }
        scanBlockedMessage = nil
        isScanning = true
        progress = 0
        results = []
        scannedCount = 0
        noTextCount = 0
        unreadableCount = 0
        cleanLabels = []
        locatedPhotos = []
        newestCameraPhotos = nil
        revealedByPhoto = [:]
        shownByPhoto = [:]
        aiVerdicts = [:]
        aiUnchecked = []

        let checks = self.checks
        let total = urls.count
        let scanStart = Date()

        scanTask = Task {
            var collected: [PhotoResult] = []
            var noText = 0
            var unreadable = 0
            var scanned = 0
            var clean: [String] = []

            for (idx, url) in urls.enumerated() {
                if Task.isCancelled { break }
                // Name the result after the FILE the user chose. "Photo 3" is right
                // for the opaque photo picker, but a dropped/open-panel file has a
                // real name the user recognizes — and it must survive into the
                // dashboard, report, and Insights.
                let label = url.lastPathComponent.displaySafeFileName
                // Dropped/panel URLs carry their own sandbox access; bracket the
                // read like every other security-scoped source (a no-op when the
                // URL isn't scoped).
                let scoped = url.startAccessingSecurityScopedResource()
                let loaded = Self.readImageFile(url)
                if scoped { url.stopAccessingSecurityScopedResource() }
                // Counted as UNREADABLE (loud), never as "no text"/clean: an
                // oversized, undecodable or unreadable file was not scanned.
                guard let loaded,
                      let image = PlatformImage(data: loaded.data) else {
                    unreadable += 1
                    self.progress = Double(idx + 1) / Double(total)
                    continue
                }
                let data = loaded.data
                let cgImage = loaded.cgImage

                if let result = await ocrAndScan(cgImage: cgImage, imageData: data, label: label,
                                                  checks: checks, sensitivity: sensitivity) {
                    scanned += 1
                    if result.findings.findingCount > 0 {
                        collected.append(PhotoResult(label: label, image: image,
                                                     findings: result.findings, ocrText: result.text,
                                                     assetIdentifier: nil))
                    } else {
                        // Keep the label of a photo read and cleared, so the dashboard can
                        // NAME it rather than pad with anonymous "Clean photo" rows.
                        clean.append(label)
                    }
                } else {
                    noText += 1
                }
                self.progress = Double(idx + 1) / Double(total)
            }

            self.results = collected
            self.scannedCount = scanned
            self.cleanLabels = clean
            self.noTextCount = noText
            self.unreadableCount = unreadable
            self.isScanning = false
            // Same anonymous, bucketed completion event as scan(items:).
            let high = collected.reduce(0) { $0 + $1.findings.high }
            let medium = collected.reduce(0) { $0 + $1.findings.medium }
            let low = collected.reduce(0) { $0 + $1.findings.low }
            Telemetry.send(.photoScanCompleted, [
                .count(.photos, scanned),
                .count(.findings, self.totalFindings),
                .count(.high, high),
                .count(.medium, medium),
                .count(.low, low),
                .flag(.hadFindings, self.totalFindings > 0),
                .flag(.firstScan, Telemetry.markFirstScanIfNeeded()),
                .choice(.scanDuration(.init(seconds: Date().timeIntervalSince(scanStart)))),
                .choice(.topBand(Telemetry.topBand(high: high, medium: medium, low: low))),
                .count(.distinctValidatorTypes,
                       Telemetry.distinctValidatorCount(in: collected.map(\.findings))),
            ])
        }
    }

    /// Re-run the engine over the ALREADY-scanned photos' retained OCR text using
    /// the current detector configuration — the photo analog of the folder scan's
    /// "Rescan". No re-OCR (each PhotoResult keeps its `ocrText` in memory), so it's
    /// deterministic and fast; it just re-applies detection so a settings change
    /// (e.g. toggling a detector) is reflected, and a now-clean re-scan correctly
    /// LOWERS exposure. Only the photos kept in `results` (those that had ≥1
    /// finding) are re-evaluated — a photo that becomes clean drops out;
    /// scannedCount / noTextCount (the full scanned set) are preserved. Photos that
    /// were already clean weren't retained, so loosening detectors won't resurface
    /// them here — use "Scan More Photos" to re-pick for that.
    func rescan() {
        guard !results.isEmpty else { return }
        // Refuse when every detector is disabled (empty checks ⇒ engine runs all),
        // matching scan()'s guard.
        guard !allDetectorsDisabled else {
            scanBlockedMessage = "All detectors are disabled. Enable at least one detector in Settings to scan."
            return
        }
        scanBlockedMessage = nil
        isScanning = true
        progress = 0
        // Drop reveal/AI state — re-detection can change finding order/indices, so
        // stale reveals/verdicts would mis-map to the new findings.
        revealedByPhoto = [:]
        shownByPhoto = [:]
        aiVerdicts = [:]
        aiUnchecked = []

        let checks = self.checks
        let policy = self.policy
        let existing = self.results        // retains (label, image, ocrText) per photo
        let total = existing.count
        let scanStart = Date()

        scanTask = Task {
            var collected: [PhotoResult] = []
            for (idx, photo) in existing.enumerated() {
                if Task.isCancelled { break }
                let text = photo.ocrText
                let identity = "photo:\(Self.stableHash(text))"
                let result = await Task.detached(priority: .userInitiated) {
                    Self.scanExtractedText(text, identity: identity, label: photo.label, checks: checks)
                }.value
                if var r = result {
                    r = policy.apply(to: r)
                    if r.findingCount > 0 {
                        collected.append(PhotoResult(label: photo.label, image: photo.image,
                                                     findings: r, ocrText: text,
                                                     assetIdentifier: photo.assetIdentifier))
                    }
                }
                self.progress = Double(idx + 1) / Double(total)
            }
            // A cancelled RESCAN must not overwrite the existing results with the
            // partial pass — unlike a fresh scan (which already cleared them),
            // that would silently destroy findings the user still has on screen.
            // A cancelled RESCAN must not overwrite the existing results with the
            // partial pass — unlike a fresh scan (which already cleared them),
            // that would silently destroy findings the user still has on screen.
            guard !Task.isCancelled else { return }
            self.results = collected
            // scannedCount / noTextCount unchanged — the same set of photos was scanned.
            self.isScanning = false
            // Anonymous, bucketed counts only (parity with scan()'s completion event).
            let high = collected.reduce(0) { $0 + $1.findings.high }
            let medium = collected.reduce(0) { $0 + $1.findings.medium }
            let low = collected.reduce(0) { $0 + $1.findings.low }
            Telemetry.send(.photoScanCompleted, [
                .count(.photos, self.scannedCount),
                .count(.findings, self.totalFindings),
                .count(.high, high),
                .count(.medium, medium),
                .count(.low, low),
                .flag(.hadFindings, self.totalFindings > 0),
                .flag(.firstScan, false),
                .choice(.scanDuration(.init(seconds: Date().timeIntervalSince(scanStart)))),
                .choice(.topBand(Telemetry.topBand(high: high, medium: medium, low: low))),
                .count(.distinctValidatorTypes,
                       Telemetry.distinctValidatorCount(in: collected.map(\.findings))),
            ])
        }
    }

    /// Clear the entire photo scan back to the empty state (the photo analog of
    /// ScanViewModel.resetScan). Drops results, counts, and all reveal/AI state so
    /// no scanned text or revealed value lingers. Does NOT touch Insights — a
    /// recorded scan stays in history (only "Clear History" erases it), matching
    /// the folder Reset and answering "does Reset delete Insights?" → no.
    /// Stop an in-flight photo scan, keeping whatever was already scanned (the
    /// folder scan's cancel semantics). Progress resets; results stay.
    func cancelScan() {
        guard isScanning else { return }
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        progress = 0
        Telemetry.send(.scanCancelled)
    }

    func resetScan() {
        isScanning = false
        progress = 0
        results = []
        scannedCount = 0
        noTextCount = 0
        locatedPhotos = []
        newestCameraPhotos = nil
        revealedByPhoto = [:]
        shownByPhoto = [:]
        aiVerdicts = [:]
        aiUnchecked = []
        aiProgress = (0, 0)
        isVerifyingAI = false
        scanBlockedMessage = nil
    }

    /// Reveal a photo finding identified only by its dashboard PATH (`photo:<hash>`).
    ///
    /// Exists so the unified results list can unmask a screenshot finding. Everything
    /// else about photo reveal is keyed by `PhotoResult.id`, a UUID the dashboard never
    /// sees — it only has the synthetic path. The path IS derivable back to a result
    /// because it is content-derived (`photo:<hash of OCR text>`), which is also why two
    /// scans of the same image resolve to the same row.
    ///
    /// Returns nil when this scanner never scanned that photo, which is the honest
    /// answer: reveal re-scans the retained OCR text, so a scanner that does not hold
    /// the text cannot produce the value, and the caller must keep the row masked.
    /// Re-mask everything this scanner has materialized.
    ///
    /// The shared-results route (a photo finding unmasked from the merged list) reveals
    /// through `revealedFindings(forPath:)`, which caches raw values in `revealedByPhoto`.
    /// The in-sheet UI clears that cache on its own hide paths, but the shared list has no
    /// handle on this object — so raw OCR values could outlive the reveal that produced
    /// them. Callers that install `photoRevealProvider` must call this when re-masking.
    func maskAllRevealed() {
        revealedByPhoto = [:]
    }

    func revealedFindings(forPath path: String) async -> [Finding]? {
        guard let photo = results.first(where: { $0.findings.path == path }) else { return nil }
        guard await ensureRevealed(photo) else { return nil }
        return revealedByPhoto[photo.id]
    }

    /// The pictures of the photos behind a results row, for the results screen to show
    /// once its values are revealed.
    ///
    /// Every match, not the first: the row's path is the hash of the photo's text, so
    /// two photos holding the same text are one row (see `PhotoResult.assetIdentifier`),
    /// and showing one of them would pass it off as the only photo the findings are in.
    /// Empty when this scanner did not scan that photo.
    func pictures(forPath path: String) -> [PlatformImage] {
        results.filter { $0.findings.path == path }.map(\.image)
    }

    /// Fetch the raw values for a photo once (re-scan the SAME OCR text with
    /// showMatch=true — deterministic, same order, so we index by position).
    /// Cached in `revealedByPhoto`; individual display is controlled by
    /// `shownByPhoto`. Returns true if raw values are available.
    @discardableResult
    private func ensureRevealed(_ photo: PhotoResult) async -> Bool {
        if revealedByPhoto[photo.id] != nil { return true }
        let checks = self.checks
        let text = photo.ocrText
        guard !text.isEmpty else { return false }
        let identity = "photo:\(Self.stableHash(text))"
        let policy = self.policy
        let revealed = await Task.detached(priority: .userInitiated) {
            Self.scanExtractedText(text, identity: identity, label: photo.label, checks: checks, showMatch: true)
        }.value
        guard let revealed else { return false }
        // If the app backgrounded while this reveal was in flight, maskAll already
        // ran — don't cache raw values now, or a revealed secret would persist in
        // memory while suspended.
        guard sceneActive else { return false }
        // Apply the SAME low-confidence filter the display path used, so the
        // revealed set matches photo.findings.findings in both count and order.
        // Without this, a photo shown with LOW findings hidden would cache the
        // unfiltered set, and shownFinding's count-equality guard would reject
        // every reveal (spinner then nothing).
        revealedByPhoto[photo.id] = policy.apply(to: revealed.findings)
        return true
    }

    /// Reveal a single finding (by index) in a photo.
    func revealOne(_ photo: PhotoResult, index: Int) async {
        guard await ensureRevealed(photo) else { return }
        shownByPhoto[photo.id, default: []].insert(index)
    }

    /// Hide a single revealed finding (by index).
    func hideOne(_ photo: PhotoResult, index: Int) {
        shownByPhoto[photo.id]?.remove(index)
        if shownByPhoto[photo.id]?.isEmpty == true { clearIfNoneShown(photo) }
    }

    /// Reveal every finding in a photo (top-level "reveal all").
    func revealAll(_ photo: PhotoResult) async {
        guard await ensureRevealed(photo),
              let count = revealedByPhoto[photo.id]?.count else { return }
        shownByPhoto[photo.id] = Set(0..<count)
    }

    /// Hide every revealed finding in a photo (top-level "hide all").
    func hideAll(_ photo: PhotoResult) {
        shownByPhoto[photo.id] = []
        clearIfNoneShown(photo)
    }

    /// Run the on-device AI second opinion over a photo's findings, judged as a
    /// batch. Judges ONLY the findings the user has currently revealed — masked
    /// values are never materialized or sent to the model (mirrors the folder-scan
    /// rule: reveal first, then double-check). Raw values stay in memory only.
    /// Stores verdicts keyed per finding index. No-op if AI is unavailable or
    /// nothing is revealed. Mirrors ScanViewModel.verifyWithAI for photos.
    func verifyWithAI(_ photo: PhotoResult, retryOnly: Bool = false) async {
        guard let verifier = AIVerifier.make() else { return }
        guard let shown = shownByPhoto[photo.id], !shown.isEmpty,
              let revealed = revealedByPhoto[photo.id] else { return }
        var allInputs: [FindingInput] = []
        var anyExisting = false
        for idx in shown.sorted() {
            guard revealed.indices.contains(idx) else { continue }
            let f = revealed[idx]
            guard !f.matchText.isEmpty else { continue }     // only revealed values
            let runtimeKey = aiKey(photo, index: idx)
            if aiVerdicts[runtimeKey] != nil { anyExisting = true }
            allInputs.append(FindingInput(id: runtimeKey, type: f.type,
                                       detectorDescription: CheckInfo.detectorDescription(validator: f.validator, type: f.type),
                                       rawValue: f.matchText, engineVerdict: f.verdictLabel,
                                       engineRationale: f.rationale,
                                       contextBefore: f.contextBefore, contextAfter: f.contextAfter,
                                       engineConfidence: f.confidence))
        }
        let inputs = retryOnly ? allInputs.filter { aiUnchecked.contains($0.id) } : allInputs
        guard !inputs.isEmpty else { return }
        let force = retryOnly ? false : anyExisting
        isVerifyingAI = true
        aiProgress = (0, inputs.count)
        defer { isVerifyingAI = false; aiProgress = (0, 0) }
        // Verdict caching happens transparently in CachingVerifier (content-keyed,
        // session-only). A live verdict means the user tapped "Re-check" — force
        // bypasses the cache so the model genuinely re-runs (and refreshes it).
        let total = inputs.count
        // Weak in BOTH closures, as in ScanViewModel.verifyWithAI: with only the inner
        // one weak, this outer closure still captured `self` strongly.
        let verdicts = await verifier.verify(inputs, force: force, onProgress: { [weak self] done in
            // Streamed off the verifier's task group — hop to the main actor to
            // update the published progress the banner reads. Clamp to the total.
            Task { @MainActor [weak self] in self?.aiProgress = (min(done, total), total) }
        })
        for (id, v) in verdicts { aiVerdicts[id] = v }
        // Sent-but-no-verdict ⇒ unchecked (honest "Not checked by AI" marker).
        for input in inputs {
            if verdicts[input.id] == nil { aiUnchecked.insert(input.id) }
            else { aiUnchecked.remove(input.id) }
        }
        syncEffectiveToInsights()
    }

    /// Verdict coverage for a photo's revealed findings — drives the banner.
    func aiCoverage(_ photo: PhotoResult) -> (checked: Int, total: Int) {
        guard let shown = shownByPhoto[photo.id], let revealed = revealedByPhoto[photo.id] else { return (0, 0) }
        var total = 0, checked = 0
        for idx in shown where revealed.indices.contains(idx) && !revealed[idx].matchText.isEmpty {
            total += 1
            if aiVerdicts[aiKey(photo, index: idx)] != nil { checked += 1 }
        }
        return (checked, total)
    }

    /// Whether a photo finding (by index) was sent but got no verdict.
    func aiIsUnchecked(_ photo: PhotoResult, index: Int) -> Bool {
        aiUnchecked.contains(aiKey(photo, index: index))
    }

    /// The revealed Finding for a photo index, if it is currently shown.
    func shownFinding(_ photo: PhotoResult, index: Int) -> Finding? {
        guard shownByPhoto[photo.id]?.contains(index) == true,
              let revealed = revealedByPhoto[photo.id],
              revealed.count == photo.findings.findings.count else { return nil }
        return revealed[index]
    }

    func anyShown(_ photo: PhotoResult) -> Bool {
        !(shownByPhoto[photo.id]?.isEmpty ?? true)
    }

    /// Drop the raw-value cache once nothing from this photo is displayed. Also
    /// drops that photo's AI verdicts (derived from the now-hidden raw values).
    private func clearIfNoneShown(_ photo: PhotoResult) {
        if shownByPhoto[photo.id]?.isEmpty ?? true {
            revealedByPhoto[photo.id] = nil
            let prefix = "\(photo.id.uuidString)#"
            for key in aiVerdicts.keys where key.hasPrefix(prefix) { aiVerdicts[key] = nil }
            aiUnchecked = aiUnchecked.filter { !$0.hasPrefix(prefix) }
        }
    }

    /// Drop ALL revealed raw values + AI verdicts (call on background / leaving the
    /// screen so no revealed secret or opinion is retained while suspended).
    ///
    /// DELIBERATELY NOT dropped: each `PhotoResult.ocrText`. The recognized text of
    /// every scanned photo stays in memory across backgrounding, because Rescan and
    /// Reveal both re-scan that exact string — see `rescan()` and the `ocrText`
    /// property. Wiping it here would make Rescan re-scan an empty string (there is
    /// no re-OCR fallback and no empty guard on that path), which would report every
    /// scanned photo as clean and write the lowered exposure to Insights.
    ///
    /// So this is a re-mask, not a purge: what leaves is the plaintext the USER asked
    /// to see plus the model's opinions about it. The OCR text itself is a retained
    /// memory-only exposure, bounded by the capture protections and by never being
    /// written to disk, and is recorded as such in docs/threat-model.md rather than
    /// described as wiped.
    func maskAll() {
        revealedByPhoto = [:]
        shownByPhoto = [:]
        aiVerdicts = [:]
        aiUnchecked = []
    }

    #if DEBUG
    // MARK: - UI-test seed

    /// Populate the scanner with genuine results WITHOUT the out-of-process
    /// PhotosPicker (which XCUITest cannot drive), so the photo flow — including
    /// the "results show, not Home" regression and the Reveal path — is testable.
    ///
    /// It runs the REAL engine pipeline over canned OCR text (bypassing only OCR
    /// and the picker), so findings match exactly what Reveal re-scans; and it
    /// flips `isScanning` true→false so PhotoScanView's completion path (dashboard
    /// present, Insights record, badge/widget) fires exactly as in production.
    /// Compiled out of Release entirely — driven by the `-seedPhotos` launch arg.
    func seedDebugResults() {
        guard !isScanning, results.isEmpty else { return }
        isScanning = true
        progress = 0
        scannedCount = 0
        noTextCount = 0
        let checks = self.checks
        let policy = self.policy
        // Canned OCR text per synthetic photo. These are AWS-reserved documentation
        // example values (same as seed-sim-testdata.sh) plus obvious card/SSN
        // patterns, so several validators fire deterministically.
        let seeds: [(label: String, text: String)] = [
            ("Photo 1", "AWS access key AKIAIOSFODNN7EXAMPLE\ncard 4111 1111 1111 1111\n"), // pragma: allowlist secret
            ("Photo 2", "email jordan@example.com\nphone 206-555-0143\nSSN 123-45-6789\n"),
        ]
        Task {
            var collected: [PhotoResult] = []
            for (label, text) in seeds {
                let identity = "photo:\(Self.stableHash(text))"
                let result = await Task.detached(priority: .userInitiated) {
                    Self.scanExtractedText(text, identity: identity, label: label, checks: checks)
                }.value
                if var r = result {
                    r = policy.apply(to: r)
                    if r.findingCount > 0 {
                        collected.append(PhotoResult(label: label,
                                                     image: Self.placeholderImage(text: text),
                                                     findings: r, ocrText: text,
                                                     assetIdentifier: nil))
                    }
                }
            }
            self.results = collected
            self.scannedCount = seeds.count
            self.noTextCount = 0
            self.progress = 1
            self.isScanning = false
        }
    }

    /// A stand-in "screenshot" for seeded results (no photo-library access):
    /// the SAME text the seed scans, drawn on a light card.
    ///
    /// This used to be a blank grey square, which was indistinguishable from an
    /// image that failed to load — the thumbnail and the detail's source image
    /// both looked broken, so neither could be sanity-checked by eye. Drawing the
    /// text makes the fixture look like the screenshot it stands in for.
    private static func placeholderImage(text: String = "") -> PlatformImage {
        // Landscape, like a real screenshot — a square hid the aspect-fit behavior.
        let size = CGSize(width: 480, height: 300)
        let inset = CGRect(x: 20, y: 16, width: size.width - 40, height: size.height - 32)
        let body = text.isEmpty ? "Ferret Scan sample" : text
        #if canImport(UIKit)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.secondarySystemBackground.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            (body as NSString).draw(in: inset, withAttributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 20, weight: .regular),
                .foregroundColor: UIColor.label,
            ])
        }
        #else
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.textBackgroundColor.setFill()
        NSRect(origin: .zero, size: size).fill()
        (body as NSString).draw(in: inset, withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 20, weight: .regular),
            .foregroundColor: NSColor.textColor,
        ])
        image.unlockFocus()
        return image
        #endif
    }
    #endif


    // MARK: - Pipeline

    /// Returns the findings plus the exact OCR text they came from, so Reveal
    /// can re-scan that same text (deterministic — no re-OCR drift).
    ///
    /// The findings' `path` is a CONTENT identity (`photo:<hash of OCR text>`),
    /// not the display label — so distinct photos never collide in the Insights
    /// dedup, and re-scanning the same image correctly dedups. `label` is only
    /// the human-facing name ("Photo 1").
    ///
    /// OCR (the slow step, seconds per image) is cached per image-bytes hash in
    /// the session-only PhotoScanCache, so re-scanning the same photos skips
    /// straight to the engine. An empty cached string records "no text found"
    /// so textless photos also skip re-OCR. Content-keyed: an edited photo has
    /// different bytes → different hash → fresh OCR. The engine scan itself is
    /// NOT cached — detector settings can change between runs.
    private func ocrAndScan(cgImage: CGImage, imageData: Data, label: String, checks: [String],
                            sensitivity: FindingSensitivity) async -> (findings: FileFindings, text: String)? {
        let imgHash = await Task.detached(priority: .userInitiated) {
            PhotoScanCache.imageHash(imageData)
        }.value
        let text: String?
        if let cached = PhotoScanCache.shared.ocrText(forImageHash: imgHash) {
            text = cached.isEmpty ? nil : cached
        } else {
            text = await Task.detached(priority: .userInitiated) {
                Self.recognizeText(in: cgImage)
            }.value
            PhotoScanCache.shared.storeOCRText(text ?? "", forImageHash: imgHash)
        }
        guard let text, !text.isEmpty else { return nil }

        let identity = "photo:\(Self.stableHash(text))"
        let result = await Task.detached(priority: .userInitiated) {
            Self.scanExtractedText(text, identity: identity, label: label, checks: checks)
        }.value
        guard var r = result else { return nil }
        r = policy.apply(to: r)
        return (findings: r, text: text)
    }

    /// Deterministic content hash (stable across launches, unlike Hasher).
    nonisolated private static func stableHash(_ s: String) -> String {
        var h: UInt64 = 14695981039346656037   // FNV-1a 64-bit offset basis
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }

    // MARK: - OCR (Vision)

    nonisolated private static func recognizeText(in cgImage: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false // literal text: don't "fix" numbers

        let handler = VNImageRequestHandler(cgImage: cgImage)
        guard (try? handler.perform([request])) != nil,
              let observations = request.results else { return nil }

        // Keep the observation beside its text, and DO NOT compact.
        //
        // This was `observations.compactMap { ...string }`, which silently dropped any
        // observation with no candidate. Two consequences, one of them a live bug:
        //
        // 1. LINE NUMBERS DRIFT. The engine reports a finding's `line` as a position in the
        //    joined text, and the app shows that number. After a dropped observation, line N
        //    of the text is observation N+1 on screen — so a photo finding pointed at a
        //    different visual line than the user would count.
        // 2. A future consumer that needs the on-image REGION of a finding (Vision gives a
        //    normalized `boundingBox` per observation, and even per substring) has no way to
        //    get from a line number back to an observation.
        //
        // Substituting a placeholder for a candidate-less observation keeps index N of the
        // text aligned with index N of `observations` for the whole image. The regions
        // themselves are deliberately NOT stored: they are re-derivable by re-running OCR on
        // the asset, whereas this alignment is a property of how the text is built and would
        // be wrong forever if it were lost here.
        let recognized: [(text: String, observation: VNRecognizedTextObservation)] =
            observations.map { ($0.topCandidates(1).first?.string ?? "", $0) }
        guard recognized.contains(where: { !$0.text.isEmpty }) else { return nil }
        return recognized.map(\.text).joined(separator: "\n")
    }

    // MARK: - Scratch-file scan (same lifecycle as file scans)

    nonisolated private static func scanExtractedText(
        _ text: String, identity: String, label: String, checks: [String], showMatch: Bool = false
    ) -> FileFindings? {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scan-ocr-\(UUID().uuidString)", isDirectory: true)
        let file = dir.appendingPathComponent("\(label).txt")
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            // Same at-rest hardening as FileMaterializer copies.
            FileProtection.harden(directory: dir, file: file)
        } catch {
            return nil
        }

        guard let r = Scanner.scan(paths: [file.path], checks: checks, showMatch: showMatch).first else { return nil }
        // `path` = content identity (for dedup); `name` = display label.
        //
        // `relabelled`, not a hand-rebuild. This site was the SIXTH in the codebase to list
        // FileFindings' fields by hand, and like the other five it dropped the ones added
        // after it was written — `incompleteReason` and `notExamined` — so a photo whose text
        // extraction was partial reported no coverage caveat at all.
        return r.relabelled(path: identity, name: label)
    }
}
