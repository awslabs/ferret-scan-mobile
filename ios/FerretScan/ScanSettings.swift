// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftUI

/// User-configurable scan options, persisted across launches via UserDefaults.
///
/// The list of validators comes from the engine (Scanner.availableChecks) so it
/// never drifts from what ferret-scan actually supports.
@MainActor
final class ScanSettings: ObservableObject {
    /// Validator IDs the user has turned OFF. Empty = every validator runs.
    /// Storing the *disabled* set means new validators added to the engine are
    /// enabled by default (opt-out), which matches the CLI's "all" default.
    @Published var disabledChecks: Set<String> {
        didSet { defaults.set(Array(disabledChecks), forKey: Keys.disabled) }
    }

    /// Walk subfolders when finding documents.
    @Published var recursive: Bool {
        didSet { defaults.set(recursive, forKey: Keys.recursive) }
    }

    /// Include hidden (dot) files when finding documents.
    @Published var includeHidden: Bool {
        didSet { defaults.set(includeHidden, forKey: Keys.includeHidden) }
    }

    /// How much to report. See `FindingSensitivity`.
    @Published var sensitivity: FindingSensitivity {
        didSet { defaults.set(sensitivity.rawValue, forKey: Keys.sensitivity) }
    }

    /// Whether ANY confidence band is being withheld.
    ///
    /// Was a stored @Published Bool and the app's only sensitivity control. Now derived, so
    /// the two can never disagree. Every former call site was migrated to `sensitivity`
    /// itself (a Bool cannot distinguish high-only from balanced), so this survives only as
    /// a convenience predicate — `coverageCaveat` and anything else that just needs to know
    /// "is this scan narrowed at all".
    var hideLowConfidence: Bool { sensitivity != .everything }


    /// ON by default. When true, a security-scoped bookmark is stored for every folder
    /// the user grants, so they can be re-opened on the next launch without a re-pick;
    /// when false the picked folders are forgotten on each launch and the app opens on
    /// "choose a folder".
    ///
    /// This was deliberately OFF ("privacy-first") and was flipped on purpose, so the
    /// reasoning matters. iOS gives an app no way to enumerate Downloads, iCloud Drive
    /// or anything else outside its container — a user-granted folder is the ONLY
    /// route. With no persisted grant, a one-tap "scan my device" is impossible: every
    /// scan would begin with a document picker. Forgetting the grant did not reduce
    /// what the app could read while running; it only forced the user to re-authorize
    /// the same folder repeatedly, and the likely outcome of that friction is people
    /// not scanning at all.
    ///
    /// What actually protects the user is unchanged: the bookmark is a scoped grant
    /// the user chose, revocable by turning this off (which deletes it), it grants no
    /// access to anything they did not pick, and nothing scanned leaves the device.
    ///
    /// `object(forKey:) as? Bool ?? true`, not `bool(forKey:)` — anyone who
    /// explicitly turned this OFF under the old default keeps their choice; only an
    /// unset value becomes true.
    @Published var rememberLastFolder: Bool {
        didSet { defaults.set(rememberLastFolder, forKey: Keys.rememberFolder) }
    }

    /// How many of the most recent photos a device scan examines.
    ///
    /// Bounded by default because a full-library OCR pass is minutes of Vision work and
    /// real battery on a phone with thousands of images, while the risk is heavily
    /// front-loaded — a screenshotted login from last week, not a holiday photo from
    /// 2015. `PhotoLibraryAccess.scanAllLimit` means no bound, chosen explicitly.
    @Published var photoScanLimit: Int {
        didSet { defaults.set(photoScanLimit, forKey: Keys.photoScanLimit) }
    }

    /// Scan reminder enabled.
    @Published var reminderEnabled: Bool {
        didSet { defaults.set(reminderEnabled, forKey: Keys.reminderEnabled) }
    }

    /// Reminder interval in days (7, 14, or 30).
    @Published var reminderDays: Int {
        didSet { defaults.set(reminderDays, forKey: Keys.reminderDays) }
    }

    /// Date of last completed scan (for reminder scheduling).
    @Published var lastScanDate: Date? {
        didSet { defaults.set(lastScanDate, forKey: Keys.lastScanDate) }
    }

    /// App appearance: System (default), Light, or Dark.
    @Published var theme: AppTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    /// How long a copied finding value lingers on the system clipboard before it
    /// auto-expires, in seconds. 0 = keep until overwritten (no expiry). Default
    /// 60s — copying a raw value is convenient but shouldn't sit on the pasteboard
    /// (readable by other apps / Universal Clipboard) indefinitely.
    @Published var clipboardClearSeconds: Int {
        didSet { defaults.set(clipboardClearSeconds, forKey: Keys.clipboardClear) }
    }

