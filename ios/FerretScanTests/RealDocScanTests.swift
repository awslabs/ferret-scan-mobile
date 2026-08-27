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
        // 75 (64 HIGH, 10 MEDIUM, 1 LOW) as of ferret-scan v2.3.2 — a real release
        // tag, re-measured on the bump from the previous pseudo-version pin
        // (v2.3.1-0.20260812030445-aed06783cae7) and UNCHANGED by it, on both
        // platforms. The count was 78 at v2.3.0; the drop is a measured PERSON_NAME
        // recall loss from upstream #282's surname allowlist, NOT something the bump
        // to v2.3.2 caused — see the git history of this file for the
        // "Ashley Borden" analysis. Treat any movement here as an engine-behaviour
        // change to investigate before adjusting the number.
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
        // On an engine bump, re-derive from the engine (`go run ./cmd --file <path>
        // --format json --show-match`) and CHECK WHICH findings changed.
        XCTAssertEqual(file.findingCount, 75,
            "docx count regressed — if macOS, confirm configureScratchDir() ran (sandbox temp fix)")
        XCTAssertEqual(file.high, 64, "HIGH count lost")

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
