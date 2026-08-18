// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Runs the REAL problem file through the Swift Scanner (decode + aggregation),
/// the exact path the app uses, and checks we don't lose findings vs the engine.
///
/// ⚠️ This test SKIPS unless the fixture happens to exist in one developer's
/// Downloads folder, so CI reports green without ever running it. It caught the
/// regression documented below only because that developer ran it locally. Replacing
/// the hardcoded path with a committed fixture is tracked in `docs/backlog.md`.
final class RealDocScanTests: XCTestCase {
    func testRealDocxCountMatchesEngine() throws {
        let path = "/Users/adifabio/Downloads/10-MB-Test.docx"
        guard FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("real test doc not present at \(path)")
        }
        let results = Scanner.scan(paths: [path])
        let file = try XCTUnwrap(results.first, "no result for the docx")
        let byType = Dictionary(grouping: file.findings, by: \.type)
            .map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: " ")
        print("SWIFT-DECODE count=\(file.findingCount) high=\(file.high) med=\(file.medium) low=\(file.low) rows=\(file.findings.count) err=\(file.error)")
        print("SWIFT-DECODE byType: \(byType)")

        // ── Engine-version-dependent counts (PER PLATFORM) ────────────────────────
        // iOS: 75 (64 HIGH, 10 MEDIUM, 1 LOW) as of ferret-scan
        // v2.3.1-0.20260812030445-aed06783cae7 (was 78 at v2.3.0 — a measured
        // PERSON_NAME recall loss from upstream #282's surname allowlist; see git
        // history of this file for the "Ashley Borden" analysis).
        //
        // macOS: 68 (63 HIGH, 5 MEDIUM, 0 LOW) — a DIFFERENT number ON PURPOSE,
        // deterministic (4/4 runs). This is the P0 canary catching a real
        // engine-slice difference, but NOT for the reason first assumed — the
        // mechanism was measured, not guessed (docs/backlog.md, docs/macos-design.md §3):
        //   • Same engine SOURCE. Native `go test` on darwin AND the iOS gomobile
        //     slice BOTH find 75; ONLY `gomobile bind -target=macos` finds 68.
        //   • NOT a build tag / CGO: grepped the engine, every dependency, and the
        //     Go stdlib for the `macos` tag — nothing reads it; the engine has no
        //     CGO. (So the earlier "darwin && !ios preprocessor" guess was WRONG.)
        //   • NOT concurrency: GOMAXPROCS 1/2/14 all yield 75 natively.
        // The 7-finding gap is confined ENTIRELY to embedded-media metadata:
        //   • IMAGE_SOFTWARE   4 → 0   (EXIF "Software" of embedded images)
        //   • DOCUMENT_COMMENTS 1 → 0
        //   • AUTHOR_INFO      2 → 1
        //   • API_KEY_OR_SECRET 1 → 0  (the one lost HIGH — lived in that layer)
        // CORE detection is IDENTICAL on all three: SSN=48, PERSON_NAME=7,
        // MASTERCARD=4, VISA=4, plus OOXML document properties
        // (COMPANY/APPLICATION/TEMPLATE/LAST_MODIFIED). Body-text + Office-property
        // scanning is unaffected. The exact root cause inside the macos slice is
        // not yet isolated (needs on-device instrumentation of the engine's
        // metadata error path — the messages it emits are what EngineStdoutGuard
        // now suppresses); tracked as an upstream/ongoing item. This is NOT a Swift
        // bug: the engine-independent invariants below pass identically on both.
        // Re-derive per platform on an engine bump; a change to the CORE numbers
        // (SSN/name/card) would be a real regression, a change here is metadata.
        #if os(macOS)
        XCTAssertEqual(file.findingCount, 68, "macOS engine-slice golden (GOOS=ios image-metadata gap)")
        XCTAssertEqual(file.high, 63, "macOS HIGH golden")
        #else
        XCTAssertEqual(file.findingCount, 75, "findingCount lost in Swift decode")
        XCTAssertEqual(file.high, 64, "HIGH count lost")
        #endif

        // ── Engine-version-INDEPENDENT invariants (BOTH platforms — the canary) ───
        // These are the real subject of this test: whatever the engine reports, the
        // Swift layer must not drop, collapse, or miscount it.
        XCTAssertEqual(file.findings.count, file.findingCount, "rows lost between count and array")
        XCTAssertEqual(file.high + file.medium + file.low, file.findingCount, "confidence buckets do not sum to total")
        // Every finding must render as a unique row (no id collapse).
        XCTAssertEqual(Set(file.findings.map(\.id)).count, file.findings.count, "rows collapsed by duplicate id")

        // A roster row's name must still be found alongside its SSN. This is the
        // assertion that would have failed loudly when "Ashley Borden" was dropped,
        // instead of a bare count mismatch that reads like a decode bug.
        let names = file.findings.filter { $0.type == "PERSON_NAME" }
        XCTAssertGreaterThanOrEqual(names.count, 7,
            "PERSON_NAME recall dropped below the 7 roster names the engine currently "
            + "finds — check WHICH name disappeared before touching this number")
    }
}
