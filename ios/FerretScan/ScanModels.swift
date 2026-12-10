// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import Mobile // MobileScanDocuments, MobileCheckNames

/// App appearance preference. `.system` follows the device setting.
enum AppTheme: String, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    #if canImport(UIKit)
    /// UIKit interface style, applied at the window level so it cascades to
    /// sheets and covers (which don't reliably inherit SwiftUI's
    /// preferredColorScheme — and can't revert to System once one is set).
    /// (macOS drives appearance via `NSApp.appearance` in the Mac shell —
    /// process-wide including sheets/panels, and `nil` reverts to System.)
    var uiStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
    #endif
}

/// Coarse confidence band shared with the CLI/engine (HIGH ≥90, MEDIUM ≥60).
/// How much to report.
///
/// Replaces the old "hide low-confidence findings" toggle, which could only express two of
/// the three useful answers. A single level means the app never holds two overlapping
/// opinions about what to show.
enum FindingSensitivity: String, CaseIterable, Identifiable {
    /// High-confidence only. The DEFAULT for new installs: a first scan that returns
    /// dozens of maybes reads as noise, and the high band is what a non-expert can act on.
    case highOnly
    /// High + medium.
    case balanced
    /// Everything, including low.
    case everything

    var id: String { rawValue }

    var title: String {
        switch self {
        case .highOnly: return "High risk only"
        case .balanced: return "Balanced"
        case .everything: return "Everything"
        }
    }

    var blurb: String {
        switch self {
        case .highOnly: return "Only findings we're confident about. Fewest false alarms."
        case .balanced: return "Adds likely findings that are worth a look."
        case .everything: return "Every possible match, including weak guesses."
        }
    }

    /// What a ZERO-findings result may honestly claim.
    ///
    /// "No sensitive data found" is only true at `.everything`. At the narrower levels the
    /// scan withheld whole confidence bands, so the same words assert something the app did
    /// not check — a file full of medium-confidence PII reported as "No sensitive data
    /// found". That is the one sentence a scanner must never get wrong.
    var cleanHeadline: String {
        switch self {
        case .everything: return "No sensitive data found"
        case .balanced: return "No findings above low confidence"
        case .highOnly: return "No high-risk findings"
        }
    }

    /// Per-FILE wording for a zero-findings file.
    ///
    /// Separate from `cleanHeadline`, which is phrased about a whole scan. Same rule: only
    /// `.everything` may claim nothing sensitive is in the file, because at the narrower
    /// levels `filtering(sensitivity:)` has already removed findings from the count that
    /// `isVerifiedClean` reads.
    var perFileCleanHeadline: String {
        switch self {
        case .everything: return "No sensitive data detected in this file."
        case .balanced: return "Nothing above low confidence in this file."
        case .highOnly: return "No high-risk findings in this file."
        }
    }

    /// Names what was not looked at, for use beside `cleanHeadline` where there is room.
    var cleanCaveat: String? {
        switch self {
        case .everything: return nil
        case .balanced: return "Low-confidence matches weren't included."
        case .highOnly: return "Medium and low-confidence matches weren't included."
        }
    }

    /// Is a finding at this confidence reported?
    func includes(_ confidence: Confidence) -> Bool {
        switch self {
        case .highOnly: return confidence == .high
        case .balanced: return confidence != .low
        case .everything: return true
        }
    }
}

enum Confidence: String {
    case high = "HIGH"
    case medium = "MEDIUM"
    case low = "LOW"

    var label: String {
        switch self {
        case .high: return "High"
        case .medium: return "Medium"
        case .low: return "Low"
        }
    }

    /// Traffic-light color: red = act now, orange = review, gray = probably noise.
    var color: Color {
        switch self {
        case .high: return .red
        case .medium: return .orange
        case .low: return .secondary
        }
    }

    var sortRank: Int {
        switch self {
        case .high: return 0
        case .medium: return 1
        case .low: return 2
        }
    }
}

