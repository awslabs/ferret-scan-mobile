// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// One view model's scratch purge must not delete another view model's in-flight
/// copy. The process-wide sweep is not called here (it would delete other tests'
/// temp files); its coverage of these roots rests on the shared `scan-` prefix,
/// which the first test pins.
@MainActor
final class ScratchIsolationTests: XCTestCase {

    private func plant(in root: URL) throws -> URL {
        let dir = root.appendingPathComponent("scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent("copy.txt")
        try Data("x".utf8).write(to: f)
        return f
    }

    func testEachViewModelHasItsOwnScanPrefixedRoot() {
        let a = ScanViewModel(), b = ScanViewModel()
        XCTAssertNotEqual(a.scratchRoot, b.scratchRoot)
        XCTAssertTrue(a.scratchRoot.lastPathComponent.hasPrefix("scan-"),
                      "the global sweep matches on the scan- prefix")
        XCTAssertEqual(a.scratchRoot.deletingLastPathComponent().standardizedFileURL,
                       FileManager.default.temporaryDirectory.standardizedFileURL)
    }

    func testPurgingOneRootLeavesTheOther() throws {
        let a = ScanViewModel(), b = ScanViewModel()
        let fa = try plant(in: a.scratchRoot)
        let fb = try plant(in: b.scratchRoot)
        defer { ScanViewModel.purgeScratch(root: b.scratchRoot) }

        ScanViewModel.purgeScratch(root: a.scratchRoot)

        XCTAssertFalse(FileManager.default.fileExists(atPath: fa.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fb.path),
                      "purging one view model deleted another's in-flight copy")
    }

    func testMaterializeUsesTheGivenRoot() throws {
        let src = FileManager.default.temporaryDirectory
            .appendingPathComponent("src-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: src)
        defer { try? FileManager.default.removeItem(at: src) }
        let vm = ScanViewModel()
        defer { ScanViewModel.purgeScratch(root: vm.scratchRoot) }

        let m = try XCTUnwrap(FileMaterializer.materialize(src, under: vm.scratchRoot))
        defer { m.cleanup() }
        XCTAssertTrue(m.localURL.standardizedFileURL.path
                        .hasPrefix(vm.scratchRoot.standardizedFileURL.path + "/"),
                      "copy landed outside the view model's root: \(m.localURL.path)")
    }
}
