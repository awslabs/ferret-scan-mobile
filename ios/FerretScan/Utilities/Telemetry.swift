// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
#if canImport(TelemetryDeck)
import TelemetryDeck
#endif

/// Anonymous usage telemetry (TelemetryDeck) — the ONE sanctioned network
/// exception to the on-device-only invariant (SPEC §7.1), and it is structurally
/// incapable of carrying scan content:
///
/// - Signals are a **closed enum** — call sites cannot invent event names.
/// - Parameters are **typed and bucketed** — counts are coarsened into range
///   buckets ("10-99"), booleans become "true"/"false", and there is NO API that
///   accepts a free-form string. File names, paths, finding values, masked
///   shapes, OCR text, and engine error messages can never be sent because no
///   parameter type can hold them.
/// - TelemetryDeck itself is anonymous by design: the user identifier is
///   double-hashed, no IP addresses are stored, no cross-app tracking.
///   (https://telemetrydeck.com/privacy)
///
/// Dormant until configured: reads the App ID from Info.plist key
/// `TelemetryDeckAppID` — when that value is not a usable App ID (absent, empty,
/// the all-zeros template placeholder, or not a UUID — e.g. local builds, CI,
/// forks), every call is a no-op and the SDK is never initialized, so no
/// connection is ever attempted. See `isConfiguredAppID`. DEBUG builds and UI
/// tests send to TelemetryDeck's test mode / nothing at all.
enum Telemetry {

    /// The closed set of events the app may report. Add cases here (with review)
    /// rather than ever exposing a raw-string send.
    enum Event: String {
        case appLaunched            = "App.launched"
        case folderScanCompleted    = "Scan.folder.completed"
        case photoScanCompleted     = "Scan.photo.completed"
        case revealUsed             = "Findings.revealUsed"
        case aiSecondOpinionUsed    = "AI.secondOpinionUsed"
        case reportExported         = "Report.exported"
        case scanError              = "Scan.error"
        case scanCancelled          = "Scan.cancelled"
    }

    /// Counts are never sent exactly — they are collapsed into a coarse range
    /// ("bucket") first. Rationale: even though the device is pseudonymously
    /// identified, an EXACT count ("this device holds 1,847 files, 23 SSNs")
    /// builds a precise dossier of the user's private-data footprint and is a
    /// high-entropy value that could be correlated against an external dataset.
    /// A range keeps the analytics insight ("most scans find nothing", "most
    /// folders are small") while discarding that precision.
    ///
    /// Two tiers, because identification risk tracks how RARE a value is, and
    /// small counts are common (safe to report finely) while large counts are
    /// rare (must stay coarse):
    ///
    /// - `.behavioral` — for low-sensitivity activity counts (files, photos
    ///   scanned). Fine at the bottom (exact 1–5 is common and useful signal),
    ///   coarsening upward, with an unbounded catch-all top bucket.
    /// - `.sensitive` — for counts that describe the user's actual sensitive-data
    ///   footprint (findings, high-risk). Deliberately coarser: the valuable,
    ///   low-risk insight is "0 vs 1 vs a few vs many", never "exactly how many
    ///   SSNs you have".
    enum Bucket {
        static func behavioral(_ n: Int) -> String {
            switch n {
            case ..<0: return "0"
            case 0...5: return String(n)          // exact 0,1,2,3,4,5
            case 6...10: return "6-10"
            case 11...25: return "11-25"
            case 26...50: return "26-50"
            case 51...100: return "51-100"
            case 101...500: return "101-500"
            // Ranges continue up through large folders so "power user with
            // 50k files" is distinguishable from "600 files" (large-folder
            // performance signal) — still ranges, never an exact count.
            case 501...1_000: return "501-1000"
            case 1_001...5_000: return "1001-5000"
            case 5_001...25_000: return "5001-25000"
            case 25_001...100_000: return "25001-100000"
            default: return "100000+"             // unbounded catch-all
            }
        }

        static func sensitive(_ n: Int) -> String {
            switch n {
            case ..<1: return "0"
            case 1: return "1"
            case 2: return "2"
            case 3...5: return "3-5"
            case 6...10: return "6-10"
            case 11...25: return "11-25"
            case 26...100: return "26-100"
            default: return "100+"                // unbounded catch-all
            }
        }
    }

    /// Wall-clock duration of a scan, coarsened. Never sent as milliseconds.
    enum DurationBucket: String {
        case sub1s = "<1s", oneToFive = "1-5s", fiveToThirty = "5-30s"
        case thirtyToTwoMin = "30-120s", overTwoMin = "120s+"

        init(seconds: Double) {
            switch seconds {
            case ..<1: self = .sub1s
            case ..<5: self = .oneToFive
            case ..<30: self = .fiveToThirty
            case ..<120: self = .thirtyToTwoMin
            default: self = .overTwoMin
            }
        }
    }

