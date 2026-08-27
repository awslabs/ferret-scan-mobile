// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import FerretScan

/// Real OCR through the real engine, on an image built in the test.
///
/// Written because a device scan reported every photo clean, and there was no test
/// anywhere that put a PICTURE through the pipeline — every photo test seeds canned OCR
/// text, which skips the two stages that could actually be at fault (Vision recognition,
/// and the image-bytes → CGImage decode).
///
/// It exercises `scan(fileURLs:)` rather than `scan(assets:)` deliberately: both funnel
/// into the same `ocrAndScan`, but the file path needs no photo-library permission, which
/// a unit-test host does not have. So a pass here says "OCR and detection are fine, the
/// fault is in the PHAsset ingest", and a failure says the opposite. That is the whole
/// point — it splits the problem in half.
@MainActor
final class PhotoPipelineDiagnosticTests: XCTestCase {

    /// Same shape as `scripts/seed-sim-testdata.sh` produces: 900×560, black
    /// monospaced text on white. Generated here so the test does not depend on the
    /// simulator's photo library or on the seed script having been run.
    private func imageFile(lines: [String]) throws -> URL {
        #if canImport(UIKit)
        let size = CGSize(width: 900, height: 560)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 30, weight: .regular),
                .foregroundColor: UIColor.black,
            ]
            (lines.joined(separator: "\n") as NSString)
                .draw(in: CGRect(x: 40, y: 40, width: size.width - 80, height: size.height - 80),
                      withAttributes: attrs)
        }
        let data = try XCTUnwrap(image.pngData(), "could not encode the test image")
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("diag-\(UUID().uuidString).png")
        try data.write(to: url)
        return url
        #else
        throw XCTSkip("image generation here is UIKit-only; the Mac bundle covers the rest")
        #endif
    }

    private func waitForScan(_ scanner: PhotoOCRScanner, timeout: TimeInterval = 60) async {
        let deadline = Date().addingTimeInterval(timeout)
        while scanner.isScanning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// The discriminating test: a picture containing an SSN and an AWS key must produce
    /// findings when it goes through OCR for real.
    func testRealOCROnAGeneratedImageProducesFindings() async throws {
        let url = try imageFile(lines: [
            "STATE OF CALIFORNIA",
            "DRIVER LICENSE",
            "Ashley Borden",
            "SSN 612-20-6834",
        ])
        defer { try? FileManager.default.removeItem(at: url) }

        let scanner = PhotoOCRScanner()
        // [] means "run every detector" (see ScanSettings.enabledChecks) — the same value
        // the app passes when the user has disabled nothing.
        scanner.configure(checks: [], sensitivity: .everything)
        scanner.scan(fileURLs: [url])
        await waitForScan(scanner)

        XCTAssertEqual(scanner.scannedCount, 1,
                       "OCR found no text at all in a 900x560 black-on-white image — "
                       + "the fault is Vision or the image decode, not detection")
        let results = scanner.results
        XCTAssertFalse(results.isEmpty,
                       "OCR read the image but the engine reported no findings for an SSN — "
                       + "the fault is detection or the checks list, not the ingest")
        let types = Set(results.flatMap { $0.findings.findings.map(\.type) })
        XCTAssertTrue(types.contains("SSN"), "expected an SSN finding; got \(types.sorted())")
    }

    /// The negative control. Without this, the test above passing proves less than it
    /// looks — a pipeline that flagged everything would also satisfy it.
    func testAGenuinelyCleanImageProducesNoFindings() async throws {
        let url = try imageFile(lines: [
            "SUNSET TRAIL",
            "2.4 miles — moderate",
            "Trailhead opens 6am",
            "Bring water",
        ])
        defer { try? FileManager.default.removeItem(at: url) }

        let scanner = PhotoOCRScanner()
        scanner.configure(checks: [], sensitivity: .everything)
        scanner.scan(fileURLs: [url])
        await waitForScan(scanner)

        XCTAssertEqual(scanner.scannedCount, 1, "the clean image should still be READ")
        XCTAssertTrue(scanner.results.isEmpty,
                      "a hiking sign is not sensitive data; got "
                      + "\(scanner.results.flatMap { $0.findings.findings.map(\.type) })")
    }
}
