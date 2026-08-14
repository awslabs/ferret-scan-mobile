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
}