    /// Why the on-device AI second opinion is / isn't available on this device —
    /// mirrors AICapability (which is Equatable with no rawValue). Explicit
    /// mapping so a localized `.explanation` string can never leak onto the wire.
    enum AICap: String {
        case available, unsupportedOS, deviceNotEligible
        case appleIntelligenceNotEnabled, modelNotReady, unavailableOther

        init(_ c: AICapability) {
            switch c {
            case .available: self = .available
            case .unsupportedOS: self = .unsupportedOS
            case .deviceNotEligible: self = .deviceNotEligible
            case .appleIntelligenceNotEnabled: self = .appleIntelligenceNotEnabled
            case .modelNotReady: self = .modelNotReady
            case .unavailableOther: self = .unavailableOther
            }
        }
    }

    /// The strongest confidence band present in a scan's findings — `none` means
    /// a clean scan. Tells us whether detection is landing without any counts.
    enum Band: String { case none, low, medium, high }

    /// Coarse fraction of detectors the user has enabled (config posture). A
    /// closed set of buckets so the exact toggle combination — a ~19-bit
    /// quasi-identifier of the user's sensitivity priorities — never leaves.
    enum FractionBucket: String {
        case none, minimal, few, half, most, all

        init(enabled: Int, total: Int) {
            guard total > 0 else { self = .none; return }
            switch Double(enabled) / Double(total) {
            case ..<0.001: self = .none
            case ..<0.25:  self = .minimal
            case ..<0.50:  self = .few
            case ..<0.75:  self = .half
            case ..<1.0:   self = .most
            default:       self = .all
            }
        }
    }

    /// Coarse file-type categories, mapped from a file EXTENSION on-device. Only
    /// the category ever leaves the device — never the raw extension or name.
    /// Presence-only in telemetry (which categories were scanned), never counts.
    enum FileCategory: String {
        case image, pdf, document, spreadsheet, code, archive, other

        init(ext: String) {
            switch ext.lowercased() {
            case ".pdf": self = .pdf
            case ".doc", ".docx", ".odt", ".rtf", ".txt", ".md", ".pages":
                self = .document
            case ".xls", ".xlsx", ".ods", ".csv", ".tsv", ".numbers":
                self = .spreadsheet
            case ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".tif", ".tiff",
                 ".heic", ".heif", ".webp", ".cr2", ".nef", ".arw", ".raw":
                self = .image
            case ".zip", ".tar", ".gz", ".7z", ".rar":
                self = .archive
            case ".swift", ".go", ".py", ".js", ".ts", ".java", ".kt", ".c",
                 ".cpp", ".h", ".rb", ".rs", ".sh", ".json", ".yaml", ".yml",
                 ".xml", ".html", ".sql", ".env", ".toml", ".ini", ".conf":
                self = .code
            default: self = .other
            }
        }
    }

    /// The only parameter payload shape: fixed keys, bucketed/enum values, or a
    /// closed `Choice`. Deliberately NO String-typed case — every categorical
    /// value is a concrete closed enum's rawValue, so file names, paths,
    /// extensions, values, and error text remain inexpressible.
    enum Param {
        case count(_ key: CountKey, Int)      // bucketed before sending
        case flag(_ key: FlagKey, Bool)
        case choice(Choice)                   // the only categorical carrier

        enum CountKey: String {
            case files, findings, high, medium, low, photos
            case aiUpRanked, aiDownRanked, aiUnchanged
            case distinctValidatorTypes
        }
        enum FlagKey: String {
            case hadFindings, aiAvailable, pdf, csv
            case firstScan, firstLaunch
            case scannedImages, scannedPdf, scannedDocument
            case scannedSpreadsheet, scannedCode
        }

        /// Sealed set of explicitly-allowed (key, closed-value) pairings. Adding
        /// a categorical dimension means adding a case here — a reviewable edit
        /// to the choke point. No case can hold a free-form/derived string.
        enum Choice {
            case aiCapability(AICap)
            case scanDuration(DurationBucket)
            case topBand(Band)
            case detectorsEnabled(FractionBucket)

            var keyValue: (String, String) {
                switch self {
                case .aiCapability(let c): return ("aiCapability", c.rawValue)
                case .scanDuration(let d): return ("scanDuration", d.rawValue)
                case .topBand(let b):      return ("topBand", b.rawValue)
                case .detectorsEnabled(let f): return ("detectorsEnabled", f.rawValue)
                }
            }
        }