/// One thing the engine detected inside a file.
struct Finding: Identifiable, Hashable {
    let type: String            // e.g. "SSN", "VISA", "EMAIL"
    let validator: String
    let confidence: Confidence
    let confidenceScore: Int    // 0–100
    let line: Int
    let masked: String          // shape-preserving mask, always safe to show
    let matchText: String       // raw value; empty unless reveal was requested
    let rationale: String       // plain-language "why flagged"
    let verdict: String         // likely_real | likely_test | uncertain
    /// Surrounding file text before/after the match. Raw, so present only when
    /// revealed (like matchText); used to give the on-device AI verifier context.
    var contextBefore: String = ""
    var contextAfter: String = ""
    /// Ordinal position of this finding within its file's result list. The
    /// A per-CONTENT-KEY occurrence index (0, 1, 2… among findings that share
    /// line/validator/type/masked), assigned deterministically in Scanner.decode.
    /// It is NOT the engine's raw emission order (which is non-deterministic —
    /// matches aggregate in concurrent-goroutine-completion order), because
    /// `ordinal` is part of `id` and must stay identical between the masked scan
    /// and the showMatch reveal re-scan; otherwise the row's identity changes when
    /// a reveal lands and it reverts to masked (the historical "tap twice" bug).
    var ordinal: Int = 0
    /// The file inside the scanned file that this finding is in, as the engine names
    /// it: "image1.jpg" for a picture stored in a Word file. Empty for a finding in the
    /// scanned file itself. The name is chosen by whoever wrote the file, so it is
    /// sanitized at the decode boundary, like `masked`.
    ///
    /// NOT part of `id`, on purpose. `id` is what Insights history and the reveal and
    /// AI-verdict sets are keyed by, and those keys must not move because a newer
    /// engine names a part it did not name before. Two findings that differ only in
    /// this field still get distinct ids, from `ordinal`.
    var embeddedPart: String = ""

    /// Where in the file this finding is, in words: a line of its text, its own
    /// details, or a file stored inside it. See `FindingLocation`.
    var location: FindingLocation {
        FindingLocation(line: line, validator: validator, embeddedPart: embeddedPart)
    }

    /// Stable AND unique identity. Includes `ordinal` so that multiple findings
    /// that share validator/type/line/masked (e.g. six SSNs on the same line,
    /// which all mask to •••-••-••••) each get a distinct id — otherwise a
    /// ForEach would collapse them to a single row. Deterministic (not a random
    /// UUID), and — with the content-key ordinal above — invariant across a reveal
    /// re-scan, so rows update in place and AI-verdict keys stay matched.
    var id: String { "\(ordinal)|\(validator)|\(type)|\(line)|\(masked)" }

    /// A file-qualified identity: `"<filePath>#<id>"`. `Finding.id` excludes the
    /// file path, so two files can hold findings with the same id — this key
    /// disambiguates them. It is the single source of truth for BOTH the AI-verdict
    /// overlay key (ScanViewModel / the photo→dashboard bridge, which MUST agree or
    /// the bridge silently misses) and file-qualified row ids (FlatFinding,
    /// Dashboard drill-down). Distinct from the photo scanner's own `<uuid>#<index>`
    /// key and from `FindingSignature.bandKey`.
    func qualifiedID(inFileAt filePath: String) -> String { "\(filePath)#\(id)" }

    /// A friendly, human title for the finding type.
    var typeTitle: String { Self.title(forType: type) }

    /// SF Symbol for the finding type.
    var icon: String { Self.icon(forType: type) }

    /// Friendly title for a raw type string — usable without a Finding instance
    /// (shared by the Dashboard + Insights type breakdowns). Names come from the
    /// cross-target `FindingTypeNames` map (also used by the widget).
    static func title(forType type: String) -> String {
        FindingTypeNames.title(type)
    }

    /// SF Symbol for a raw type string — usable without a Finding instance.
    static func icon(forType type: String) -> String {
        switch type {
        case "SSN", "PASSPORT", "PERSON_NAME": return "person.text.rectangle"
        case "CREDIT_CARD", "VISA", "MASTERCARD", "AMERICAN_EXPRESS",
             "DISCOVER", "JCB", "DINERS_CLUB", "UNKNOWN_CARD":
            return "creditcard"
        case "EMAIL": return "envelope"
        case "PHONE": return "phone"
        case "IP_ADDRESS": return "network"
        case "SECRETS": return "key"
        case "CLOUD_RESOURCES": return "cloud"
        case "SOCIAL_MEDIA": return "at"
        case "INTELLECTUAL_PROPERTY": return "c.circle"
        case "VIN": return "car"
        default: return "exclamationmark.shield"
        }
    }

