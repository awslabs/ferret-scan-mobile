// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Pins `FindingSignature`'s identity and the two Insights numbers derived from it.
///
/// `masked` erases the value's characters, so WITHOUT an occurrence index the identity
/// is value-BLIND: several DIFFERENT values of the same shape on one line collapse into
/// a single signature, and the two findings that lost the race are gone before anything
/// is persisted. Both user-facing numbers derived from that set were wrong:
///
///   • `All-Time Total` could display LOWER than `Active Findings` — impossible on its
///     face — because `currentExposure.total` sums RAW counts while
///     `totalUniqueFindings` counts COLLAPSED signatures. Measured on the reference
///     10 MB .docx: 75 raw findings persisted as 35 signatures.
///   • `New (Last Scan)` missed a genuinely new value landing on an already-flagged
///     line, so no notification fired.
///
/// `occurrence` — the index within a same-shape group, in the engine's deterministic
/// order — is what separates them. See
/// `docs/ios-issue-insights-signature-occurrence.md`.
@MainActor
final class InsightsDeltaTests: XCTestCase {

    // MARK: - helpers

    private func finding(_ masked: String, line: Int, type: String = "SSN",
                         validator: String = "ssn",
                         confidence: Confidence = .high) -> Finding {
        Finding(type: type, validator: validator, confidence: confidence,
                confidenceScore: 100, line: line, masked: masked, matchText: "",
                rationale: "", verdict: "")
    }

    private func file(_ path: String, _ findings: [Finding]) -> [String: FileFindings] {
        [path: FileFindings(path: path, name: (path as NSString).lastPathComponent,
                            findingCount: findings.count,
                            high: findings.filter { $0.confidence == .high }.count,
                            medium: findings.filter { $0.confidence == .medium }.count,
                            low: findings.filter { $0.confidence == .low }.count,
                            incomplete: false, error: "", findings: findings)]
    }