    /// Whether the on-device AI second-opinion feature is offered (only meaningful
    /// on devices that support it — see AIVerifier.capability). Defaults on.
    /// When off, scans are NOT written to the persistent Insights history — a
    /// privacy opt-out (default on). Enforced preventively at the recordScan call
    /// sites, so nothing is persisted rather than persisted-then-deleted.
    @Published var saveScanHistory: Bool {
        didSet { defaults.set(saveScanHistory, forKey: Keys.saveScanHistory) }
    }

    @Published var aiSecondOpinionEnabled: Bool {
        didSet { defaults.set(aiSecondOpinionEnabled, forKey: Keys.aiSecondOpinion) }
    }

    /// macOS-only display preference: whether the exposure count badges the Dock
    /// icon (default on). Display-only — the underlying number and its
    /// "cumulative until resolved" semantics are untouched. Persisted on all
    /// platforms; only the Mac Settings surface renders the toggle.
    @Published var showDockBadge: Bool {
        didSet { defaults.set(showDockBadge, forKey: Keys.showDockBadge) }
    }

    /// The full list of validator IDs the engine supports (sorted).
    let allChecks: [String]

    private let defaults: UserDefaults
    /// UserDefaults keys. Internal (not private) so views that read a setting
    /// directly (e.g. FindingViews, PhotoOCRScanner) reference the constant instead
    /// of re-spelling the raw string — a typo there would silently fall back to the
    /// default value.
    enum Keys {
        static let disabled = "disabledChecks"
        static let recursive = "recursive"
        static let includeHidden = "includeHidden"
        static let hideLow = "hideLowConfidence"        // legacy, migration source only
        static let sensitivity = "findingSensitivity"
        static let rememberFolder = "rememberLastFolder"
        static let photoScanLimit = "photoScanLimit"
        static let reminderEnabled = "reminderEnabled"
        static let reminderDays = "reminderDays"
        static let lastScanDate = "lastScanDate"
        static let theme = "appTheme"
        static let clipboardClear = "clipboardClearSeconds"
        static let aiSecondOpinion = "aiSecondOpinionEnabled"
        static let saveScanHistory = "saveScanHistory"
        /// Legacy single bookmark (one `Data`). Read once and migrated into
        /// `folderBookmarks`; never written again.
        static let folderBookmark = "lastFolderBookmark"
        /// The granted folders, oldest first, as an array of bookmark `Data`.
        static let folderBookmarks = "folderBookmarks"
        static let showDockBadge = "showDockBadge"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.allChecks = Scanner.availableChecks()
        self.disabledChecks = Set(defaults.stringArray(forKey: Keys.disabled) ?? [])
        // Default recursive = true; only override if the user set it before.
        self.recursive = defaults.object(forKey: Keys.recursive) as? Bool ?? true
        self.includeHidden = defaults.bool(forKey: Keys.includeHidden)
        // Migration. A stored level wins. Otherwise, if the user had ever touched the old
        // toggle, PRESERVE what they were seeing — quietly dropping the medium band from
        // someone's existing scans would hide findings they had already been shown, which
        // is the one outcome a scanner must not produce silently. Only a genuinely fresh
        // install gets the new quieter default.
        if let raw = defaults.string(forKey: Keys.sensitivity),
           let stored = FindingSensitivity(rawValue: raw) {
            self.sensitivity = stored
        } else if defaults.object(forKey: Keys.hideLow) != nil {
            self.sensitivity = defaults.bool(forKey: Keys.hideLow) ? .balanced : .everything
        } else if defaults.object(forKey: Keys.lastScanDate) != nil {
            // An EXISTING user who never opened Settings. The `hideLow` key is only written
            // when the old toggle was touched, so "no key" conflated a brand-new install with
            // someone who had been scanning for months on the old default (lows shown). They
            // would have opened the app to find the medium AND low bands silently gone from
            // results they had already reviewed — the exact outcome the branch above exists to
            // prevent, reached by a different route.
            //
            // `lastScanDate` is the marker because it is only ever written after a completed
            // scan, so its presence means the app has produced results for this user before.
            self.sensitivity = .everything
        } else {
            // Genuinely fresh install: no stored level, no old toggle, no scan history.
            self.sensitivity = .highOnly
        }
        self.rememberLastFolder = defaults.object(forKey: Keys.rememberFolder) as? Bool ?? true
        self.photoScanLimit = (defaults.object(forKey: Keys.photoScanLimit) as? Int) ?? 200
        self.reminderEnabled = defaults.object(forKey: Keys.reminderEnabled) as? Bool ?? true
        self.reminderDays = (defaults.object(forKey: Keys.reminderDays) as? Int) ?? 14
        self.lastScanDate = defaults.object(forKey: Keys.lastScanDate) as? Date
        self.theme = AppTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .system
        self.clipboardClearSeconds = (defaults.object(forKey: Keys.clipboardClear) as? Int) ?? 60
        self.aiSecondOpinionEnabled = defaults.object(forKey: Keys.aiSecondOpinion) as? Bool ?? true
        self.saveScanHistory = defaults.object(forKey: Keys.saveScanHistory) as? Bool ?? true
        self.showDockBadge = defaults.object(forKey: Keys.showDockBadge) as? Bool ?? true
    }

