// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Covers the Insights persistence + dedup logic: cross-scan "new" diffing,
/// current-exposure aggregation, per-location latest selection, and the
/// non-destructive load that guards against history-wiping on decode failure.
@MainActor
final class InsightsStoreTests: XCTestCase {

    private var tmpDir: URL!

    override func setUpWithError() throws {
        tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("insights-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmpDir)
    }

    // MARK: - Helpers

    private func finding(_ type: String, _ conf: Confidence, line: Int,
                         masked: String = "•••") -> Finding {
        Finding(type: type, validator: type.lowercased(), confidence: conf,
                confidenceScore: conf == .high ? 95 : conf == .medium ? 70 : 40,
                line: line, masked: masked, matchText: "", rationale: "", verdict: "")
    }

    private func file(_ path: String, _ findings: [Finding]) -> FileFindings {
        FileFindings(path: path, name: (path as NSString).lastPathComponent,
                     findingCount: findings.count,
                     high: findings.filter { $0.confidence == .high }.count,
                     medium: findings.filter { $0.confidence == .medium }.count,
                     low: findings.filter { $0.confidence == .low }.count,
                     incomplete: false, error: "", findings: findings)
    }

    // MARK: - Dedup / new-findings

    // MARK: - Shared key helpers (guard against writer/reader drift)

    /// The band-key writers (ScanViewModel / PhotoOCRScanner) build the key from a
    /// path + Finding fields; the reader (InsightsStore) builds it from a
    /// FindingSignature. Both must produce the identical string or Insights band
    /// rewrites silently no-op. Lock the contract.
    func testBandKeyStaticMatchesSignatureInstance() {
        let sig = FindingSignature(filePath: "/docs/a.txt", validator: "ssn",
                                   type: "SSN", line: 10, masked: "•••", confidence: "HIGH")
        let writerKey = FindingSignature.bandKey(filePath: "/docs/a.txt", validator: "ssn",
                                                 type: "SSN", line: 10, masked: "•••")
        XCTAssertEqual(sig.bandKey, writerKey)
        XCTAssertEqual(writerKey, "/docs/a.txt|ssn|SSN|10|•••")
        // Confidence must NOT be part of the key (it's excluded from identity).
        XCTAssertFalse(sig.bandKey.contains("HIGH"))
    }

    /// The AI-verdict overlay key and file-qualified row ids share one builder.
    func testQualifiedIDShape() {
        let f = finding("SSN", .high, line: 3)
        XCTAssertEqual(f.qualifiedID(inFileAt: "/docs/a.txt"), "/docs/a.txt#\(f.id)")
    }

    func testFirstScanCountsAllAsNew() {
        let store = InsightsStore(directory: tmpDir)
        let f = file("/docs/a.txt", [finding("SSN", .high, line: 1),
                                     finding("EMAIL", .low, line: 2)])
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": f])
        XCTAssertEqual(store.records.last?.newFindingsCount, 2)
    }

    func testRescanSameFolderReportsOnlyGenuinelyNew() {
        let store = InsightsStore(directory: tmpDir)
        let first = file("/docs/a.txt", [finding("SSN", .high, line: 1)])
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": first])

        // Second scan: same SSN (not new) + a new EMAIL.
        let second = file("/docs/a.txt", [finding("SSN", .high, line: 1),
                                          finding("EMAIL", .medium, line: 5)])
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": second])
        XCTAssertEqual(store.records.last?.newFindingsCount, 1, "only the EMAIL is new")
    }

    func testConfidenceChangeIsNotNew() {
        let store = InsightsStore(directory: tmpDir)
        let first = file("/docs/a.txt", [finding("SSN", .medium, line: 1)])
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": first])
        // Same finding, confidence bumped high — must NOT count as new.
        let second = file("/docs/a.txt", [finding("SSN", .high, line: 1)])
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": second])
        XCTAssertEqual(store.records.last?.newFindingsCount, 0)
    }

    func testBreakdownByDimension() {
        let store = InsightsStore(directory: tmpDir)
        let f = file("/docs/a.txt", [finding("SSN", .high, line: 1),
                                     finding("SSN", .high, line: 2),
                                     finding("EMAIL", .low, line: 3)])
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": f])

        // By type: SSN=2, EMAIL=1, most-common first.
        let byType = store.uniqueFindings(by: .type)
        XCTAssertEqual(byType.first?.key, "SSN")
        XCTAssertEqual(byType.first?.count, 2)

        // By risk: High=2, Low=1, ordered High→Low.
        let byRisk = store.uniqueFindings(by: .risk)
        XCTAssertEqual(byRisk.map(\.key), ["HIGH", "LOW"])
        XCTAssertEqual(byRisk.first?.count, 2)

        // By location: grouped by the scan's stable folderName, not file paths.
        let byLoc = store.uniqueFindings(by: .location)
        XCTAssertEqual(byLoc.count, 1)
        XCTAssertEqual(byLoc.first?.key, "docs")
        XCTAssertEqual(byLoc.first?.count, 3)
    }

    func testLocationGroupingIsStableAcrossRescans() {
        // Two scans of the SAME folder must collapse to ONE location row (the bug
        // the user saw: repeated "DemoDocs" rows from churny absolute paths).
        let store = InsightsStore(directory: tmpDir)
        let f = file("/docs/a.txt", [finding("SSN", .high, line: 1)])
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": f])
        // Re-scan the same folder (different absolute container path is irrelevant —
        // folderName is what groups).
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": f])
        let byLoc = store.uniqueFindings(by: .location)
        XCTAssertEqual(byLoc.count, 1, "same folder name → one location row")
        XCTAssertEqual(byLoc.first?.count, 1, "same finding across scans dedups")
    }

    func testApplyEffectiveConfidenceMovesRiskSplitAndReverts() {
        let store = InsightsStore(directory: tmpDir)
        let f = file("/docs/a.txt", [finding("SSN", .high, line: 1, masked: "•1"),
                                     finding("SSN", .high, line: 2, masked: "•2")])
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": f])
        XCTAssertEqual(store.currentExposure.high, 2)
        XCTAssertEqual(store.currentExposure.low, 0)

        // Store-level mechanism test: applying an effective HIGH→LOW split moves the
        // Insights exposure risk split (the store applies whatever bands it's given;
        // it's agnostic to how they're derived). Band key is
        // "filePath|validator|type|line|masked" (matches FindingSignature identity).
        let bands = ["/docs/a.txt|ssn|SSN|1|•1": "LOW", "/docs/a.txt|ssn|SSN|2|•2": "LOW"]
        store.applyEffectiveConfidence(folderPath: "/docs", high: 0, medium: 0, low: 2,
                                       bandBySignatureKey: bands)
        XCTAssertEqual(store.currentExposure.high, 0)
        XCTAssertEqual(store.currentExposure.low, 2)
        XCTAssertEqual(store.currentExposure.total, 2, "count unchanged; only severity moved")
        // Risk breakdown reflects it too.
        XCTAssertEqual(store.uniqueFindings(by: .risk).first?.key, "LOW")

        // Undo (re-apply engine numbers) reverts.
        let engineBands = ["/docs/a.txt|ssn|SSN|1|•1": "HIGH", "/docs/a.txt|ssn|SSN|2|•2": "HIGH"]
        store.applyEffectiveConfidence(folderPath: "/docs", high: 2, medium: 0, low: 0,
                                       bandBySignatureKey: engineBands)
        XCTAssertEqual(store.currentExposure.high, 2)
        XCTAssertEqual(store.currentExposure.low, 0)
    }

    func testApplyEffectiveConfidenceDoesNotBreakDedup() {
        // Rewriting confidence must NOT make a rescan think findings are "new"
        // (confidence is excluded from signature identity).
        let store = InsightsStore(directory: tmpDir)
        let f = file("/docs/a.txt", [finding("SSN", .high, line: 1, masked: "•1")])
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": f])
        store.applyEffectiveConfidence(folderPath: "/docs", high: 0, medium: 0, low: 1,
                                       bandBySignatureKey: ["/docs/a.txt|ssn|SSN|1|•1": "LOW"])
        // Re-scan same folder/finding → still 0 new (identity ignores confidence).
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": f])
        XCTAssertEqual(store.records.last?.newFindingsCount, 0)
    }

    func testDifferentFoldersDoNotCollide() {
        let store = InsightsStore(directory: tmpDir)
        let a = file("/docsA/x.txt", [finding("SSN", .high, line: 1)])
        let b = file("/docsB/x.txt", [finding("SSN", .high, line: 1)])
        store.recordScan(folderPath: "/docsA", folderName: "A", totalFiles: 1,
                         findingsByPath: ["/docsA/x.txt": a])
        store.recordScan(folderPath: "/docsB", folderName: "B", totalFiles: 1,
                         findingsByPath: ["/docsB/x.txt": b])
        // Same masked SSN on line 1 but different file path → both are unique.
        XCTAssertEqual(store.totalUniqueFindings, 2)
    }

    // MARK: - Current exposure

    func testCurrentExposureSumsLatestPerLocation() {
        let store = InsightsStore(directory: tmpDir)
        // docs: 2 findings; downloads: 1 finding.
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": file("/docs/a.txt",
                            [finding("SSN", .high, line: 1), finding("EMAIL", .low, line: 2)])])
        store.recordScan(folderPath: "/dl", folderName: "downloads", totalFiles: 1,
                         findingsByPath: ["/dl/b.txt": file("/dl/b.txt",
                            [finding("VISA", .high, line: 3)])])
        let ex = store.currentExposure
        XCTAssertEqual(ex.total, 3)
        XCTAssertEqual(ex.high, 2)
        XCTAssertEqual(ex.low, 1)
        XCTAssertEqual(store.currentLocationCount, 2)
    }

    func testRescanReplacesNotAccumulatesInExposure() {
        let store = InsightsStore(directory: tmpDir)
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": file("/docs/a.txt",
                            [finding("SSN", .high, line: 1)])])
        // Re-scan same folder, now with 3 findings — exposure reflects the LATEST.
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": file("/docs/a.txt",
                            [finding("SSN", .high, line: 1), finding("SSN", .high, line: 2),
                             finding("EMAIL", .medium, line: 3)])])
        XCTAssertEqual(store.currentExposure.total, 3, "latest scan of the location wins")
    }

    // MARK: - Trend (active exposure over time)

    func testTrendActiveExposureRisesAndFallsWithRescans() {
        let store = InsightsStore(directory: tmpDir)
        // 1) docs: 5 findings → active 5
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": file("/docs/a.txt",
                            (1...5).map { finding("SSN", .high, line: $0) })])
        // 2) dl: 0 findings (clean scan) → active still 5 (docs unchanged)
        store.recordScan(folderPath: "/dl", folderName: "downloads", totalFiles: 1,
                         findingsByPath: [:])
        // 3) re-scan docs, now cleaner: 2 findings → active 2 (docs REPLACED)
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": file("/docs/a.txt",
                            (1...2).map { finding("SSN", .high, line: $0) })])

        let trend = store.trendData()
        XCTAssertEqual(trend.map(\.activeExposure), [5, 5, 2],
                       "active total: rises with docs, flat on clean dl, falls on cleaner re-scan")
        // Last trend point must equal the headline currentExposure.
        XCTAssertEqual(trend.last?.activeExposure, store.currentExposure.total)
    }

    // MARK: - Persistence robustness

    func testHistoryPersistsAcrossReload() {
        let store = InsightsStore(directory: tmpDir)
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": file("/docs/a.txt",
                            [finding("SSN", .high, line: 1)])])
        // New store on the same directory should load the record.
        let reloaded = InsightsStore(directory: tmpDir)
        XCTAssertEqual(reloaded.records.count, 1)
        XCTAssertEqual(reloaded.currentExposure.total, 1)
    }

    func testCorruptFileDoesNotCrashAndIsBackedUp() throws {
        let fileURL = tmpDir.appendingPathComponent("scan_history.json")
        try "{ this is not valid json ]".write(to: fileURL, atomically: true, encoding: .utf8)
        // Should not crash; starts empty.
        let store = InsightsStore(directory: tmpDir)
        XCTAssertTrue(store.records.isEmpty)
        // The corrupt file should be backed up rather than silently discarded.
        let backup = tmpDir.appendingPathComponent("scan_history.corrupt.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path),
                      "corrupt history should be preserved for recovery")
    }

    func testPartialSalvageKeepsGoodRecordsAndBacksUp() throws {
        // Write two good records, then corrupt one of the two array elements so
        // only one salvages. The good one must survive AND the original must be
        // backed up (so the dropped record isn't lost to the next save()).
        let seed = InsightsStore(directory: tmpDir)
        seed.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                        findingsByPath: ["/docs/a.txt": file("/docs/a.txt",
                           [finding("SSN", .high, line: 1)])])
        seed.recordScan(folderPath: "/dl", folderName: "downloads", totalFiles: 1,
                        findingsByPath: ["/dl/b.txt": file("/dl/b.txt",
                           [finding("VISA", .high, line: 2)])])

        // Break the SECOND record by removing a required key ("date").
        //
        // The file is a VERSIONED ENVELOPE — {"schemaVersion": N, "records": [...]} — not a
        // bare array. This test used to force-cast it to [[String: Any]], which crashed the
        // whole test host the moment the envelope was introduced. Reach through `records`
        // and write the envelope back, so the salvage path under test still sees a file
        // whose shape is current and whose second record is broken.
        let fileURL = tmpDir.appendingPathComponent("scan_history.json")
        var envelope = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any],
            "history is not a versioned envelope — did the on-disk format change?")
        var records = try XCTUnwrap(envelope["records"] as? [[String: Any]],
                                    "envelope has no records array")
        records[1].removeValue(forKey: "date")
        envelope["records"] = records
        try JSONSerialization.data(withJSONObject: envelope).write(to: fileURL)

        let store = InsightsStore(directory: tmpDir)
        XCTAssertEqual(store.records.count, 1, "the good record survives; the broken one is dropped")
        XCTAssertEqual(store.records.first?.folderName, "docs")
        // Original preserved for recovery since a record was dropped.
        let backup = tmpDir.appendingPathComponent("scan_history.corrupt.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path),
                      "partial salvage must back up the original before dropping records")
    }

    func testEmptyFileLoadsEmpty() throws {
        let fileURL = tmpDir.appendingPathComponent("scan_history.json")
        try Data().write(to: fileURL)
        let store = InsightsStore(directory: tmpDir)
        XCTAssertTrue(store.records.isEmpty)
    }

    // MARK: - Reset

    func testResetClearsHistory() {
        let store = InsightsStore(directory: tmpDir)
        store.recordScan(folderPath: "/docs", folderName: "docs", totalFiles: 1,
                         findingsByPath: ["/docs/a.txt": file("/docs/a.txt",
                            [finding("SSN", .high, line: 1)])])
        store.reset()
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertEqual(store.currentExposure.total, 0)
        // Reset must also persist (a fresh store sees no records).
        XCTAssertTrue(InsightsStore(directory: tmpDir).records.isEmpty)
    }
}
