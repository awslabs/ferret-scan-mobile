// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

final class FindingsOrganizerTests: XCTestCase {

    private func finding(_ type: String, _ conf: Confidence, score: Int, line: Int = 1,
                         verdict: String = "uncertain") -> Finding {
        Finding(type: type, validator: type.lowercased(), confidence: conf, confidenceScore: score,
                line: line, masked: "•••", matchText: "", rationale: "", verdict: verdict)
    }

    private func doc(_ name: String, ext: String) -> FoundDocument {
        FoundDocument(path: "/x/\(name)", name: name, ext: ext, size: 10, sizeHuman: "10 B")
    }

    private func fileFindings(_ path: String, _ name: String, _ fs: [Finding]) -> FileFindings {
        FileFindings(path: path, name: name,
                     findingCount: fs.count,
                     high: fs.filter { $0.confidence == .high }.count,
                     medium: fs.filter { $0.confidence == .medium }.count,
                     low: fs.filter { $0.confidence == .low }.count,
                     incomplete: false, error: "", findings: fs)
    }

    /// Two files: contacts.csv (EMAIL medium, CREDIT_CARD low), app.go (SECRETS high).
    private func fixture() -> (docs: [FoundDocument], findings: [String: FileFindings]) {
        let docs = [doc("contacts.csv", ext: ".csv"), doc("app.go", ext: ".go")]
        let findings = [
            "/x/contacts.csv": fileFindings("/x/contacts.csv", "contacts.csv", [
                finding("EMAIL", .medium, score: 75, line: 2, verdict: "likely_real"),
                finding("CREDIT_CARD", .low, score: 21, line: 2, verdict: "likely_test"),
            ]),
            "/x/app.go": fileFindings("/x/app.go", "app.go", [
                finding("SECRETS", .high, score: 95, line: 5, verdict: "likely_real"),
            ]),
        ]
        return (docs, findings)
    }

    func testFlattenGathersAllFindings() {
        let (docs, f) = fixture()
        let flat = FindingsOrganizer.flatten(docs, findings: f)
        XCTAssertEqual(flat.count, 3)
    }

    func testGroupByConfidenceHighFirst() {
        let (docs, f) = fixture()
        let flat = FindingsOrganizer.flatten(docs, findings: f)
        let sections = FindingsOrganizer.organize(flat, group: .confidence, sort: .confidenceDesc, search: "")
        XCTAssertEqual(sections.map(\.title), ["High · 1", "Medium · 1", "Low · 1"])
        XCTAssertEqual(sections.first?.findings.first?.finding.type, "SECRETS")
    }

    func testGroupByDataType() {
        let (docs, f) = fixture()
        let flat = FindingsOrganizer.flatten(docs, findings: f)
        let sections = FindingsOrganizer.organize(flat, group: .type, sort: .type, search: "")
        let titles = Set(sections.map(\.title))
        XCTAssertTrue(titles.contains("Email Address · 1"))
        XCTAssertTrue(titles.contains("Credit Card · 1"))
        XCTAssertTrue(titles.contains("Secret / API Key · 1"))
    }

    func testGroupByFileType() {
        let (docs, f) = fixture()
        let flat = FindingsOrganizer.flatten(docs, findings: f)
        let sections = FindingsOrganizer.organize(flat, group: .fileType, sort: .fileName, search: "")
        let titles = sections.map(\.title)
        // Spreadsheets (csv) has 2 findings; Code (go) has 1.
        XCTAssertTrue(titles.contains("Spreadsheets · 2"))
        XCTAssertTrue(titles.contains("Code · 1"))
    }

    func testGroupByFile() {
        let (docs, f) = fixture()
        let flat = FindingsOrganizer.flatten(docs, findings: f)
        let sections = FindingsOrganizer.organize(flat, group: .file, sort: .confidenceDesc, search: "")
        // contacts.csv (2) should sort before app.go (1) by count.
        XCTAssertEqual(sections.first?.title, "contacts.csv · 2")
    }

    func testGroupByVerdictOrder() {
        let (docs, f) = fixture()
        let flat = FindingsOrganizer.flatten(docs, findings: f)
        let sections = FindingsOrganizer.organize(flat, group: .verdict, sort: .confidenceDesc, search: "")
        // likely_real first, likely_test last.
        XCTAssertEqual(sections.first?.title, "Likely real · 2")
        XCTAssertTrue(sections.contains { $0.title == "Likely test / placeholder · 1" })
    }

    func testSortByLineWithinFile() {
        let docs = [doc("multi.txt", ext: ".txt")]
        let f = ["/x/multi.txt": fileFindings("/x/multi.txt", "multi.txt", [
            finding("EMAIL", .low, score: 10, line: 9),
            finding("SSN", .high, score: 95, line: 2),
        ])]
        let flat = FindingsOrganizer.flatten(docs, findings: f)
        let sections = FindingsOrganizer.organize(flat, group: .file, sort: .line, search: "")
        let lines = sections.first?.findings.map { $0.finding.line }
        XCTAssertEqual(lines, [2, 9])
    }

    func testSearchMatchesTypeOrFileName() {
        let (docs, f) = fixture()
        let flat = FindingsOrganizer.flatten(docs, findings: f)
        // By data type keyword.
        let byType = FindingsOrganizer.organize(flat, group: .confidence, sort: .confidenceDesc, search: "credit")
        XCTAssertEqual(byType.flatMap(\.findings).count, 1)
        // By file name.
        let byFile = FindingsOrganizer.organize(flat, group: .confidence, sort: .confidenceDesc, search: "app.go")
        XCTAssertEqual(byFile.flatMap(\.findings).count, 1)
        XCTAssertEqual(byFile.flatMap(\.findings).first?.finding.type, "SECRETS")
    }

    func testEmptyWhenNoFindings() {
        let flat = FindingsOrganizer.flatten([doc("clean.txt", ext: ".txt")], findings: [:])
        XCTAssertTrue(flat.isEmpty)
        XCTAssertTrue(FindingsOrganizer.organize(flat, group: .confidence, sort: .confidenceDesc, search: "").isEmpty)
    }
}
