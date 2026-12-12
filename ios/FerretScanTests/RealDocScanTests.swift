// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Runs the REAL problem file through the Swift Scanner (decode + aggregation),
/// the exact path the app uses, and checks we don't lose findings vs the engine.
///
/// ⚠️ This test SKIPS unless the golden fixture is present, so CI reports green without
/// ever running it — it caught the regression documented below only because it was run
/// locally. It no longer requires a TCC-protected folder (see the resolution order in the
/// test), but a COMMITTED or generated fixture is still the real fix, tracked in
/// `docs/backlog.md`.
final class RealDocScanTests: XCTestCase {
    func testRealDocxCountMatchesEngine() throws {
        // Resolution order matters, and NOT reading ~/Downloads is the point.
        //
        // ~/Downloads is TCC-protected (kTCCServiceSystemPolicyDownloadsFolder). The XCTest
        // host is an ad-hoc-signed Debug app whose consent is keyed to its code identity, so
        // EVERY rebuild invalidated the grant and tccd posted a fresh consent dialog. The
        // engine's open(2) then blocked in the kernel until a human clicked it — presenting
        // as a total deadlock: 0% CPU, every Go thread parked, and not one diagnostic byte,
        // because EngineStdoutGuard has fd 1/2 pointed at /dev/null for the whole call.
        // Measured cost of one unanswered prompt: 80s, 136s, and one run abandoned at 19min.
        //
        // A staged copy under $TMPDIR has no consent gate at all, so a run can never stall
        // on a dialog. Stage it once with:
        //   mkdir -p /tmp/ferret-scan-fixtures && cp ~/Downloads/10-MB-Test.docx /tmp/ferret-scan-fixtures/
        // or point FERRET_GOLDEN_DOCX at it anywhere outside Downloads/Desktop/Documents.
        let candidates = [
            ProcessInfo.processInfo.environment["FERRET_GOLDEN_DOCX"],
            "/tmp/ferret-scan-fixtures/10-MB-Test.docx",
            // Last resort, and the one that can stall. Kept only so an existing setup still
            // runs rather than silently skipping.
            "/Users/adifabio/Downloads/10-MB-Test.docx",
        ].compactMap { $0 }
        guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            throw XCTSkip("golden docx not found. Tried: \(candidates.joined(separator: ", "))")
        }
        if path.contains("/Downloads/") {
            // Say it out loud rather than letting a future run mysteriously hang.
            print("WARNING: golden docx is being read from a TCC-protected folder (\(path)). "
                  + "A consent dialog can stall this test indefinitely — stage it under "
                  + "/tmp/ferret-scan-fixtures/ instead.")
        }

        // A stall here must FAIL, not hang. Without this the suite has no upper bound and a
        // blocked run looks identical to a slow one — which is how a 19-minute hang went
        // undiagnosed. The scan itself takes ~0.2s warm and ~25s cold.
        executionTimeAllowance = 180
        // Mirror the app's launch step: point the engine at the app's writable
        // temp dir. Without this the sandboxed-macOS embedded-media extraction
        // fails (see below) — this is exactly what FerretScanApp/FerretScanMacApp
        // call at init, so the test exercises the shipping path.
        Scanner.configureScratchDir()

