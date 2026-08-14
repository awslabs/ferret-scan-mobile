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
        NSLog("SWIFT-DECODE count=\(file.findingCount) high=\(file.high) med=\(file.medium) low=\(file.low) rows=\(file.findings.count) err=\(file.error)")

        // ── Engine-version-dependent counts ───────────────────────────────────────
        // 75 (64 HIGH, 10 MEDIUM, 1 LOW) as of ferret-scan
        // v2.3.1-0.20260812030445-aed06783cae7.
        //
        // This was 78 at v2.3.0. The drop is NOT a Swift decode bug and NOT a routine
        // golden refresh — it is a measured RECALL LOSS in the engine's PERSON_NAME
        // validator, recorded here so the next person does not "fix" the number again
        // without knowing what it costs. Upstream #282 now requires a match's SURNAME
        // to appear in a ~2,246-entry list. Measured on this file, PERSON_NAME went
        // 10 → 7 and these three findings disappeared:
        //
        //   • "Ashley Borden" (body, row 4 of the roster table)
        //       NOT covered by any other validator — the name is now invisible. Her
        //       row is byte-identical in shape to the 7 that ARE still found
        //       (name + SSN 514-14-8905 + card 5370-4638-8881-3020), so this is an
        //       unambiguous lost true positive, not a false-positive cleanup.
        //   • "Brian Hileman" ×2 (document properties)
        //       Still surfaced as AUTHOR_INFO and LAST_MODIFIED_BY by the metadata
        //       validator, so the user is not left unwarned about this name — only
        //       the duplicate PERSON_NAME finding is gone.
        //
        // So: 1 genuine true-positive loss, 2 acceptable de-duplications.
        //
        // On an engine bump, re-derive these from the engine itself
        // (`go run ./cmd --file <path> --checks PERSON_NAME --format json --show-match`)
        // and CHECK WHICH NAMES CHANGED before updating the numbers. A count that
        // moves because real people stopped being detected is a regression to report
        // upstream, not a constant to edit.
        XCTAssertEqual(file.findingCount, 75, "findingCount lost in Swift decode")
        XCTAssertEqual(file.high, 64, "HIGH count lost")

        // ── Engine-version-INDEPENDENT invariants ─────────────────────────────────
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
