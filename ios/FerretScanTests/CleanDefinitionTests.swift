// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// "Clean" must mean the same thing on every surface, and it must never mean
/// "findingCount == 0".
///
/// A failed extraction returns `findingCount: 0` with an **empty** error, so nothing
/// but `incomplete` separates it from a genuinely clean file. The measured fixture is
/// a deflated `.docx` with no `word/document.xml`: it demonstrably contains an SSN and
/// comes back `findingCount: 0, error: "", incomplete: true`
/// (`mobile-shared/incomplete_reason_test.go` pins that at the facade).
///
/// Nine surfaces open-coded `findingCount == 0` and only the file-detail screen
/// checked all three conditions, so these tests assert the shared predicate AND the
/// surfaces that consume it — a predicate nobody uses fixes nothing.
@MainActor
final class CleanDefinitionTests: XCTestCase {

    // MARK: - Fixtures

    private func file(_ name: String, findings: Int = 0, high: Int = 0,
                      incomplete: Bool = false, error: String = "") -> FileFindings {
        FileFindings(path: "/f/\(name)", name: name, findingCount: findings,
                     high: high, medium: 0, low: findings - high,
                     incomplete: incomplete, error: error,
                     findings: (0..<findings).map {
                         Finding(type: "SSN", validator: "ssn",
                                 confidence: high > 0 ? .high : .low,
                                 confidenceScore: 50, line: 1, masked: "•••-••-••••",
                                 matchText: "", rationale: "", verdict: "match", ordinal: $0)
                     })
    }

    private func doc(_ name: String) -> FoundDocument {
        FoundDocument(path: "/f/\(name)", name: name, ext: ".docx", size: 1, sizeHuman: "1 B")
    }

    // MARK: - The predicate itself

    func testVerifiedCleanRequiresAllThreeConditions() {
        XCTAssertTrue(file("ok").isVerifiedClean, "no findings, no error, fully read → clean")

        XCTAssertFalse(file("partial", incomplete: true).isVerifiedClean,
                       "a file the engine did not finish reading is NOT clean — this is the "
                       + "case with an empty error, where nothing else in the payload says so")
        XCTAssertFalse(file("broken", error: "could not parse").isVerifiedClean,
                       "a file that errored is NOT clean")
        XCTAssertFalse(file("hits", findings: 1).isVerifiedClean,
                       "a file with findings is obviously not clean")
    }

    func testNotFullyExaminedCoversErrorAndIncompleteIncludingWithFindings() {
        XCTAssertTrue(file("partial", incomplete: true).notFullyExamined)
        XCTAssertTrue(file("broken", error: "x").notFullyExamined)
        XCTAssertFalse(file("ok").notFullyExamined)
        // A partial scan can still surface real matches; the caveat applies to both.
        XCTAssertTrue(file("both", findings: 2, incomplete: true).notFullyExamined)
    }

    // MARK: - The surfaces

    /// The results list is the surface users scan for reassurance, so a green seal
    /// there is the product's core claim.
    func testResultsListDoesNotBucketAnUnreadFileAsClean() {
        let f = file("payroll.docx", incomplete: true)
        let sections = DocumentOrganizer.organize(
            [doc("payroll.docx")], findings: [f.path: f],
            group: .findings, sort: .name, search: "")
        let titles = sections.map(\.title)
        XCTAssertTrue(titles.contains { $0.hasPrefix("Not fully examined") },
                      "expected a Not-fully-examined section; got \(titles)")
        XCTAssertFalse(titles.contains { $0.hasPrefix("Clean") },
                       "an unread file must not appear under Clean; got \(titles)")
    }

    func testResultsListStillBucketsAGenuinelyCleanFileAsClean() {
        let f = file("notes.txt")
        let titles = DocumentOrganizer.organize(
            [doc("notes.txt")], findings: [f.path: f],
            group: .findings, sort: .name, search: "").map(\.title)
        XCTAssertTrue(titles.contains { $0.hasPrefix("Clean") },
                      "the clean case must not regress; got \(titles)")
    }

