// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// End-to-end test that the gomobile-bound Go engine runs *inside the iOS
/// runtime* (simulator here, same arm64 code path as a device) and returns
/// correct results — not just that the framework loads.
final class DocumentFinderTests: XCTestCase {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func write(_ text: String, to dir: URL, _ name: String) throws {
        try text.data(using: .utf8)!.write(to: dir.appendingPathComponent(name))
    }

    /// A capped listing must surface as truncated, with the unlisted count derived
    /// from the exact totals, so the UI can never present it as a full scan.
    func testTruncatedResponseIsSurfaced() {
        let json = """
        {"root":"/x","documents":[{"path":"/x/a.txt","name":"a.txt","ext":".txt","size":1,"sizeHuman":"1 B","modTimeUnix":0}],
         "skippedFiles":[],"totalFiles":10,"skipped":2,"errors":[],"error":"",
         "truncated":true,"truncationNote":"documents capped"}
        """
        let r = DocumentFinder.decode(json)
        XCTAssertTrue(r.truncated)
        XCTAssertEqual(r.documents.count, 1)
        XCTAssertEqual(r.unlistedFiles, 7, "10 total - 2 skipped - 1 listed")
    }

    /// Only the skipped/error lists were cut: still truncated, but no scannable
    /// file is missing.
    func testTruncatedSkippedListHasNoUnlistedFiles() {
        let json = """
        {"documents":[],"skippedFiles":[],"totalFiles":5,"skipped":5,"truncated":true}
        """
        let r = DocumentFinder.decode(json)
        XCTAssertTrue(r.truncated)
        XCTAssertEqual(r.unlistedFiles, 0)
    }

    /// A pre-cap engine response (no `truncated` key) and an untruncated one both
    /// decode as complete.
    func testMissingOrFalseTruncatedIsComplete() {
        XCTAssertFalse(DocumentFinder.decode(#"{"documents":[],"totalFiles":0,"skipped":0}"#).truncated)
        let r = DocumentFinder.decode(#"{"documents":[],"totalFiles":3,"skipped":0,"truncated":false}"#)
        XCTAssertFalse(r.truncated)
        XCTAssertEqual(r.unlistedFiles, 0, "never report unlisted files when not truncated")
    }

    @MainActor
    func testViewModelNoticeWording() {
        let vm = ScanViewModel()
        XCTAssertNil(vm.listingTruncatedNotice)
        vm.listingTruncated = true
        XCTAssertEqual(vm.listingTruncatedNotice, "Folder listing was cut short — results are partial")
        vm.unlistedFiles = 3
        XCTAssertEqual(vm.listingTruncatedNotice, "Folder too large — 3 files not scanned, results are partial")
    }

    func testFindsScannableAndSkipsBinary() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        try write("hello", to: dir, "notes.txt")
        try write("a,b\n1,2", to: dir, "data.csv")
        try write("k: v", to: dir, "config.yaml")
        try write("PK\u{03}\u{04}binary", to: dir, "archive.zip") // unsupported

        let result = DocumentFinder.find(in: dir, recursive: false)

        XCTAssertNil(result.fatalError, "engine returned fatal error: \(result.fatalError ?? "")")
        XCTAssertEqual(result.totalFiles, 4)
        let names = Set(result.documents.map(\.name))
        XCTAssertTrue(names.contains("notes.txt"))
        XCTAssertTrue(names.contains("data.csv"))
        XCTAssertTrue(names.contains("config.yaml"))
        XCTAssertFalse(names.contains("archive.zip"), "binary file should be skipped")
        XCTAssertEqual(result.skipped, 1)
    }

    func testRecursiveTogglesSubfolderDiscovery() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let sub = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try write("x", to: dir, "top.txt")
        try write("y", to: sub, "deep.txt")

        XCTAssertEqual(DocumentFinder.find(in: dir, recursive: false).documents.count, 1)
        XCTAssertEqual(DocumentFinder.find(in: dir, recursive: true).documents.count, 2)
    }

    func testMissingRootReturnsError() {
        let ghost = URL(fileURLWithPath: "/no/such/path/xyz123")
        let result = DocumentFinder.find(in: ghost, recursive: false)
        XCTAssertNotNil(result.fatalError)
    }

    func testDocumentMetadataPopulated() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write(String(repeating: "x", count: 2048), to: dir, "big.txt")

        let doc = try XCTUnwrap(DocumentFinder.find(in: dir, recursive: false).documents.first)
        XCTAssertEqual(doc.name, "big.txt")
        XCTAssertEqual(doc.ext, ".txt")
        XCTAssertEqual(doc.size, 2048)
        XCTAssertFalse(doc.sizeHuman.isEmpty)
        XCTAssertEqual(doc.iconName, "doc") // .txt falls through to the default doc icon
    }

    /// ODF TEMPLATES reach the file list, and arrive with an icon rather than as unknowns.
    ///
    /// Engine v2.4.3 (#528/#530) started accepting `.ott`/`.ots`/`.otp`, which were
    /// refused before any preprocessor saw them. The finder takes its scannable set from
    /// the engine gate (`pkg/scan.CanProcessFile`) rather than a list in this repo, so
    /// that support arrived here with no code change — and with no icon either, drawn
    /// with the generic "doc" fallback until `iconName` learned them.
    ///
    /// Both halves are asserted on purpose, because they fail in opposite directions and
    /// an engine bump can cause either: dropping the extensions upstream makes the first
    /// half fail, while adding a family the icon map does not know makes the second fail.
    /// A template is a likely place for a filled-in form to be saved, so a silent
    /// downgrade to "unknown file" is worth catching.
    func testODFTemplatesAreScannableAndIconed() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // The engine gate gets to decide on these; the content only has to be a
        // plausible ZIP container, as an ODF file is.
        let expected: [String: String] = [
            "letterhead.ott": "doc.text",
            "budget.ots": "tablecells",
            "deck.otp": "rectangle.on.rectangle",
            // v2.5.0's arrival by the same route: SVG prose extraction (upstream
            // #573) put .svg in the scannable set with no icon here.
            "diagram.svg": "photo",
        ]
        for name in expected.keys where name.hasSuffix(".svg") == false {
            try write("PK\u{03}\u{04}odf-template", to: dir, name)
        }
        // The SVG gate sniffs CONTENT, not just the extension — a ZIP header named
        // .svg is refused as "Unsupported file type", so the fixture must be real
        // (minimal) SVG XML for the engine to admit it.
        try write(#"<svg xmlns="http://www.w3.org/2000/svg"><text>hi</text></svg>"#,
                  to: dir, "diagram.svg")

        let result = DocumentFinder.find(in: dir, recursive: false)
        XCTAssertNil(result.fatalError, "engine returned fatal error: \(result.fatalError ?? "")")

        let byName = Dictionary(uniqueKeysWithValues: result.documents.map { ($0.name, $0) })
        for (name, icon) in expected {
            guard let doc = byName[name] else {
                XCTFail("\(name) is not in the scannable set — engine v2.4.3 accepted ODF "
                        + "templates, so this is an engine regression, not an icon problem. "
                        + "Skipped: \(result.skippedFiles.map { "\($0.name) (\($0.reason))" })")
                continue
            }
            XCTAssertEqual(doc.iconName, icon,
                           "\(name) renders with the '\(doc.iconName)' icon; a newly scannable "
                           + "file family reached the list without DocumentFinder.iconName "
                           + "learning it")
        }
    }
}