    var verdictLabel: String { Self.verdictLabel(forToken: verdict) }

    /// Map an engine verdict token to a user-facing label. Empty token → empty
    /// (no assessment); any other unrecognized token → "Uncertain" so a raw
    /// snake_case token is never shown. Shared with `FindingsOrganizer`.
    static func verdictLabel(forToken token: String) -> String {
        switch token {
        case "likely_real": return "Likely real"
        case "likely_test": return "Likely test / placeholder"
        case "": return ""
        default: return "Uncertain"
        }
    }

}

/// Why the engine did not fully examine a file, per file.
///
/// From engine v2.4.0's `scan.NotExamined` (upstream #391/#482). Replaces guessing from
/// `incompleteReason`, which is one prose line for the whole run — it degrades to
/// "2 of 3 files" once more than one file is affected, naming none of them, and it embeds
/// the absolute path.
struct NotExaminedInfo {
    /// One of the engine's documented cause strings. Not re-modelled as an enum: the CLI
    /// renders these identical strings, so keeping them verbatim means an in-app phrase
    /// and a terminal line agree, with no mapping table to drift out of sync.
    let cause: String
    /// The engine's specific explanation. NOT shown to users as-is — see `sentence`.
    let detail: String

    /// The user-facing sentence for this cause.
    ///
    /// Mapped rather than passed through, for two reasons found by measuring the real
    /// output. First, `detail` still carries internal vocabulary: the deflated-.docx
    /// fixture yields "Text Extractor: no text extracted from .docx: no document body
    /// part was found in the archive…", and "Text Extractor" means nothing to the person
    /// holding the phone. Second, one cause needs the OPPOSITE of the default caveat —
    /// see below.
    var sentence: String {
        switch cause {
        case "cannot read":
            return "This file could not be opened, so nothing in it was checked."
        case "cannot parse":
            return "This file's contents could not be read, so nothing inside it was checked."
        case "no body text (metadata still scanned)":
            // The one that must NOT say "nothing was checked". The engine states that
            // metadata WAS scanned and may already have produced findings above, so the
            // generic caveat would contradict the findings on the same screen — and with
            // only the old `incomplete` bool we had no way to tell this case apart.
            return "No body text was found. Its file details were checked — anything found is listed above — but the document contents were not."
        case "coverage cut short":
            return "The scan stopped early on this file, so there may be more that was not checked."
        case "symlink not followed":
            return "This is a shortcut to another file, which was not followed. Scan the original to check it."
        case "file too large to scan":
            return "This file is larger than the scan limit, so it was not opened."
        default:
            // Empty or unrecognized: the engine documents empty as "unknown", and a
            // future cause string must not render as a blank row.
            return "This file was not fully examined."
        }
    }
}

/// The findings for a single scanned file.
struct FileFindings: Identifiable {
    let path: String
    let name: String

    // The four counts are DERIVED from `findings`, in one pass, by the initializer below —
    // never passed in.
    //
    // They used to be initializer parameters, which made every rebuild of this struct a
    // chance to recompute them wrongly, or to keep a stale count beside a changed array.
    // Five separate bugs in this file's history came from hand-written memberwise rebuilds;
    // the same shape is what let `filtering()` hardcode `low: 0` for a level that KEEPS the
    // low band. Deriving them makes "counts disagree with the array" unrepresentable.
    //
    // STORED, computed once — not `var x: Int { ... }`. They are read inside sort comparators
    // (ResultsFilter, DocumentGrouping, DashboardView), so a computed property would recount
    // on every comparison, and iOS 16 has no `count(where:)` so the terse spelling allocates
    // an array per read. Deriving once buys the identical invariant for one pass.
    private(set) var findingCount: Int
    private(set) var high: Int
    private(set) var medium: Int
    private(set) var low: Int
    var incomplete: Bool
    /// WHY the scan was partial, from the engine. Defaulted so the many
    /// existing initializer call sites (tests, fixtures, filtering) keep
    /// compiling; only the decode path and the banner need to know about it.
    var incompleteReason: String = ""
    /// Structured, per-file coverage disclosure (engine v2.4.0+). Defaulted so the many
    /// existing initializer call sites keep compiling; empty when fully examined, or when
    /// the engine stated no cause.
    var notExamined: [NotExaminedInfo] = []
    var error: String
    var findings: [Finding]

