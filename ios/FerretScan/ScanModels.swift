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

/// The findings for a single scanned file.
struct FileFindings: Identifiable {
    let path: String
    let name: String
    var findingCount: Int
    var high: Int
    var medium: Int
    var low: Int
    var incomplete: Bool
    /// WHY the scan was partial, from the engine. Defaulted so the many
    /// existing initializer call sites (tests, fixtures, filtering) keep
    /// compiling; only the decode path and the banner need to know about it.
    var incompleteReason: String = ""
    var error: String
    var findings: [Finding]

    var id: String { path }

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

    /// A copy with LOW-confidence findings removed and counts recomputed.
    func filteringLowConfidence() -> FileFindings {
        let kept = findings.filter { $0.confidence != .low }
        return FileFindings(
            path: path, name: name,
            findingCount: kept.count,
            high: kept.filter { $0.confidence == .high }.count,
            medium: kept.filter { $0.confidence == .medium }.count,
            low: 0,
            incomplete: incomplete, incompleteReason: incompleteReason,
            error: error, findings: kept
        )
    }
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
                    ordinal: idx // stable: Go boundary emits deterministic order
                )
            }
            .sorted { ($0.confidence.sortRank, -$0.confidenceScore) < ($1.confidence.sortRank, -$1.confidenceScore) }

            return FileFindings(
                path: r["path"] as? String ?? "",   // filesystem key, kept raw
                name: (r["name"] as? String ?? "").displaySafe,
                findingCount: r["findingCount"] as? Int ?? 0,
                high: r["high"] as? Int ?? 0,
                medium: r["medium"] as? Int ?? 0,
                low: r["low"] as? Int ?? 0,
                incomplete: r["incomplete"] as? Bool ?? false,
                // displaySafe: the reason can quote a file name, which is
                // untrusted text (bidi/invisible-char spoofing).
                incompleteReason: (r["incompleteReason"] as? String ?? "").displaySafe,
                error: (r["error"] as? String ?? "").displaySafe,   // may quote a file name
                findings: findings
            )
        }
    }
}

/// Scan a file after materializing it locally (so File Provider / iCloud
/// placeholders are fully downloaded first). Falls back to the raw path if
/// materialization fails. Returns nil only if the scan itself returns nothing.
///
/// nonisolated free function so it can run on a detached background task.
func scanMaterialized(path: String, checks: [String], showMatch: Bool = false) -> FileFindings? {
    let src = URL(fileURLWithPath: path)
    if let m = FileMaterializer.materialize(src) {
        defer { m.cleanup() }
        return Scanner.scan(paths: [m.localURL.path], checks: checks, showMatch: showMatch).first
    }
    // Fallback: scan in place (works for already-local files).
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
func scanMaterializedStrict(path: String, checks: [String]) -> ScanOutcome {
    let src = URL(fileURLWithPath: path)
    if let m = FileMaterializer.materialize(src) {
        defer { m.cleanup() }
        if let r = Scanner.scanStrict(path: m.localURL.path, checks: checks) { return .scanned(r) }
        return .unreadable
    }
    if let r = Scanner.scanStrict(path: path, checks: checks) { return .scanned(r) }
    return .unreadable
}
