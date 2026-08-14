// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Pins the telemetry bucketing contract: counts are collapsed into coarse
/// ranges before they could ever be sent, sensitive-data counts are treated more
/// conservatively than activity counts, and no exact large count escapes.
final class TelemetryBucketTests: XCTestCase {

    // MARK: behavioral tier (files, photos) — fine at the bottom

    func testBehavioralExactForSmallCounts() {
        // 0–5 report exactly (common values, useful single-file vs batch signal).
        for n in 0...5 {
            XCTAssertEqual(Telemetry.Bucket.behavioral(n), String(n))
        }
    }

    func testBehavioralRangesAbove() {
        XCTAssertEqual(Telemetry.Bucket.behavioral(6), "6-10")
        XCTAssertEqual(Telemetry.Bucket.behavioral(10), "6-10")
        XCTAssertEqual(Telemetry.Bucket.behavioral(11), "11-25")
        XCTAssertEqual(Telemetry.Bucket.behavioral(50), "26-50")
        XCTAssertEqual(Telemetry.Bucket.behavioral(100), "51-100")
        XCTAssertEqual(Telemetry.Bucket.behavioral(500), "101-500")
        XCTAssertEqual(Telemetry.Bucket.behavioral(501), "501-1000")
        XCTAssertEqual(Telemetry.Bucket.behavioral(5_000), "1001-5000")
        XCTAssertEqual(Telemetry.Bucket.behavioral(25_000), "5001-25000")
        XCTAssertEqual(Telemetry.Bucket.behavioral(100_000), "25001-100000")
        XCTAssertEqual(Telemetry.Bucket.behavioral(100_001), "100000+")
        XCTAssertEqual(Telemetry.Bucket.behavioral(5_000_000), "100000+")
    }

    func testLargeFolderRangesAreDistinguishable() {
        // A power user with tens of thousands of files must NOT collapse into the
        // same bucket as a 600-file scan (large-folder performance signal).
        XCTAssertNotEqual(Telemetry.Bucket.behavioral(600),
                          Telemetry.Bucket.behavioral(50_000))
    }

    func testBehavioralNegativeClampsToZero() {
        XCTAssertEqual(Telemetry.Bucket.behavioral(-3), "0")
    }

    // MARK: sensitive tier (findings, high-risk) — conservative

    func testSensitiveTierBoundaries() {
        XCTAssertEqual(Telemetry.Bucket.sensitive(0), "0")
        XCTAssertEqual(Telemetry.Bucket.sensitive(1), "1")
        XCTAssertEqual(Telemetry.Bucket.sensitive(2), "2")
        XCTAssertEqual(Telemetry.Bucket.sensitive(3), "3-5")
        XCTAssertEqual(Telemetry.Bucket.sensitive(5), "3-5")
        XCTAssertEqual(Telemetry.Bucket.sensitive(6), "6-10")
        XCTAssertEqual(Telemetry.Bucket.sensitive(25), "11-25")
        XCTAssertEqual(Telemetry.Bucket.sensitive(100), "26-100")
        XCTAssertEqual(Telemetry.Bucket.sensitive(101), "100+")
        XCTAssertEqual(Telemetry.Bucket.sensitive(99_999), "100+")
    }

    // MARK: routing — the right key uses the right tier

    func testFindingsAndHighUseSensitiveTier() {
        // 47 findings must report as the sensitive range, never behavioral "26-50".
        let (fk, fv) = Telemetry.Param.count(.findings, 47).keyValue
        XCTAssertEqual(fk, "findings")
        XCTAssertEqual(fv, "26-100")
        let (hk, hv) = Telemetry.Param.count(.high, 4).keyValue
        XCTAssertEqual(hk, "high")
        XCTAssertEqual(hv, "3-5")
    }

    func testFilesAndPhotosUseBehavioralTier() {
        let (fk, fv) = Telemetry.Param.count(.files, 3).keyValue
        XCTAssertEqual(fk, "files")
        XCTAssertEqual(fv, "3")           // exact — behavioral tier
        let (pk, pv) = Telemetry.Param.count(.photos, 40).keyValue
        XCTAssertEqual(pk, "photos")
        XCTAssertEqual(pv, "26-50")
    }

    // MARK: the core privacy guarantee — no exact large count ever escapes

    func testLargeCountsAreNeverExact() {
        // The guarantee is that a large count is never reported as its exact
        // value — it is always a range or an unbounded catch-all.
        for n in [1_000, 12_345, 987_654] {
            for key in [Telemetry.Param.CountKey.files, .photos, .findings, .high] {
                let (_, v) = Telemetry.Param.count(key, n).keyValue
                XCTAssertNotEqual(v, String(n),
                                  "count \(n) for \(key.rawValue) leaked as an exact value; large counts must be bucketed")
                XCTAssertTrue(v.contains("-") || v.hasSuffix("+"),
                              "count \(n) for \(key.rawValue) => \(v); expected a range or catch-all")
            }
        }
    }

    func testVeryLargeCountsFallInCatchAll() {
        // Beyond the top defined range, everything collapses to the unbounded
        // catch-all — no exact tail value ever escapes.
        XCTAssertEqual(Telemetry.Param.count(.files, 5_000_000).keyValue.1, "100000+")
        XCTAssertEqual(Telemetry.Param.count(.findings, 5_000_000).keyValue.1, "100+")
    }

    func testFlagsAreBooleanStrings() {
        XCTAssertEqual(Telemetry.Param.flag(.hadFindings, true).keyValue.1, "true")
        XCTAssertEqual(Telemetry.Param.flag(.pdf, false).keyValue.1, "false")
    }

    /// Total-coverage guarantee: EVERY integer a count could take — negative,
    /// zero, small, huge, Int.max — maps to a non-empty bucket, and anything
    /// above the top range lands in the `+` catch-all. No value can fall through.
    func testEveryCountKeyAlwaysBuckets() {
        let probes = [Int.min, -1, 0, 1, 5, 99, 100, 500, 100_000, 100_001,
                      1_000_000, Int.max]
        for key in [Telemetry.Param.CountKey.files, .photos, .findings, .high,
                    .medium, .low, .aiUpRanked, .aiDownRanked, .aiUnchanged,
                    .distinctValidatorTypes] {
            for n in probes {
                let v = Telemetry.Param.count(key, n).keyValue.1
                XCTAssertFalse(v.isEmpty, "\(key.rawValue)(\(n)) produced no bucket")
            }
            // The largest possible input must be the unbounded catch-all.
            let top = Telemetry.Param.count(key, Int.max).keyValue.1
            XCTAssertTrue(top.hasSuffix("+"),
                          "\(key.rawValue)(Int.max) = \(top); the top bucket must be an unbounded catch-all")
        }
    }
}