    /// The only way to build a FileFindings. Counts are computed here, so no caller can
    /// supply them — the compiler is the enforcement the five prior silent drops lacked.
    init(path: String, name: String, incomplete: Bool, incompleteReason: String = "",
         notExamined: [NotExaminedInfo] = [], error: String, findings: [Finding]) {
        self.path = path
        self.name = name
        self.incomplete = incomplete
        self.incompleteReason = incompleteReason
        self.notExamined = notExamined
        self.error = error
        self.findings = findings
        // One pass, not four filters: this runs per file on every scan.
        var h = 0, m = 0, l = 0
        for f in findings {
            switch f.confidence {
            case .high: h += 1
            case .medium: m += 1
            case .low: l += 1
            }
        }
        self.findingCount = findings.count
        self.high = h
        self.medium = m
        self.low = l
    }

    var id: String { path }

    /// The coverage caveat headline, aware of the cause.
    ///
    /// One cause inverts the default: "no body text (metadata still scanned)" means the
    /// file's metadata WAS examined and may have produced the findings shown alongside
    /// this banner, so a blanket "did not fully complete" reads as contradicting them.
    var coverageHeadline: String {
        if notExamined.contains(where: { $0.cause == "no body text (metadata still scanned)" }) {
            return "Only this file's details were checked — not its contents."
        }
        return "Scan did not fully complete — results may be partial."
    }

    /// The explanation, in the user's terms.
    ///
    /// Prefers the engine's structured cause (v2.4.0+), mapped to a sentence. Falls back
    /// to the whole-run prose line, which is all older engines gave and which the current
    /// one still omits for some partial scans. nil when neither exists — better no line
    /// than an empty one.
    var coverageExplanation: String? {
        if let first = notExamined.first { return first.sentence }
        return incompleteReason.isEmpty ? nil : incompleteReason
    }

    /// A copy with a different identity, carrying EVERY other field through.
    ///
    /// Exists because the scan and reveal paths rebuilt this struct field-by-field to
    /// re-label it (the engine returns a scratch-copy path; the UI needs the original),
    /// and both silently dropped `incompleteReason` and `notExamined`. The effect was that
    /// two shipped features — the partial-scan reason and the per-file coverage cause —
    /// were decoded correctly and then discarded one line later, so the file detail could
    /// only ever show the generic "results may be partial" caveat.
    ///
    /// A memberwise re-construction is the wrong tool for "same data, new label": it
    /// fails OPEN, because adding a field to this struct silently omits it at every such
    /// site and nothing complains. This carries everything by default, so the next field
    /// is preserved without anyone remembering to.
    /// The same file with a different finding list, carrying EVERY other field.
    ///
    /// Exists because hand-written memberwise rebuilds have silently dropped a
    /// later-added field FIVE times in this file's history (the scan path, the reveal
    /// path, the sensitivity filter, the re-mask path, and the photo-reveal path — each
    /// losing `incompleteReason` and/or `notExamined`). Every one of those was a coverage
    /// disclosure vanishing, i.e. the app quietly claiming it had looked at something it
    /// had not. Use this instead of listing fields by hand: adding a field to
    /// `FileFindings` then only requires updating this one initializer.
    func withFindings(_ newFindings: [Finding]) -> FileFindings {
        FileFindings(path: path, name: name,
                     incomplete: incomplete, incompleteReason: incompleteReason,
                     notExamined: notExamined, error: error, findings: newFindings)
    }

    func relabelled(path newPath: String, name newName: String) -> FileFindings {
        FileFindings(path: newPath, name: newName,
                     incomplete: incomplete, incompleteReason: incompleteReason,
                     notExamined: notExamined, error: error, findings: findings)
    }