    private func newStore() -> InsightsStore {
        InsightsStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true))
    }

    // MARK: - 1. distinct same-shape values must not collapse

    func testThreeSameShapeValuesOnOneLineYieldThreeSignatures() throws {
        let store = newStore()
        // Three DIFFERENT SSNs, all on line 1 -> all mask to "•••-••-••••".
        let three = (0..<3).map { _ in finding("•••-••-••••", line: 1) }
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/roster.tsv", three))
        let rec = try XCTUnwrap(store.records.last)

        XCTAssertEqual(rec.totalFindings, 3, "the raw per-scan total was always correct")
        XCTAssertEqual(rec.findings.count, 3,
                       "three DIFFERENT values must persist as three signatures — they "
                       + "share a mask SHAPE, they are not the same value")
        XCTAssertEqual(rec.totalFindings, rec.findings.count,
                       "raw count and persisted signature count must agree once distinct "
                       + "values stop collapsing")
    }

    // MARK: - 2. THE INVARIANT that would have caught this on sight

    func testAllTimeTotalIsNeverLowerThanActiveFindings() {
        let store = newStore()
        // 6 same-shape SSNs on one line: the shape that inverted the tiles.
        let six = (0..<6).map { _ in finding("•••-••-••••", line: 1) }
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/roster.tsv", six))

        let active = store.currentExposure.total       // sums RAW totalFindings
        let allTime = store.totalUniqueFindings        // counts DISTINCT signatures
        XCTAssertGreaterThanOrEqual(allTime, active,
            "All-Time Total (\(allTime)) must never display lower than Active Findings "
            + "(\(active)). currentExposure.total sums raw counts while totalUniqueFindings "
            + "counts signatures, so the tiles invert whenever signatures collapse.")
    }

    // MARK: - 3. the delta must see a new value on an already-flagged line

    func testNewValueOnAnAlreadyFlaggedLineIsCountedAsNew() throws {
        let store = newStore()
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/roster.tsv",
                                              (0..<2).map { _ in finding("•••-••-••••", line: 1) }))
        // A THIRD, different SSN appended to the SAME line.
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/roster.tsv",
                                              (0..<3).map { _ in finding("•••-••-••••", line: 1) }))
        let second = try XCTUnwrap(store.records.last)

        XCTAssertEqual(second.totalFindings, 3, "the raw total rises 2 -> 3")
        XCTAssertEqual(second.newFindingsCount, 1,
                       "a genuinely new value on an already-flagged line must count as new; "
                       + "a value-blind signature made it invisible to the set difference")
    }

    /// Control: a new value on a NEW line was always detected.
    func testNewValueOnANewLineIsCountedAsNew() throws {
        let store = newStore()
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/roster.tsv", [finding("•••-••-••••", line: 1)]))
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/roster.tsv",
                                              [finding("•••-••-••••", line: 1),
                                               finding("•••-••-••••", line: 2)]))
        XCTAssertEqual(try XCTUnwrap(store.records.last).newFindingsCount, 1,
                       "a new line yields a new signature, so the delta works there")
    }

    // MARK: - 4. stability: identical re-scan, and deletion of an earlier finding

    func testIdenticalRescanReportsNothingNew() throws {
        let store = newStore()
        let three = (0..<3).map { _ in finding("•••-••-••••", line: 1) }
        for _ in 0..<2 {
            store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                             findingsByPath: file("/f/roster.tsv", three))
        }
        XCTAssertEqual(try XCTUnwrap(store.records.last).newFindingsCount, 0,
                       "re-scanning unchanged content must report 0 new")
    }

    /// The case that fails if the index is file-wide (like `Finding.ordinal`) rather
    /// than per-group: deleting an early finding would shift every later index, so
    /// untouched findings would report as new.
    func testDeletingAnEarlierFindingDoesNotMakeSurvivorsLookNew() throws {
        let store = newStore()
        // Two groups: an SSN on line 1, and two same-shape emails on line 9.
        let before = [finding("•••-••-••••", line: 1),
                      finding("••••@••••.•••", line: 9, type: "BUSINESS", validator: "email"),
                      finding("••••@••••.•••", line: 9, type: "BUSINESS", validator: "email")]
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/doc.txt", before))
        // The line-1 SSN is removed; the two line-9 emails are untouched.
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/doc.txt", Array(before.dropFirst())))

        XCTAssertEqual(try XCTUnwrap(store.records.last).newFindingsCount, 0,
                       "removing an EARLIER finding must not renumber the survivors — "
                       + "occurrence is scoped to its own group, not the whole file")
    }

    // MARK: - 5. legacy history decodes, and is not re-reported as new

    func testLegacyRecordsWithoutOccurrenceDecodeAndAreNotNew() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // A record written BEFORE `occurrence` existed: the key is absent entirely.
        let legacy = """
        [{"id":"\(UUID().uuidString)","date":\(Date().timeIntervalSinceReferenceDate),\
        "folderPath":"/f","folderName":"f","totalFiles":1,"totalFindings":1,\
        "highCount":1,"mediumCount":0,"lowCount":0,"newFindingsCount":1,\
        "findings":[{"filePath":"/f/doc.txt","validator":"ssn","type":"SSN",\
        "line":1,"masked":"•••-••-••••","confidence":"HIGH"}]}]
        """
        try legacy.data(using: .utf8)!.write(to: dir.appendingPathComponent("scan_history.json"))

        let store = InsightsStore(directory: dir)
        XCTAssertEqual(store.records.count, 1,
                       "legacy JSON with no `occurrence` must still decode — a required "
                       + "field would drop the record and silently erase history")

        // Re-scanning that same finding must not report it as new.
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/doc.txt", [finding("•••-••-••••", line: 1)]))
        XCTAssertEqual(try XCTUnwrap(store.records.last).newFindingsCount, 0,
                       "a legacy finding decodes with occurrence 0 — exactly the identity "
                       + "it was written with — so re-scanning it is not new")
    }

    // MARK: - 6. round-trip through the persisted file

    func testOccurrenceSurvivesEncodeDecode() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = InsightsStore(directory: dir)
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/roster.tsv",
                                              (0..<3).map { _ in finding("•••-••-••••", line: 1) }))
        XCTAssertEqual(try XCTUnwrap(store.records.last).findings.count, 3)

        // A second store over the same directory reads the persisted file.
        let reloaded = InsightsStore(directory: dir)
        XCTAssertEqual(try XCTUnwrap(reloaded.records.last).findings.count, 3,
                       "occurrence must survive the encode/decode round-trip, else the "
                       + "signatures re-collapse on next launch")
    }

    // MARK: - the intentional part: a band wobble is still not "new"

    func testConfidenceWobbleIsStillNotNew() throws {
        let store = newStore()
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/doc.txt",
                                              [finding("•••-••-••••", line: 1, confidence: .high)]))
        // Same finding, different band — must NOT count as new.
        store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                         findingsByPath: file("/f/doc.txt",
                                              [finding("•••-••-••••", line: 1, confidence: .medium)]))
        XCTAssertEqual(try XCTUnwrap(store.records.last).newFindingsCount, 0,
                       "confidence is deliberately excluded from identity — a band wobble "
                       + "between scans must not be reported as a new finding")
    }
}