    /// Filtering to "Clean only" is an explicit request for the files that are fine.
    func testCleanOnlyFilterExcludesUnreadFiles() {
        let clean = file("ok.txt")
        let unread = file("payroll.docx", incomplete: true)
        let rows = ResultsFilterer.fileRows(
            documents: [doc("ok.txt"), doc("payroll.docx")],
            findingsByPath: [clean.path: clean, unread.path: unread],
            health: .cleanOnly, search: "")
        XCTAssertEqual(rows.map(\.doc.name), ["ok.txt"],
                       "Clean only must not include a file the engine could not read")
    }

    // MARK: - The dashboard counts

    func testCountsSeparateCleanFromNotExamined() {
        let vm = ScanViewModel()
        let clean = file("a.txt"), unread = file("b.docx", incomplete: true)
        let broken = file("c.pdf", error: "boom"), hits = file("d.txt", findings: 1)
        vm.documents = [doc("a.txt"), doc("b.docx"), doc("c.pdf"), doc("d.txt")]
        vm.findingsByPath = [clean.path: clean, unread.path: unread,
                             broken.path: broken, hits.path: hits]

        XCTAssertEqual(vm.filesVerifiedClean, 1, "only a.txt is clean")
        XCTAssertEqual(vm.filesNotFullyExamined, 2, "b.docx and c.pdf")
        XCTAssertEqual(vm.filesNotExaminedWithoutFindings, 2)
        XCTAssertEqual(vm.filesWithHits, 1)
        // The old math: 4 documents - 1 with hits = 3 "clean". Two of those three
        // were files the engine never read.
        XCTAssertNotEqual(vm.documents.count - vm.filesWithHits, vm.filesVerifiedClean,
                          "this asserts the OLD subtraction disagrees — if it ever matches, "
                          + "the fixture stopped covering the case")
    }

    /// A file that produced no result at all is in `documents` but not in
    /// `findingsByPath`. The subtraction swept it into green.
    func testFileWithNoResultIsNotCountedClean() {
        let vm = ScanViewModel()
        let clean = file("a.txt")
        vm.documents = [doc("a.txt"), doc("unreadable.bin")]
        vm.findingsByPath = [clean.path: clean]
        XCTAssertEqual(vm.filesVerifiedClean, 1)
        XCTAssertEqual(vm.filesWithNoResult, 1, "the file with no result must be visible as such")
    }

    /// The dashboard's stacked bar divides its width by `documents.count + skipped`.
    /// If the tiers do not sum to exactly that, the bar silently overflows or
    /// under-fills — which is how a display bug hides a counting bug.
    func testDashboardTiersSumToTheBarTotal() {
        let vm = ScanViewModel()
        let files = [file("a.txt"), file("b.docx", incomplete: true),
                     file("c.pdf", error: "boom"), file("d.txt", findings: 1, high: 1),
                     file("e.txt", findings: 1), file("f.txt", findings: 2, incomplete: true)]
        vm.documents = files.map { doc($0.name) } + [doc("noresult.bin")]
        vm.findingsByPath = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
        vm.skipped = 3

        let tiers = vm.filesWithHigh
            + vm.filesWithFindingsNoHigh
            + vm.filesNotExaminedWithoutFindings
            + vm.filesVerifiedClean
            + (vm.skipped + vm.filesWithNoResult)
        XCTAssertEqual(tiers, vm.documents.count + vm.skipped,
                       "the bar's tiers must partition the total exactly — "
                       + "high=\(vm.filesWithHigh) other=\(vm.filesWithFindingsNoHigh) "
                       + "notExamined=\(vm.filesNotExaminedWithoutFindings) "
                       + "clean=\(vm.filesVerifiedClean) "
                       + "unscanned=\(vm.skipped + vm.filesWithNoResult)")
    }

    /// f.txt has findings AND is incomplete. It must be counted once, in the findings
    /// tier — double-counting it is what overflows the bar.
    func testAFileWithBothFindingsAndPartialCoverageIsCountedOnce() {
        let vm = ScanViewModel()
        let both = file("f.txt", findings: 2, incomplete: true)
        vm.documents = [doc("f.txt")]
        vm.findingsByPath = [both.path: both]
        XCTAssertEqual(vm.filesWithHits, 1)
        XCTAssertEqual(vm.filesNotExaminedWithoutFindings, 0, "already counted in the findings tier")
        XCTAssertEqual(vm.filesVerifiedClean, 0)
        XCTAssertEqual(vm.filesNotFullyExamined, 1, "but messaging still knows it was partial")
    }
}
