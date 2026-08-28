// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

final class DocumentOrganizerTests: XCTestCase {

    private func doc(_ name: String, ext: String, size: Int64 = 100) -> FoundDocument {
        FoundDocument(path: "/x/\(name)", name: name, ext: ext, size: size, sizeHuman: "\(size) B")
    }

    /// Builds a row with REAL findings in the requested bands.
    ///
    /// It used to pass `findingCount: high+medium+low` with an EMPTY findings array — the one
    /// place in the codebase where the counts deliberately disagreed with the array. That
    /// worked only while the counts were caller-supplied; now they are derived, so an empty
    /// array means zero findings and every fixture row classified as Clean.
    ///
    /// Fixed by giving it findings rather than by keeping a count-accepting initializer:
    /// retaining one would preserve exactly the hole (a count outliving the array it
    /// describes) that deriving them exists to close.
    private func findings(_ path: String, high: Int, medium: Int, low: Int) -> FileFindings {
        func band(_ c: Confidence, _ n: Int, from line: Int) -> [Finding] {
            (0..<n).map { i in
                Finding(type: "SSN", validator: "ssn", confidence: c,
                        confidenceScore: c == .high ? 95 : c == .medium ? 60 : 20,
                        line: line + i, masked: "•••-••-••••", matchText: "",
                        rationale: "", verdict: "match", ordinal: line + i)
            }
        }
        let all = band(.high, high, from: 1)
            + band(.medium, medium, from: 100)
            + band(.low, low, from: 200)
        return FileFindings(path: path, name: (path as NSString).lastPathComponent,
                            incomplete: false, error: "", findings: all)
    }

    private let sample = [
        "report.pdf": ".pdf", "data.csv": ".csv", "photo.jpg": ".jpg",
        "main.go": ".go", "config.yaml": ".yaml", "notes.txt": ".txt",
    ]

    private func sampleDocs() -> [FoundDocument] {
        sample.map { doc($0.key, ext: $0.value) }
    }

    func testGroupByTypeSectionsAndOrder() {
        let sections = DocumentOrganizer.organize(
            sampleDocs(), findings: [:], group: .type, sort: .name, search: "")
        let titles = sections.map(\.title)
        // Documents (pdf, txt) should come before Images, Code, etc. by category order.
        XCTAssertTrue(titles.contains { $0.hasPrefix("Documents") })
        XCTAssertTrue(titles.contains { $0.hasPrefix("Spreadsheets") })
        XCTAssertTrue(titles.contains { $0.hasPrefix("Images") })
        XCTAssertTrue(titles.contains { $0.hasPrefix("Code") })
        // Documents section holds report.pdf + notes.txt.
        let docsSection = sections.first { $0.title.hasPrefix("Documents") }
        XCTAssertEqual(docsSection?.count, 2)
    }

    func testSearchFilters() {
        let sections = DocumentOrganizer.organize(
            sampleDocs(), findings: [:], group: .none, sort: .name, search: "config")
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].documents.map(\.name), ["config.yaml"])
    }

    func testSearchIsCaseInsensitive() {
        let sections = DocumentOrganizer.organize(
            sampleDocs(), findings: [:], group: .none, sort: .name, search: "REPORT")
        XCTAssertEqual(sections.first?.documents.first?.name, "report.pdf")
    }

    func testSortLargestFirst() {
        let docs = [doc("small.txt", ext: ".txt", size: 10),
                    doc("big.txt", ext: ".txt", size: 9000),
                    doc("mid.txt", ext: ".txt", size: 500)]
        let sections = DocumentOrganizer.organize(docs, findings: [:], group: .none, sort: .sizeDesc, search: "")
        XCTAssertEqual(sections.first?.documents.map(\.name), ["big.txt", "mid.txt", "small.txt"])
    }

    func testGroupByFindingsBucketsWorstFirst() {
        let docs = [doc("clean.txt", ext: ".txt"), doc("risky.csv", ext: ".csv"),
                    doc("meh.md", ext: ".md"), doc("unscanned.pdf", ext: ".pdf")]
        let f: [String: FileFindings] = [
            "/x/clean.txt": findings("/x/clean.txt", high: 0, medium: 0, low: 0),
            "/x/risky.csv": findings("/x/risky.csv", high: 2, medium: 1, low: 0),
            "/x/meh.md": findings("/x/meh.md", high: 0, medium: 0, low: 3),
            // unscanned.pdf intentionally absent from findings
        ]
        let sections = DocumentOrganizer.organize(docs, findings: f, group: .findings, sort: .findingsDesc, search: "")
        let titles = sections.map(\.title)
        XCTAssertEqual(titles.first, "Needs review · 1")
        XCTAssertTrue(titles.contains("Low confidence · 1"))
        XCTAssertTrue(titles.contains("Clean · 1"))
        XCTAssertTrue(titles.contains("Not scanned · 1"))
    }

    func testEmptyResultForNoMatch() {
        let sections = DocumentOrganizer.organize(
            sampleDocs(), findings: [:], group: .type, sort: .name, search: "zzz-nope")
        XCTAssertTrue(sections.isEmpty)
    }

    func testUngroupedSingleSectionCountLabel() {
        let sections = DocumentOrganizer.organize(
            sampleDocs(), findings: [:], group: .none, sort: .name, search: "")
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].title, "6 documents")
    }
}
