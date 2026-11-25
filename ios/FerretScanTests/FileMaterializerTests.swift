// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// The raw-path fallback after a failed materialization is allowed only for a
/// file confirmed fully local; an undownloaded placeholder must never be
/// scanned as if complete.
final class FileMaterializerTests: XCTestCase {
    func testNonUbiquitousIsLocal() {
        XCTAssertTrue(FileMaterializer.isFullyLocal(isUbiquitous: false, status: nil))
    }

    func testUbiquitousCurrentIsLocal() {
        XCTAssertTrue(FileMaterializer.isFullyLocal(isUbiquitous: true, status: .current))
    }

    func testUbiquitousNotDownloadedIsNotLocal() {
        XCTAssertFalse(FileMaterializer.isFullyLocal(isUbiquitous: true, status: .notDownloaded))
        XCTAssertFalse(FileMaterializer.isFullyLocal(isUbiquitous: true, status: .downloaded))
        XCTAssertFalse(FileMaterializer.isFullyLocal(isUbiquitous: true, status: nil))
    }

    func testUnknownIsNotLocal() {
        XCTAssertFalse(FileMaterializer.isFullyLocal(isUbiquitous: nil, status: nil))
    }

    func testMissingFileIsNotConfirmedLocal() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("absent-\(UUID().uuidString).txt")
        XCTAssertFalse(FileMaterializer.isConfirmedLocal(missing))
    }

    func testPlainTempFileIsConfirmedLocal() throws {
        let f = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: f)
        defer { try? FileManager.default.removeItem(at: f) }
        XCTAssertTrue(FileMaterializer.isConfirmedLocal(f))
    }
}
