// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Covers the expanded telemetry metrics: the new sensitive-tier count keys, the
/// closed `Choice` categoricals (file category, AI capability, duration, band),
/// the registry-bound ValidatorID, and the derived-metric helpers. Every value
/// that can leave the device is a closed enum's rawValue or a bucket — never a
/// free-form or content-derived string.
final class TelemetryExpandedTests: XCTestCase {

    // MARK: new count keys route to the sensitive tier

    func testNewCountKeysAreSensitiveTier() {
        for key in [Telemetry.Param.CountKey.medium, .low,
                    .aiUpRanked, .aiDownRanked, .aiUnchanged] {
            // 40 → sensitive "26-100" (behavioral would be "26-50").
            XCTAssertEqual(Telemetry.Param.count(key, 40).keyValue.1, "26-100",
                           "\(key.rawValue) must use the conservative sensitive tier")
        }
    }

    // MARK: file-type category mapping (extension → coarse category)

    func testFileCategoryMapping() {
        XCTAssertEqual(Telemetry.FileCategory(ext: ".PDF"), .pdf)     // case-insensitive
        XCTAssertEqual(Telemetry.FileCategory(ext: ".jpeg"), .image)
        XCTAssertEqual(Telemetry.FileCategory(ext: ".docx"), .document)
        XCTAssertEqual(Telemetry.FileCategory(ext: ".csv"), .spreadsheet)
        XCTAssertEqual(Telemetry.FileCategory(ext: ".swift"), .code)
        XCTAssertEqual(Telemetry.FileCategory(ext: ".zip"), .archive)
        XCTAssertEqual(Telemetry.FileCategory(ext: ".xyz"), .other)
    }

    func testFileCategoryFlagsArePresenceOnly() {
        let flags = Telemetry.fileCategoryFlags(exts: [".pdf", ".pdf", ".png", ".swift"])
        var map: [String: String] = [:]
        for f in flags { let (k, v) = f.keyValue; map[k] = v }
        XCTAssertEqual(map["scannedPdf"], "true")
        XCTAssertEqual(map["scannedImages"], "true")
        XCTAssertEqual(map["scannedCode"], "true")
        XCTAssertEqual(map["scannedDocument"], "false")
        XCTAssertEqual(map["scannedSpreadsheet"], "false")
        // Presence only — no count of how many PDFs (footprint→type leak).
        XCTAssertFalse(map.values.contains { $0 != "true" && $0 != "false" })
    }

    // MARK: AI capability mapping (no localized strings)

    func testAICapabilityMapsEveryCase() {
        let pairs: [(AICapability, String)] = [
            (.available, "available"), (.unsupportedOS, "unsupportedOS"),
            (.deviceNotEligible, "deviceNotEligible"),
            (.appleIntelligenceNotEnabled, "appleIntelligenceNotEnabled"),
            (.modelNotReady, "modelNotReady"), (.unavailableOther, "unavailableOther"),
        ]
        for (cap, raw) in pairs {
            let (k, v) = Telemetry.Param.choice(.aiCapability(.init(cap))).keyValue
            XCTAssertEqual(k, "aiCapability")
            XCTAssertEqual(v, raw)
        }
    }

    // MARK: duration + band

    func testDurationBuckets() {
        XCTAssertEqual(Telemetry.DurationBucket(seconds: 0.4).rawValue, "<1s")
        XCTAssertEqual(Telemetry.DurationBucket(seconds: 3).rawValue, "1-5s")
        XCTAssertEqual(Telemetry.DurationBucket(seconds: 20).rawValue, "5-30s")
        XCTAssertEqual(Telemetry.DurationBucket(seconds: 90).rawValue, "30-120s")
        XCTAssertEqual(Telemetry.DurationBucket(seconds: 300).rawValue, "120s+")
    }

    func testTopBand() {
        XCTAssertEqual(Telemetry.topBand(high: 2, medium: 5, low: 9), .high)
        XCTAssertEqual(Telemetry.topBand(high: 0, medium: 1, low: 9), .medium)
        XCTAssertEqual(Telemetry.topBand(high: 0, medium: 0, low: 3), .low)
        XCTAssertEqual(Telemetry.topBand(high: 0, medium: 0, low: 0), .none)
    }

    // MARK: distinct-validator BREADTH (count only — never which validators)

    func testDistinctValidatorCountDedupes() {
        func finding(_ validator: String) -> Finding {
            Finding(type: "X", validator: validator, confidence: .high,
                    confidenceScore: 95, line: 1, masked: "•", matchText: "",
                    rationale: "", verdict: "uncertain", ordinal: 0)
        }
        // 3 findings from 2 distinct validators → breadth 2 (dedup by validator).
        let file = FileFindings(path: "/p", name: "p", findingCount: 3, high: 3, medium: 0, low: 0,
                                incomplete: false, error: "",
                                findings: [finding("SSN"), finding("SSN"), finding("EMAIL")])
        XCTAssertEqual(Telemetry.distinctValidatorCount(in: [file]), 2)
        // Reported through the SENSITIVE tier — breadth is footprint-adjacent.
        XCTAssertEqual(Telemetry.Param.count(.distinctValidatorTypes, 2).keyValue.1, "2")
        XCTAssertEqual(Telemetry.Param.count(.distinctValidatorTypes, 40).keyValue.1, "26-100")
    }

    // MARK: detectors-enabled fraction (config posture — coarse, not the combo)

    func testDetectorsEnabledFraction() {
        XCTAssertEqual(Telemetry.FractionBucket(enabled: 19, total: 19), .all)
        XCTAssertEqual(Telemetry.FractionBucket(enabled: 0, total: 19), .none)
        XCTAssertEqual(Telemetry.FractionBucket(enabled: 18, total: 19), .most)   // ~0.95
        XCTAssertEqual(Telemetry.FractionBucket(enabled: 10, total: 19), .half)   // ~0.53
        XCTAssertEqual(Telemetry.FractionBucket(enabled: 5, total: 19), .few)     // ~0.26
        XCTAssertEqual(Telemetry.FractionBucket(enabled: 2, total: 19), .minimal) // ~0.10
        XCTAssertEqual(Telemetry.FractionBucket(enabled: 0, total: 0), .none)     // guard
        // Emitted as a closed enum rawValue, never the exact toggle combination.
        let (k, v) = Telemetry.Param.choice(.detectorsEnabled(.half)).keyValue
        XCTAssertEqual(k, "detectorsEnabled")
        XCTAssertEqual(v, "half")
    }
}