        var keyValue: (String, String) {
            switch self {
            case .count(let key, let n):
                // Sensitive-data counts use the conservative tier; activity
                // counts use the fine behavioral tier.
                switch key {
                case .findings, .high, .medium, .low,
                     .aiUpRanked, .aiDownRanked, .aiUnchanged,
                     .distinctValidatorTypes:
                    return (key.rawValue, Bucket.sensitive(n))
                case .files, .photos:
                    return (key.rawValue, Bucket.behavioral(n))
                }
            case .flag(let key, let b): return (key.rawValue, b ? "true" : "false")
            case .choice(let c): return c.keyValue
            }
        }
    }

    /// Fixed salt for the user identifier. TelemetryDeck derives the anonymous
    /// per-install user as `sha256(identifierForVendor + salt)`. Setting a salt:
    ///   - makes the identifier **app-specific** — without it, `sha256(IDFV)` is
    ///     the same value any TelemetryDeck app would compute for this device, so
    ///     the ID could be correlated across apps. The salt breaks that link.
    ///   - keeps per-device identity **stable** (unique-user / device / retention
    ///     counts are unaffected): the salt is a fixed constant, so the same
    ///     device always hashes to the same user.
    ///
    /// NOT a secret — it is baked into the shipped binary and only ever used
    /// locally to compute the hash; the raw salt is never transmitted (only the
    /// resulting hash leaves the device). It is committed on purpose so every
    /// install uses the identical value.
    ///
    /// ⚠️ NEVER CHANGE THIS after telemetry has shipped. Changing the salt
    /// re-hashes every device to a new identity — a one-time reset of all
    /// unique-user and retention metrics. (Safe to set now, pre-launch.)
    ///
    /// macOS uses a DIFFERENT committed constant — a deliberately separate
    /// install-id space per platform, following the Android precedent (SPEC
    /// §2.14). Events, parameter keys, and bucket boundaries stay byte-identical
    /// so one dashboard compares platforms.
    #if os(macOS)
    private static let userSalt = "iBivsYRpfUYcvtVEmHVsL78ACSyLuoyj4CBlYGhaDW9uGjqE7sEaVmpg7YoP"
    #else
    private static let userSalt = "TcO9ObJGe7OfJfoVoXRq2hBcDeVofh3MCmnJwtz3rRPYevj573LZ1gSFHnaycmRi"
    #endif

    #if os(macOS)
    /// Per-install identifier for macOS. `identifierForVendor` is UIKit-only, and
    /// the hardware serial / host UUID are cross-app correlatable — so mint a
    /// random UUID once into UserDefaults instead. Same per-install semantics as
    /// IDFV (survives updates, resets on app-data removal), best privacy.
    private static func installID() -> String {
        let key = "telemetry.installID"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }
    #endif

    /// True once configure() found an App ID and initialized the SDK.
    private(set) static var isActive = false

    /// The all-zeros value in `ios/Config/Local.xcconfig.example`, which the setup
    /// instructions tell developers to copy. `Base.xcconfig` includes that file
    /// unconditionally, so an unedited copy OVERRIDES the empty default and gets
    /// baked into Info.plist — meaning "any non-empty string" was never a safe test
    /// for "configured". Android neutralizes the same constant in build.gradle.kts;
    /// iOS did not, so the two platforms disagreed and only one honoured the
    /// documented dormant-by-default posture (SPEC §2.14).
    private static let placeholderAppID = "00000000-0000-0000-0000-000000000000"

    /// Whether an Info.plist App ID means "configured", i.e. may initialize the SDK.
    ///
    /// Fails CLOSED — anything not recognizably a real App ID leaves the app
    /// dormant. For this product that asymmetry is the whole point: silently sending
    /// nothing costs a metric, silently sending something breaks the premise that
    /// nothing leaves the device.
    ///
    /// Rejects two classes. The exact template placeholder is the one that actually
    /// happens (copy the example, forget to edit it). The UUID check is broader than
    /// Android's build-time equality test *on purpose*: it also catches a stand-in
    /// like "TODO" or a truncated paste, which would otherwise initialize the SDK on
    /// a value that cannot be valid. The cost of being stricter than Android is a
    /// non-UUID real App ID going dormant — acceptable, because TelemetryDeck issues
    /// UUIDs and both release lanes already verify the shipped plist value.
    ///
    /// A separate function rather than inline in `configure()` because `configure()`
    /// self-guards under XCTest (it must never send from a test), so the decision is
    /// unreachable there and would go untested inline.
    static func isConfiguredAppID(_ appID: String?) -> Bool {
        guard let appID, !appID.isEmpty,
              appID != placeholderAppID,
              UUID(uuidString: appID) != nil else { return false }
        return true
    }