        let results = Scanner.scan(paths: [path])
        let file = try XCTUnwrap(results.first, "no result for the docx")
        let byType = Dictionary(grouping: file.findings, by: \.type)
            .map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: " ")
        print("SWIFT-DECODE count=\(file.findingCount) high=\(file.high) med=\(file.medium) low=\(file.low) rows=\(file.findings.count) err=\(file.error)")
        print("SWIFT-DECODE byType: \(byType)")

        // ── Engine-version-dependent counts (NOW IDENTICAL on iOS AND macOS) ──────
        // 75 (63 HIGH, 3 MEDIUM, 9 LOW) as of ferret-scan v2.9.0, re-derived with the
        // engine CLI (`cmd --file <docx> --format json --confidence all`) at v2.3.2,
        // v2.4.1, v2.5.3, v2.6.1, v2.6.2, v2.7.0, v2.8.0 and v2.9.0 on the same fixture
        // (v2.9.0 is identical to v2.8.0 finding for finding: type, line, confidence,
        // validator and matched text all match, compared 2026-12-11; v2.8.0 was identical
        // to v2.7.0 the same way, compared 2026-12-10; v2.7.0 was identical to v2.6.2 on
        // type, line, confidence and validator, compared 2026-12-03). The TOTAL is 75 on
        // every one of those versions; only v2.6.1 moved confidence bands, and only for metadata
        // findings: APPLICATION_INFO, COMPANY_INFO, DOCUMENT_COMMENTS, TEMPLATE_INFO and
        // the four IMAGE_SOFTWARE rows drop from MEDIUM to LOW, and one AUTHOR_INFO drops
        // from HIGH to MEDIUM (64/10/1 before). The API_KEY_OR_SECRET finding moved from
        // line 129 to 125 with the same band. The Swift decode reported the identical
        // 75 = 63/3/9 and by-type breakdown, so nothing was lost in this layer.
        //
        // All three bands are pinned, not just the total: the v2.6.1 shift kept the total
        // at 75, so a total-only assertion would have passed while 8 findings changed
        // band. Before v2.6.1 the pin was 75 (64/10/1) from v2.3.2; the count was 78 at
        // v2.3.0, a measured PERSON_NAME recall loss from upstream #282's surname
        // allowlist (see this file's history for the "Ashley Borden" analysis). Treat any
        // movement here as an engine-behaviour change to investigate before adjusting the
        // numbers. This test skips in CI (no fixture), so an engine bump MUST re-derive
        // these locally; #95 bumped to v2.6.1 without doing so and the stale pin sat
        // undetected until the next local run.
        //
        // HISTORY — why both platforms now agree at 75. The P0 canary first showed
        // macOS at 68, and it was ROOT-CAUSED (docs/backlog.md, docs/macos-design.md §5.4):
        //   • Same engine SOURCE — native `go test` and the iOS slice both found 75;
        //     only `gomobile bind -target=macos` found 68. Not a build tag / CGO
        //     (nothing reads the `macos` tag) and not concurrency (GOMAXPROCS
        //     1/2/14 all → 75). The macOS slice even read the SAME embedded images
        //     perfectly as STANDALONE files.
        //   • The engine extracts embedded images to a temp file (os.CreateTemp("")
        //     → os.TempDir()) to read their EXIF. Under the macOS App Sandbox the
        //     gomobile Go runtime had snapshotted a PRE-sandbox $TMPDIR
        //     (/var/folders/...) that the sandbox then denied ("operation not
        //     permitted"), so every embedded-image metadata finding silently
        //     dropped. iOS/native were unaffected (container/-writable temp).
        //   • FIX: Scanner.configureScratchDir() → MobileSetScratchDir → os.Setenv
        //     ("TMPDIR", app-temp) at launch (os.Setenv updates Go's OWN env view,
        //     unlike a C setenv after runtime start). Now os.CreateTemp resolves to
        //     a writable path in BOTH the sandboxed and non-sandboxed case.
        // On an engine bump, re-derive from the engine (`go install
        // github.com/awslabs/ferret-scan/v2/cmd@<version>`, then `cmd --file <path>
        // --format json --confidence all`, run from outside this repo so its ferret.yaml is
        // not picked up) and CHECK WHICH findings changed before touching these numbers.
        XCTAssertEqual(file.findingCount, 75,
            "docx count regressed — if macOS, confirm configureScratchDir() ran (sandbox temp fix)")
        XCTAssertEqual(file.high, 63, "HIGH count changed — re-derive from the engine CLI, see above")
        XCTAssertEqual(file.medium, 3, "MEDIUM count changed — re-derive from the engine CLI, see above")
        XCTAssertEqual(file.low, 9, "LOW count changed — re-derive from the engine CLI, see above")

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