    /// Whether this file can honestly be called clean.
    ///
    /// THE definition, deliberately in one place. "No findings" on its own is not
    /// clean — it is also what a file the engine could not read looks like, because
    /// a failed extraction still returns `findingCount: 0` with an EMPTY error. A
    /// deflated `.docx` with no `word/document.xml` demonstrably containing an SSN
    /// comes back `findingCount: 0, error: "", incomplete: true`, so `incomplete` is
    /// the only thing standing between it and a green seal.
    ///
    /// This exists because the app had NINE independent surfaces open-coding
    /// `findingCount == 0` — the dashboard tile and its arithmetic, the stacked bar,
    /// the legend, the drill-down list, the "Clean only" filter, the results-list
    /// bucket, the per-row label on both platforms, and the export — and only the
    /// file-detail screen checked all three conditions. Nine copies of a predicate
    /// is nine chances to drift, and every one of them was drifting the unsafe way.
    /// Route new clean claims through here rather than re-deriving it.
    var isVerifiedClean: Bool { findingCount == 0 && error.isEmpty && !incomplete }

    /// The file was attempted but not fully read, so the report says nothing
    /// trustworthy about its contents — distinct from "not scanned" (never
    /// attempted) and from "clean" (read, nothing found).
    ///
    /// Note this can be true for a file that ALSO has findings: a partial scan can
    /// return matches and still have stopped early, in which case the findings are
    /// real but possibly not all of them.
    var notFullyExamined: Bool { !error.isEmpty || incomplete }

    /// The strongest band present, used to color the file row.
    var topConfidence: Confidence {
        if high > 0 { return .high }
        if medium > 0 { return .medium }
        return .low
    }

}

/// The single decision about which findings a scan reports.
///
/// Every scan-time filter goes through here. There were six independent call sites applying
/// `sensitivity.includes(...)` by hand — two in ScanViewModel, four in PhotoOCRScanner — so a
/// second criterion (suppression, say) would have to be added correctly to all six, and missing
/// one produces a finding that is counted on one screen and absent on another.
///
/// WHY THIS IS A PREDICATE AND NOT "one filter function": the two things that differ between
/// those sites deliberately stay OUT of it.
///
///  - TYPE. Five sites hold a `FileFindings`; the photo reveal path holds a bare `[Finding]`.
///    Both adapters below are therefore provided, and the struct one is defined in terms of the
///    array one so they cannot drift.
///  - DISPOSAL. ScanViewModel keeps a row that the filter emptied; the photo paths DELETE an
///    emptied photo. Folding that choice in behind a flag would make one function answer two
///    unrelated questions, so disposal stays at the call site.
///
/// THE INVARIANT THAT MAKES THIS LOAD-BEARING: `PhotoOCRScanner.shownFinding` refuses to unmask
/// anything unless `revealed.count == photo.findings.findings.count`. So the display path and
/// the reveal path must apply the identical predicate, in an order-preserving way. If they ever
/// diverge, every photo index becomes unresolvable and reveal stops working with no error, no
/// log and no crash — a failure the reveal code's own comment records as having shipped once.
/// Routing both through one predicate is what makes divergence impossible rather than unlikely.
///
/// `Sendable` and free of actor state so it can cross into the detached scan tasks that do the
/// filtering off the main actor.
struct FindingPolicy: Sendable, Equatable {
    let sensitivity: FindingSensitivity

    /// Does this policy report the finding?
    func includes(_ finding: Finding) -> Bool { sensitivity.includes(finding.confidence) }

    /// Order-preserving: `filter` keeps relative order, which the reveal-index invariant needs.
    func apply(to findings: [Finding]) -> [Finding] { findings.filter(includes) }

    /// Defined via the array adapter, so the two can never disagree. Counts follow the array
    /// automatically because `withFindings` derives them.
    func apply(to file: FileFindings) -> FileFindings { file.withFindings(apply(to: file.findings)) }
}

/// Swift facade over the Go `MobileScanDocuments` / `MobileCheckNames`.
enum Scanner {
    static func scan(paths: [String], checks: [String] = [], showMatch: Bool = false) -> [FileFindings] {
        let req: [String: Any] = [
            "paths": paths,
            "checks": checks,
            "showMatch": showMatch,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: req),
              let json = String(data: data, encoding: .utf8) else {
            return []
        }
        let resp = EngineStdoutGuard.run { MobileScanDocuments(json) }
        return decode(resp)
    }