    /// Call once at app launch. No-ops (SDK never initialized, no connection
    /// attempted) when no usable App ID is configured — absent, empty, the template
    /// placeholder, or not a UUID — or when running tests.
    static func configure() {
        #if canImport(TelemetryDeck)
        guard !isActive else { return }
        guard let appID = Bundle.main.object(forInfoDictionaryKey: "TelemetryDeckAppID") as? String,
              isConfiguredAppID(appID) else { return }
        // UI tests / unit tests must never send.
        let env = ProcessInfo.processInfo.environment
        guard env["XCTestConfigurationFilePath"] == nil,
              !ProcessInfo.processInfo.arguments.contains("-noTelemetry") else { return }

        let config = TelemetryDeck.Config(appID: appID, salt: userSalt)
        #if os(macOS)
        // No identifierForVendor on macOS: pin the anonymous per-install user to
        // a stored random UUID (hashed with the mac salt exactly like IDFV is on
        // iOS — only the salted hash ever leaves the device).
        config.defaultUser = installID()
        #endif
        #if DEBUG
        config.testMode = true   // signals land in TelemetryDeck's Test Mode view
        #endif
        TelemetryDeck.initialize(config: config)
        isActive = true
        #endif
    }

    /// Report an event. Compiles to a no-op when the SDK isn't linked; does
    /// nothing at runtime until configure() has activated.
    static func send(_ event: Event, _ params: [Param] = []) {
        #if canImport(TelemetryDeck)
        guard isActive else { return }
        var payload: [String: String] = [:]
        for p in params {
            let (k, v) = p.keyValue
            payload[k] = v
        }
        TelemetryDeck.signal(event.rawValue, parameters: payload)
        #endif
    }

    // MARK: - Derived-metric helpers (all output is enum/bucket/bool only)

    private enum StateKeys {
        static let hasLaunched = "telemetry.hasLaunchedBefore"
        static let hasScanned = "telemetry.hasCompletedScanBefore"
    }

    /// True exactly once — on the first process launch that reaches here. Backed
    /// by UserDefaults so it survives relaunches. Used for the activation funnel.
    static func markFirstLaunchIfNeeded() -> Bool {
        let d = UserDefaults.standard
        if d.bool(forKey: StateKeys.hasLaunched) { return false }
        d.set(true, forKey: StateKeys.hasLaunched)
        return true
    }

    /// True exactly once — on the first completed scan ever. Answers "is the
    /// first scan an aha or a dud" when paired with `.hadFindings`.
    static func markFirstScanIfNeeded() -> Bool {
        let d = UserDefaults.standard
        if d.bool(forKey: StateKeys.hasScanned) { return false }
        d.set(true, forKey: StateKeys.hasScanned)
        return true
    }

    /// Strongest confidence band present — `none` = a clean scan.
    static func topBand(high: Int, medium: Int, low: Int) -> Band {
        if high > 0 { return .high }
        if medium > 0 { return .medium }
        if low > 0 { return .low }
        return .none
    }

    /// Presence-only flags for the coarse file-type categories in a scanned set.
    /// Never counts (which would map footprint→type); archive/other are omitted
    /// as low-signal. Derived from extensions on-device; only the booleans send.
    static func fileCategoryFlags(exts: [String]) -> [Param] {
        let cats = Set(exts.map { FileCategory(ext: $0) })
        return [
            .flag(.scannedImages, cats.contains(.image)),
            .flag(.scannedPdf, cats.contains(.pdf)),
            .flag(.scannedDocument, cats.contains(.document)),
            .flag(.scannedSpreadsheet, cats.contains(.spreadsheet)),
            .flag(.scannedCode, cats.contains(.code)),
        ]
    }

    /// How many DISTINCT validators produced at least one finding in a scan —
    /// the *breadth* of detection, never *which* validators. Reported as a single
    /// sensitive-tier bucketed count. This deliberately does NOT send per-
    /// validator tokens: emitting one signal per fired validator, bound to the
    /// stable install id, would let the backend reconstruct the exact SET of
    /// sensitive-data categories a device holds (a content-derived footprint).
    /// A bucketed breadth count reveals "found 1 vs a few vs many kinds" without
    /// naming any category.
    static func distinctValidatorCount(in files: some Sequence<FileFindings>) -> Int {
        var seen = Set<String>()
        for file in files {
            for finding in file.findings where !finding.validator.isEmpty {
                seen.insert(finding.validator)
            }
        }
        return seen.count
    }

    /// Config-posture: which coarse fraction of detectors the user has enabled.
    /// Reads the persisted disabled-set (opt-out model) + the engine's validator
    /// count directly, so it can be reported at launch without a ScanSettings
    /// instance. Config choice, not scan content.
    static func detectorsEnabledBucket() -> FractionBucket {
        let total = Scanner.availableChecks().count
        let disabled = (UserDefaults.standard.stringArray(forKey: ScanSettings.Keys.disabled) ?? []).count
        return FractionBucket(enabled: max(0, total - disabled), total: total)
    }
}