    /// The enabled validator IDs to pass to the engine. Empty array means the
    /// engine default (all) — but if the user disabled some, we pass the
    /// explicit enabled subset.
    var enabledChecks: [String] {
        if disabledChecks.isEmpty { return [] } // [] => engine runs all
        return allChecks.filter { !disabledChecks.contains($0) }
    }

    var enabledCount: Int { allChecks.count - disabledChecks.count }

    /// True when the user has turned OFF every detector. `enabledChecks` can't
    /// express this — it returns [] for BOTH "nothing disabled" (engine runs all)
    /// AND "everything disabled" — and the engine treats an empty checks list as
    /// "run all". So without this flag, disabling every detector silently scans
    /// with ALL of them and reports a misleading verdict. The scan flow guards on
    /// this and refuses to scan instead. (`allChecks` non-empty avoids reading a
    /// not-yet-loaded validator list as "all disabled".)
    var allDetectorsDisabled: Bool { !allChecks.isEmpty && enabledCount == 0 }

    /// A short disclosure of how the scan was NARROWED, shown under a verdict so a
    /// partial scan never reads as a full one (e.g. "9 of N detectors · low-
    /// confidence hidden", where N = allChecks.count, the live engine validator
    /// count — never hardcoded). nil when the scan was full (all detectors on,
    /// nothing hidden). Mirrors Android's CoverageInfo.caveat.
    var coverageCaveat: String? {
        var parts: [String] = []
        if !allChecks.isEmpty && !disabledChecks.isEmpty {
            parts.append("\(enabledCount) of \(allChecks.count) detectors")
        }
        // Name the band(s) actually withheld. "low-confidence hidden" understated the
        // new default, which also withholds the MEDIUM band — a report that omits medium
        // findings while claiming only lows were hidden misrepresents its own coverage.
        switch sensitivity {
        case .highOnly: parts.append("high-risk findings only")
        case .balanced: parts.append("low-confidence hidden")
        case .everything: break
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func isEnabled(_ check: String) -> Bool { !disabledChecks.contains(check) }

    func setEnabled(_ check: String, _ enabled: Bool) {
        if enabled { disabledChecks.remove(check) } else { disabledChecks.insert(check) }
    }

    func enableAll() { disabledChecks.removeAll() }
    func disableAll() { disabledChecks = Set(allChecks) }

    // MARK: - Folder bookmarks (remembered folders)
    //
    // The app used to keep ONE bookmark (`lastFolderBookmark`): picking a second folder
    // silently replaced the first, and "Scan My Device" covered whichever folder was
    // picked last. iOS gives an app no way to discover Downloads, iCloud Drive or
    // anything else outside its container (issue #78), so the only way to cover more
    // of the device is to let the user grant several folders, once each, and keep
    // every grant. They are stored oldest first; the LAST entry is the most recently
    // granted or re-granted folder, which is what the single-folder callers
    // (`resolveBookmark()`, the macOS restore) still mean by "the folder".

    /// PLATFORM FORK (the only one in this file): iOS bookmarks are implicitly
    /// security-scoped, so `.minimalBookmark` suffices; the macOS App Sandbox
    /// requires the bookmark to be CREATED with `.withSecurityScope` — and
    /// RESOLVED with it below — or the remembered folder grants no access
    /// across launches (docs/macos-design.md §2.2).
    private static func bookmarkData(for url: URL) -> Data? {
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkCreationOptions = [.minimalBookmark]
        #endif
        return try? url.bookmarkData(options: options,
                                     includingResourceValuesForKeys: nil,
                                     relativeTo: nil)
    }

    private static func resolve(_ data: Data, isStale: inout Bool) -> URL? {
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkResolutionOptions = []
        #endif
        return try? URL(resolvingBookmarkData: data, options: options,
                        relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    /// The stored bookmarks, oldest first. Reads the legacy single key once and
    /// migrates it, so a user who had one remembered folder keeps it.
    private var folderBookmarks: [Data] {
        get {
            if let list = defaults.array(forKey: Keys.folderBookmarks) as? [Data] { return list }
            if let legacy = defaults.data(forKey: Keys.folderBookmark) {
                defaults.set([legacy], forKey: Keys.folderBookmarks)
                defaults.removeObject(forKey: Keys.folderBookmark)
                return [legacy]
            }
            return []
        }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: Keys.folderBookmarks)
            } else {
                defaults.set(newValue, forKey: Keys.folderBookmarks)
            }
            defaults.removeObject(forKey: Keys.folderBookmark)
        }
    }

    /// Two URLs name the same folder when their standardized paths match. Bookmark
    /// `Data` cannot be compared: two bookmarks for one folder differ byte for byte.
    private static func sameFolder(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.path == b.standardizedFileURL.path
    }

    /// Remember `url`: persist a security-scoped bookmark so the folder can be
    /// re-opened on the next launch. ADDS to the remembered folders; a folder that is
    /// already remembered is moved to the end (most recent) rather than duplicated.
    /// Only called when `rememberLastFolder` is on.
    func saveBookmark(for url: URL) {
        guard let data = Self.bookmarkData(for: url) else { return }
        var kept: [Data] = []
        for stored in folderBookmarks {
            var isStale = false
            guard let existing = Self.resolve(stored, isStale: &isStale) else { continue }  // dead: drop
            if !Self.sameFolder(existing, url) { kept.append(stored) }
        }
        kept.append(data)
        folderBookmarks = kept
    }

    /// Resolve every remembered folder to a security-scoped URL, oldest first.
    /// Empty when the setting is off or nothing is remembered. A bookmark that no
    /// longer resolves (folder deleted, volume gone, corrupt data) can never work
    /// again, so it is dropped here instead of kept forever; a stale one is
    /// re-created while its security scope is held.
    func resolveBookmarks() -> [URL] {
        guard rememberLastFolder else { return [] }
        let stored = folderBookmarks
        var urls: [URL] = []
        var kept: [Data] = []
        var changed = false
        for data in stored {
            var isStale = false
            guard let url = Self.resolve(data, isStale: &isStale) else {
                changed = true
                continue
            }
            if isStale {
                // Re-creating bookmark data needs the security scope to be active.
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let fresh = Self.bookmarkData(for: url) {
                    kept.append(fresh)
                    changed = true
                } else {
                    kept.append(data)
                }
            } else {
                kept.append(data)
            }
            urls.append(url)
        }
        if changed { folderBookmarks = kept }
        return urls
    }

    /// The most recently granted folder, or nil if none is remembered or the setting
    /// is off. Kept for the callers that still mean ONE folder: the macOS restore
    /// (its picker replaces the folder, so "most recent" is "the folder") and the
    /// quick-action check.
    func resolveBookmark() -> URL? {
        resolveBookmarks().last
    }

    /// Stop remembering one folder. The grant itself ends when the app drops the
    /// bookmark; the user can also revoke it in Settings > Privacy & Security >
    /// Files and Folders.
    func forgetBookmark(for url: URL) {
        var kept: [Data] = []
        for stored in folderBookmarks {
            var isStale = false
            guard let existing = Self.resolve(stored, isStale: &isStale) else { continue }
            if !Self.sameFolder(existing, url) { kept.append(stored) }
        }
        folderBookmarks = kept
    }

    /// Delete every stored bookmark and forget all folders.
    func forgetBookmark() {
        folderBookmarks = []
    }
}

/// Friendly display metadata for a validator ID.
enum CheckInfo {
    static func title(_ id: String) -> String {
        friendly[id]?.0 ?? id.replacingOccurrences(of: "_", with: " ").capitalized
    }
    static func subtitle(_ id: String) -> String { friendly[id]?.1 ?? "" }