    /// Like `scan`, but distinguishes a genuine EMPTY result from an UNDECODABLE
    /// one. Returns nil only when the engine response can't be parsed at all (empty
    /// string, garbage, panic, or a missing `results` key) — i.e. the file couldn't
    /// be read/scanned. A valid response with zero findings returns a real (empty)
    /// FileFindings, NOT nil. Callers use nil to fail loud (mark the file
    /// unreadable + partial results) instead of silently counting it clean.
    static func scanStrict(path: String, checks: [String] = [], showMatch: Bool = false) -> FileFindings? {
        let req: [String: Any] = ["paths": [path], "checks": checks, "showMatch": showMatch]
        guard let data = try? JSONSerialization.data(withJSONObject: req),
              let json = String(data: data, encoding: .utf8) else { return nil }
        guard let decoded = decodeStrict(EngineStdoutGuard.run { MobileScanDocuments(json) }) else { return nil }
        return decoded.first
    }

    /// Tell the engine to use the app's writable temp dir for its transient
    /// extraction (e.g. pulling embedded images out of Office docs to read their
    /// EXIF). MUST be called once at launch, before any scan. Fixes a macOS
    /// App-Sandbox bug where the gomobile Go runtime snapshots a pre-sandbox
    /// $TMPDIR (`/var/folders/...`) that the sandbox then denies, silently
    /// dropping every embedded-media metadata finding (see mobile-shared/config.go
    /// SetScratchDir). Harmless on iOS/native (pins an already-writable path).
    static func configureScratchDir() {
        MobileSetScratchDir(FileManager.default.temporaryDirectory.path)
    }

    static func availableChecks() -> [String] {
        guard let data = EngineStdoutGuard.run({ MobileCheckNames() }).data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return []
        }
        return arr.sorted()
    }

    /// Non-strict decode: undecodable ⇒ [] (legacy behavior, used by the reveal
    /// path where a failure just means "no raw values landed").
    private static func decode(_ json: String) -> [FileFindings] {
        decodeStrict(json) ?? []
    }

    /// Strict decode: returns nil when the response can't be parsed (undecodable /
    /// missing `results`), so callers can distinguish "couldn't read" from a valid
    /// empty scan. A parseable response — even with zero results — returns a
    /// (possibly empty) array, never nil.
    ///
    /// Internal rather than private ONLY so DisplaySafeTextTests can assert on the
    /// sanitizing that happens here — this is the boundary where untrusted engine
    /// output enters the app, so it is the thing worth testing directly. Not part of
    /// the intended API; call `scan`/`scanStrict`.
    static func decodeStrict(_ json: String) -> [FileFindings]? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else {
            return nil
        }
        return results.map { r in
            let rawFindings = r["findings"] as? [[String: Any]] ?? []
            // `ordinal` is the raw array index, used only to disambiguate findings
            // that share validator/type/line/masked (in Finding.id). This is stable
            // across the masked scan and the showMatch reveal re-scan ONLY because
            // the Go boundary (mobile-shared/scan.go) now emits matches in a
            // deterministic, content-derived order (sort.SliceStable by
            // line/type/validator/masked) — the engine's own aggregation order is
            // concurrent and non-deterministic. If that guarantee ever regresses, a
            // finding's id would shift when a reveal lands and the just-revealed row
            // would revert to masked (the historical "tap the eye twice" bug); the
            // Go-side determinism test guards it.
            // Every string below that originates in the SCANNED FILE'S CONTENTS is
            // `.displaySafe`d here, at the one boundary it crosses into the app:
            // masked/matchText are the value itself, rationale can quote it, and
            // context* is raw surrounding file text fed to the on-device AI
            // verifier. Left raw on purpose: type/validator/verdict/confidence are
            // engine enum keys, not file content.
            //
            // Sanitizing `masked` here does NOT destabilize `Finding.id` (which
            // embeds it): the masked scan and the reveal re-scan both come through
            // this decode, so both sides of the comparison are sanitized. Doing it
            // in a view layer instead WOULD have broken that.
            let findings: [Finding] = rawFindings.enumerated().map { idx, f in
                Finding(
                    type: f["type"] as? String ?? "",
                    validator: f["validator"] as? String ?? "",
                    confidence: Confidence(rawValue: f["confidence"] as? String ?? "LOW") ?? .low,
                    confidenceScore: f["confidenceScore"] as? Int ?? 0,
                    line: f["line"] as? Int ?? 0,
                    masked: (f["masked"] as? String ?? "").displaySafe,
                    matchText: (f["matchText"] as? String ?? "").displaySafe,
                    rationale: (f["rationale"] as? String ?? "").displaySafe,
                    verdict: f["verdict"] as? String ?? "",
                    contextBefore: (f["contextBefore"] as? String ?? "").displaySafe,
                    contextAfter: (f["contextAfter"] as? String ?? "").displaySafe,
                    ordinal: idx, // stable: Go boundary emits deterministic order
                    // A name from inside the scanned file, so untrusted like the
                    // file's own name.
                    embeddedPart: (f["embeddedPart"] as? String ?? "").displaySafe
                )
            }
            .sorted { ($0.confidence.sortRank, -$0.confidenceScore) < ($1.confidence.sortRank, -$1.confidenceScore) }

            return FileFindings(
                path: r["path"] as? String ?? "",   // filesystem key, kept raw
                name: (r["name"] as? String ?? "").displaySafe,
                // The facade's own findingCount/high/medium/low are deliberately IGNORED:
                // the counts are derived from `findings` below. They cannot disagree —
                // mobile-shared/scan.go sets FindingCount = len(Findings) and increments
                // exactly one band per appended finding — so recounting reproduces them
                // rather than second-guessing them, and the app can no longer carry a count
                // that outlives the array it describes.
                incomplete: r["incomplete"] as? Bool ?? false,
                // displaySafe: the reason can quote a file name, which is
                // untrusted text (bidi/invisible-char spoofing).
                incompleteReason: (r["incompleteReason"] as? String ?? "").displaySafe,
                notExamined: ((r["notExamined"] as? [[String: Any]]) ?? []).map {
                    // displaySafe on both: these are engine strings that quote file
                    // content and paths, so they get the same bidi/control-character
                    // neutralization as every other untrusted string at this boundary.
                    NotExaminedInfo(cause: ($0["cause"] as? String ?? "").displaySafe,
                                    detail: ($0["detail"] as? String ?? "").displaySafe)
                },
                error: (r["error"] as? String ?? "").displaySafe,   // may quote a file name
                findings: findings
            )
        }
    }
}

