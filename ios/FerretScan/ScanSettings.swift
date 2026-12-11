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
        /// Legacy list of bookmark `Data`, oldest first. Read once and migrated into
        /// `scanPlaces`; never written again.
        static let folderBookmarks = "folderBookmarks"
        /// The remembered places: JSON-encoded `[PlaceRecord]` (Places.swift).
        static let scanPlaces = "scanPlaces"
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
        let storedLevel = defaults.string(forKey: Keys.sensitivity)
            .flatMap { FindingSensitivity(rawValue: $0) }
        let level: FindingSensitivity
        if let storedLevel {
            level = storedLevel
        } else if defaults.object(forKey: Keys.hideLow) != nil {
            level = defaults.bool(forKey: Keys.hideLow) ? .balanced : .everything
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
            level = .everything
        } else {
            // Genuinely fresh install: no stored level, no old toggle, no scan history.
            level = .highOnly
        }
        self.sensitivity = level
        // Keep what was just worked out, once. A property's `didSet` does not run for the
        // value `init` gives it, so nothing was stored until the Report picker was used,
        // and every launch worked the level out again. The first finished scan changed the
        // answer: from then on a fresh install has the date of a scan, which is the mark
        // of someone who was here before the levels existed, so the next launch moved it
        // from High risk only to Everything by itself. Stored here, the level changes
        // only when the person changes it.
        if storedLevel == nil {
            defaults.set(level.rawValue, forKey: Keys.sensitivity)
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

    /// A short disclosure of how a scan started with these settings would be NARROWED
    /// (e.g. "9 of N detectors · low-confidence hidden", where N = allChecks.count, the
    /// live engine validator count — never hardcoded). nil when it would be full (all
    /// detectors on, nothing hidden). Mirrors Android's CoverageInfo.caveat.
    ///
    /// The settings as they are NOW. The line under a verdict is about a scan that
    /// already ran, so no screen writes it from this: results keep what they were
    /// scanned with, and the line reads that (`ScanViewModel.coverageCaveat`). The
    /// words are in one place, `DetectionOptions.coverageCaveat`.
    var coverageCaveat: String? {
        scanOptions.detection.coverageCaveat(detectorCount: allChecks.count)
    }

    func isEnabled(_ check: String) -> Bool { !disabledChecks.contains(check) }

    func setEnabled(_ check: String, _ enabled: Bool) {
        if enabled { disabledChecks.remove(check) } else { disabledChecks.insert(check) }
    }

    func enableAll() { disabledChecks.removeAll() }
    func disableAll() { disabledChecks = Set(allChecks) }

    // MARK: - Places (remembered folder grants)
    //
    // Each folder the user allows is kept as a PlaceRecord (Places.swift): which place
    // it is (Downloads, iCloud Drive, On My iPhone, Desktop, Documents, or another
    // folder), the grant (a security-scoped bookmark, or on macOS the entitled Downloads
    // path), and the folder's name at grant time. iOS gives an app no way to discover
    // these folders itself (issue #78), so the user allows each one once and every grant
    // is kept; a grant that stops working is KEPT too, named, so the list can say
    // "access lost" or "folder missing" and offer Allow again, instead of the folder
    // silently vanishing from Scan My Device. Records are stored oldest first; the LAST
    // one is the most recently granted or re-granted folder, which is what the
    // single-folder callers (`resolveBookmark()`, the macOS restore) mean by "the folder".

    /// Every stored grant, oldest first. Reads and migrates the two older layouts once:
    /// the single `lastFolderBookmark` and the `folderBookmarks` list of bookmark
    /// `Data`. Neither carried a name or a kind, so a migrated grant whose bookmark no
    /// longer resolves is dropped (there is nothing to show for it); from here on a
    /// dead grant is kept with its name.
    var placeRecords: [PlaceRecord] {
        if let data = defaults.data(forKey: Keys.scanPlaces),
           let records = try? JSONDecoder().decode([PlaceRecord].self, from: data) {
            return records
        }
        var legacy = defaults.array(forKey: Keys.folderBookmarks) as? [Data] ?? []
        if legacy.isEmpty, let single = defaults.data(forKey: Keys.folderBookmark) {
            legacy = [single]
        }
        guard !legacy.isEmpty else { return [] }
        var records: [PlaceRecord] = []
        for data in legacy {
            var isStale = false
            guard let url = PlaceGrantResolver.resolve(data, isStale: &isStale) else { continue }
            records.append(PlaceRecord(kind: PlaceKind.infer(from: url), grant: .bookmark(data),
                                       name: url.lastPathComponent, addedAt: Date()))
        }
        setPlaceRecords(records)
        return records
    }

    private func setPlaceRecords(_ records: [PlaceRecord]) {
        if records.isEmpty {
            defaults.removeObject(forKey: Keys.scanPlaces)
        } else if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: Keys.scanPlaces)
        }
        // The migration sources are never written again.
        defaults.removeObject(forKey: Keys.folderBookmarks)
        defaults.removeObject(forKey: Keys.folderBookmark)
    }

    /// Remember `url` as a place. `kind` is the row the user tapped, if any; the kind
    /// actually recorded is `PlaceKind.infer`, so a row never claims a folder that is
    /// not that place. An offered place holds ONE grant (allowing Downloads again
    /// replaces the Downloads grant); another folder is kept per folder, and granting a
    /// folder that is already remembered moves it to the end (most recent) rather than
    /// duplicating it. Only called when `rememberLastFolder` is on.
    func saveBookmark(for url: URL, kind: PlaceKind? = nil) {
        guard let data = PlaceGrantResolver.bookmarkData(for: url) else { return }
        let recorded = PlaceKind.infer(from: url, intended: kind)
        var kept = placeRecords.filter { record in
            if recorded != .custom && record.kind == recorded { return false }
            guard let existing = PlaceGrantResolver.resolvedURL(of: record) else {
                // A dead "another folder" grant with this folder's name is the same
                // folder being allowed again after it moved or was recreated: the
                // re-grant replaces it, so the list does not show "Taxes: missing"
                // beside "Taxes: allowed".
                return !(record.kind == .custom && record.name == url.lastPathComponent)
            }
            return !PlaceGrantResolver.sameFolder(existing, url)
        }
        kept.append(PlaceRecord(kind: recorded, grant: .bookmark(data),
                                name: url.lastPathComponent, addedAt: Date()))
        setPlaceRecords(kept)
    }

    /// macOS Downloads: record the entitled folder once the user has answered macOS's
    /// Files and Folders question. There is no bookmark; the grant lives in System
    /// Settings, and `places()` reads the folder to report whether it still holds.
    func saveEntitledPlace(_ kind: PlaceKind, at url: URL) {
        var kept = placeRecords.filter { $0.kind != kind }
        kept.append(PlaceRecord(kind: kind, grant: .entitledPath(url.standardizedFileURL.path),
                                name: url.lastPathComponent, addedAt: Date()))
        setPlaceRecords(kept)
    }

    /// Resolve every remembered folder to a security-scoped URL, oldest first. Empty
    /// when the setting is off or nothing is remembered. A grant that no longer
    /// resolves is skipped here but KEPT in the records, so `places()` can name it; a
    /// stale bookmark is re-created while its security scope is held, as Apple's
    /// bookmark guidance says to.
    func resolveBookmarks() -> [URL] {
        guard rememberLastFolder else { return [] }
        var records = placeRecords
        var urls: [URL] = []
        var changed = false
        for index in records.indices {
            switch records[index].grant {
            case .entitledPath(let path):
                urls.append(URL(fileURLWithPath: path, isDirectory: true))
            case .bookmark(let data):
                var isStale = false
                guard let url = PlaceGrantResolver.resolve(data, isStale: &isStale) else { continue }
                if isStale {
                    // Re-creating bookmark data needs the security scope to be active.
                    let scoped = url.startAccessingSecurityScopedResource()
                    if let fresh = PlaceGrantResolver.bookmarkData(for: url) {
                        records[index].grant = .bookmark(fresh)
                        changed = true
                    }
                    if scoped { url.stopAccessingSecurityScopedResource() }
                }
                urls.append(url)
            }
        }
        if changed { setPlaceRecords(records) }
        return urls
    }

    /// The most recently granted folder, or nil if none is remembered or the setting
    /// is off. Kept for the callers that still mean ONE folder: the macOS restore
    /// (its picker replaces the folder, so "most recent" is "the folder") and the
    /// quick-action check.
    func resolveBookmark() -> URL? {
        resolveBookmarks().last
    }

    /// Every place on this platform with its status: the offered folder kinds in
    /// their order, then every other folder the user chose, oldest first. With
    /// `probe`, each granted folder's top level is read once so "allowed" and "access
    /// lost" can be told apart; without it a grant that resolves counts as allowed.
    /// Photos is not a folder and is not listed here: the iOS UI composes its row
    /// from PhotoLibraryAccess. When "remember folders" is off nothing is kept, so
    /// every folder place reads as not set up.
    ///
    /// `sharesAppFolder`: whether the app's own folder is a place in this build (iOS).
    func places(probe: Bool = true,
                iCloudAvailable: Bool = PlaceAvailability.isICloudAvailable,
                sharesAppFolder: Bool = PlaceAvailability.sharesAppFolder) -> [ScanPlace] {
        let records = rememberLastFolder ? placeRecords : []
        var result: [ScanPlace] = []
        for kind in PlaceKind.offered where kind.isFolder {
            if let record = records.last(where: { $0.kind == kind }) {
                // An existing grant is always listed, available or not: signing out of
                // iCloud turns the iCloud Drive row into "access lost" with Allow again,
                // which is the honest report, not a silently vanished row.
                result.append(PlaceStatusEngine.place(for: record, probe: probe))
            } else if kind.isAvailable(iCloud: iCloudAvailable) {
                result.append(ScanPlace(kind: kind, url: nil, name: kind.title,
                                        status: .notSetUp, addedAt: nil))
            }
            // Unavailable and never granted: not shown. Offering Allow for a folder
            // that cannot exist opens a picker somewhere else entirely.
        }
        #if os(iOS)
        // The app's own folder needs no grant, so it has no record: present and covered
        // in every build that shares it, shown so the user knows "On My iPhone > Ferret
        // Scan" counts. A build that does not share it (a released one) has no such
        // folder to show, so it lists none (PlaceAvailability.sharesAppFolder).
        if sharesAppFolder {
            result.append(ScanSettings.appFolderPlace(probe: probe))
        }
        #endif
        for record in records where !PlaceKind.offered.contains(record.kind) {
            result.append(PlaceStatusEngine.place(for: record, probe: probe))
        }
        return result
    }

    /// The app's own Documents folder — "On My iPhone > Ferret Scan" in the Files app of
    /// a build that shares it. Readable without any grant, so in such a build the device
    /// scan always has at least this source.
    /// Defined on both platforms (shared tests reach it); only iOS lists and scans it.
    static var appFolderURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// The app's own folder as the device scan reads it: the folder in a build that
    /// shares it with the user, and nothing in a build that does not, whose user can
    /// neither open that folder nor put a file in it (PlaceAvailability.sharesAppFolder).
    static func appFolderRoots(shared: Bool = PlaceAvailability.sharesAppFolder) -> [URL] {
        shared ? [appFolderURL] : []
    }

    static func appFolderPlace(probe: Bool) -> ScanPlace {
        let url = appFolderURL
        let status: PlaceStatus = probe
            ? PlaceStatusEngine.probeStatus(of: url, securityScoped: false)
            : .allowed
        return ScanPlace(kind: .appFolder, url: url, name: PlaceKind.appFolder.title,
                         status: status, addedAt: nil)
    }

    /// Stop remembering one folder. The grant itself ends when the app drops the
    /// bookmark; the user can also revoke it in Settings > Privacy & Security >
    /// Files and Folders.
    func forgetBookmark(for url: URL) {
        let kept = placeRecords.filter { record in
            guard let existing = PlaceGrantResolver.resolvedURL(of: record) else { return true }
            return !PlaceGrantResolver.sameFolder(existing, url)
        }
        setPlaceRecords(kept)
    }

    /// Stop remembering a place as the list shows it, including one whose folder is
    /// missing and so has no URL to forget by.
    func forgetPlace(_ place: ScanPlace) {
        let kept = placeRecords.filter { record in
            if place.kind != .custom { return record.kind != place.kind }
            if let addedAt = place.addedAt {
                return !(record.kind == .custom && record.name == place.name && record.addedAt == addedAt)
            }
            return !(record.kind == .custom && record.name == place.name)
        }
        setPlaceRecords(kept)
    }

    /// Delete every stored grant and forget all folders.
    func forgetBookmark() {
        setPlaceRecords([])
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
        case "NATIONAL_ID": return "globe"               // national IDs, Americas, Europe and Asia-Pacific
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
        "NATIONAL_ID": ("National IDs", "National identity, social-security and tax numbers (Americas, Europe and Asia-Pacific)"),
    ]
}