    /// The detector description to ground the AI second opinion, resolved from a
    /// finding's `validator` (the COARSE validator ID, e.g. "CREDIT_CARD",
    /// "BANK_ACCOUNT", "METADATA") FIRST, then its fine-grained `type` as a
    /// fallback. The `friendly` map is keyed by coarse validator IDs, but the
    /// engine emits fine-grained `type`s (VISA/MASTERCARD, US_BANK_ACCOUNT,
    /// AUTHOR_INFO…), so looking up by `type` alone returned "" for exactly the
    /// card/metadata/bank findings — leaving the model ungrounded. Prefer the
    /// validator so the description is populated.
    static func detectorDescription(validator: String, type: String) -> String {
        let byValidator = subtitle(validator)
        if !byValidator.isEmpty { return byValidator }
        return subtitle(type)
    }
    /// True when this validator ID has an explicit curated title/subtitle entry
    /// (as opposed to falling back to an auto-generated title). Used by tests to
    /// guarantee every engine validator is given real display metadata.
    static func hasCuratedMetadata(_ id: String) -> Bool { friendly[id] != nil }
    /// A unique SF Symbol per validator — each ID maps to a distinct, meaningful
    /// glyph (no two validators share one, so the detector list reads at a glance).
    static func icon(_ id: String) -> String {
        switch id {
        case "SSN": return "person.text.rectangle"   // government ID card
        case "PASSPORT": return "airplane"            // international travel doc
        case "PERSON_NAME": return "person.fill"      // a person
        case "DRIVERS_LICENSE": return "menucard"     // license/ID card (distinct from VIN's car)
        case "CREDIT_CARD": return "creditcard"
        case "BANK_ACCOUNT": return "building.columns" // bank
        case "EMAIL": return "envelope"
        case "PHONE": return "phone"
        case "IP_ADDRESS": return "network"           // renders as a globe/network
        case "SECRETS": return "key"                  // keys/tokens
        case "OTP": return "lock.rotation"            // rotating 2FA code
        case "CLOUD_RESOURCES": return "cloud"
        case "SOCIAL_MEDIA": return "at"
        case "INTELLECTUAL_PROPERTY": return "c.circle" // copyright mark
        case "VIN": return "car"                      // vehicle
        case "METADATA": return "doc.text.magnifyingglass" // hidden doc info
        case "DATE_OF_BIRTH": return "birthday.cake"  // birth date
        case "MEDICAL_ID": return "cross.case"        // medical
        case "PHYSICAL_ADDRESS": return "mappin.and.ellipse" // a location
        case "NATIONAL_ID": return "globe.americas"     // Americas national IDs
        default: return "shield"
        }
    }