/// Scan a file after materializing it locally (so File Provider / iCloud
/// placeholders are fully downloaded first). If materialization fails, falls back
/// to the raw path ONLY when the file is confirmed fully local; otherwise returns
/// nil (a partial placeholder must not be scanned as if complete). Also nil if
/// the scan itself returns nothing.
///
/// nonisolated free function so it can run on a detached background task.
func scanMaterialized(path: String, checks: [String], showMatch: Bool = false,
                      scratchRoot: URL = FileManager.default.temporaryDirectory) -> FileFindings? {
    let src = URL(fileURLWithPath: path)
    if let m = FileMaterializer.materialize(src, under: scratchRoot) {
        defer { m.cleanup() }
        return Scanner.scan(paths: [m.localURL.path], checks: checks, showMatch: showMatch).first
    }
    // Fallback: scan in place, but only for a file confirmed fully local.
    guard FileMaterializer.isConfirmedLocal(src) else { return nil }
    return Scanner.scan(paths: [path], checks: checks, showMatch: showMatch).first
}

/// Outcome of a strict content scan of one file: either findings (possibly empty),
/// or an unread failure (materialize failed OR the engine response was undecodable).
/// Lets the caller fail loud — flag the file unreadable + mark results partial —
/// instead of silently treating a scan failure as a clean file.
enum ScanOutcome {
    case scanned(FileFindings)
    case unreadable
}

/// Strict variant of `scanMaterialized`: distinguishes a real (possibly empty)
/// scan from a read/decode failure. `nonisolated` for detached background use.
func scanMaterializedStrict(path: String, checks: [String],
                            scratchRoot: URL = FileManager.default.temporaryDirectory) -> ScanOutcome {
    let src = URL(fileURLWithPath: path)
    if let m = FileMaterializer.materialize(src, under: scratchRoot) {
        defer { m.cleanup() }
        if let r = Scanner.scanStrict(path: m.localURL.path, checks: checks) { return .scanned(r) }
        return .unreadable
    }
    // Fallback to the raw path only for a file confirmed fully local; an
    // undownloaded placeholder is reported unreadable, never scanned as partial.
    guard FileMaterializer.isConfirmedLocal(src) else { return .unreadable }
    if let r = Scanner.scanStrict(path: path, checks: checks) { return .scanned(r) }
    return .unreadable
}