    private static let friendly: [String: (String, String)] = [
        "SSN": ("Social Security Numbers", "US SSNs like 123-45-6789"),
        "CREDIT_CARD": ("Credit Cards", "Visa, Mastercard, Amex, and more"),
        "EMAIL": ("Email Addresses", "name@example.com"),
        "PHONE": ("Phone Numbers", "US and international formats"),
        "IP_ADDRESS": ("IP Addresses", "IPv4 and IPv6"),
        "SECRETS": ("Secrets & API Keys", "AWS keys, tokens, passwords"),
        "CLOUD_RESOURCES": ("Cloud Resources", "Cloud account identifiers and storage names"),
        "PERSON_NAME": ("Person Names", "People’s first and last names"),
        "SOCIAL_MEDIA": ("Social Media", "Handles and profile URLs"),
        "INTELLECTUAL_PROPERTY": ("Intellectual Property", "Confidential / proprietary markers"),
        "VIN": ("Vehicle IDs", "The 17-character ID stamped on a car"),
        "PASSPORT": ("Passport Numbers", "International passport formats"),
        "METADATA": ("File Metadata", "EXIF, author, and document metadata"),
        "BANK_ACCOUNT": ("Bank Accounts", "IBAN, routing, SWIFT/BIC, account numbers"),
        "DATE_OF_BIRTH": ("Dates of Birth", "Birth dates in documents and records"),
        "DRIVERS_LICENSE": ("Driver’s Licenses", "US state license numbers"),
        "MEDICAL_ID": ("Medical IDs", "Health insurance & medical record numbers"),
        "OTP": ("One-Time Codes", "Two-factor (2FA) authenticator secrets and backup codes"),
        "PHYSICAL_ADDRESS": ("Physical Addresses", "US street, PO box, rural/military"),
        "NATIONAL_ID": ("National IDs", "Brazil CPF, Chile RUT, Argentina CUIL, Canada SIN, Mexico CURP"),
    ]
}
