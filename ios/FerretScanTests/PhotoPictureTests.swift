// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// The photo behind a photo row in the shared results.
///
/// Found on a real iPhone: after a device scan a photo with findings was a row named
/// "Photo 9 · date" and nothing else, so there was no telling which photo the findings
/// were in. A library photo has no name; its picture is what says which one it is. The
/// manual Scan Photos sheet showed the picture, the shared results screen did not.
///
/// These pin the route the picture takes: the scanner that produced the row keeps it,
/// and the results ask for it by the row's path, the way they ask for revealed values.
@MainActor
final class PhotoPictureTests: XCTestCase {

    private func finding() -> Finding {
        Finding(type: "SSN", validator: "ssn", confidence: .high, confidenceScore: 95,
                line: 1, masked: "•••-••-••••", matchText: "", rationale: "",
                verdict: "match", ordinal: 0)
    }

    /// One scanned photo with a finding. `hash` stands in for the hash of its text,
    /// which is what a photo row is keyed by.
    private func photo(hash: String, label: String = "Photo 9",
                       image: PlatformImage = PlatformImage()) -> PhotoResult {
        PhotoResult(label: label, image: image,
                    findings: FileFindings(path: "photo:\(hash)", name: label,
                                           incomplete: false, error: "", findings: [finding()]),
                    ocrText: "text \(hash)", assetIdentifier: nil)
    }

    // MARK: - The scanner keeps the picture

    func testTheScannerHandsOverThePictureOfTheRowsPhoto() {
        let scanner = PhotoOCRScanner()
        let picture = PlatformImage()
        scanner.results = [photo(hash: "aaa", image: picture), photo(hash: "bbb")]

        let pictures = scanner.pictures(forPath: "photo:aaa")

        XCTAssertEqual(pictures.count, 1)
        XCTAssertTrue(pictures.first === picture, "the row was given another photo's picture")
    }

    /// A photo row is keyed by the photo's text, so two photos holding the same text
    /// are one row. The row is about both, and showing one would pass it off as the
    /// only photo the findings are in.
    func testTwoPhotosWithTheSameTextAreBothShown() {
        let scanner = PhotoOCRScanner()
        let first = PlatformImage()
        let second = PlatformImage()
        scanner.results = [photo(hash: "same", label: "Photo 3", image: first),
                           photo(hash: "other"),
                           photo(hash: "same", label: "Photo 8", image: second)]

        let pictures = scanner.pictures(forPath: "photo:same")

        XCTAssertEqual(pictures.count, 2)
        XCTAssertTrue(pictures[0] === first)
        XCTAssertTrue(pictures[1] === second)
    }

    func testAScannerThatDidNotScanThePhotoHasNoPictureOfIt() {
        let scanner = PhotoOCRScanner()
        scanner.results = [photo(hash: "aaa")]

        XCTAssertTrue(scanner.pictures(forPath: "photo:zzz").isEmpty)
        XCTAssertTrue(PhotoOCRScanner().pictures(forPath: "photo:aaa").isEmpty)
    }

    // MARK: - The results ask for it

    /// The plain folder-scan tab has no scanner behind it, so no picture and no section.
    func testThereIsNoPictureUntilSomethingSuppliesOne() {
        let vm = ScanViewModel()

        XCTAssertTrue(vm.photoPictures(for: "photo:aaa").isEmpty)
    }

    /// What the device scan and the Scan Photos sheet both install.
    func testAPhotoRowGetsItsPictureFromTheScannerThatProducedIt() {
        let scanner = PhotoOCRScanner()
        let picture = PlatformImage()
        scanner.results = [photo(hash: "aaa", image: picture)]
        let vm = ScanViewModel()
        vm.photoPictureProvider = { [scanner] path in scanner.pictures(forPath: path) }

        let pictures = vm.photoPictures(for: "photo:aaa")

        XCTAssertEqual(pictures.count, 1)
        XCTAssertTrue(pictures.first === picture)
        XCTAssertTrue(vm.photoPictures(for: "photo:zzz").isEmpty,
                      "a photo row with no scanned photo behind it was given a picture")
    }

    /// A file is not a photo: its row never asks, whatever the provider would answer.
    func testAFileRowIsNeverGivenAPicture() {
        let vm = ScanViewModel()
        var asked: [String] = []
        vm.photoPictureProvider = { path in
            asked.append(path)
            return [PlatformImage()]
        }

        XCTAssertTrue(vm.photoPictures(for: "/tmp/folder/report.pdf").isEmpty)
        XCTAssertTrue(asked.isEmpty, "the provider was asked about a file")

        XCTAssertEqual(vm.photoPictures(for: "photo:aaa").count, 1)
        XCTAssertEqual(asked, ["photo:aaa"])
    }

    /// Loading results does not drop the provider, as it does not drop the one for
    /// revealed values: both are installed before the results they serve.
    func testLoadingPhotoResultsKeepsTheProvider() {
        let vm = ScanViewModel()
        vm.photoPictureProvider = { _ in [PlatformImage()] }

        vm.loadExternalResults(sourceName: "Photos", results: [photo(hash: "aaa").findings],
                               totalScanned: 1)

        XCTAssertEqual(vm.photoPictures(for: "photo:aaa").count, 1)
    }

    // MARK: - The words

    /// The placeholder names the control that shows the photo, in this platform's verb.
    func testTheHiddenPlaceholderSaysHowToSeeThePhoto() {
        XCTAssertEqual(PhotoPictureText.hiddenTitle, "Photo hidden")
        XCTAssertEqual(PhotoPictureText.hiddenReason(verb: "Tap"),
                       "This photo shows the sensitive text itself. Tap Reveal to see it.")
        XCTAssertEqual(PhotoPictureText.hiddenReason(verb: "Click"),
                       "This photo shows the sensitive text itself. Click Reveal to see it.")
        XCTAssertTrue(["Tap", "Click"].contains(PhotoPictureText.revealVerb))
        XCTAssertEqual(PhotoPictureText.hiddenReason(),
                       PhotoPictureText.hiddenReason(verb: PhotoPictureText.revealVerb))
    }

    /// One photo needs no note. Several say why they are together.
    func testARowSharedBySeveralPhotosSaysSo() {
        XCTAssertNil(PhotoPictureText.sharedRow(count: 0))
        XCTAssertNil(PhotoPictureText.sharedRow(count: 1))
        XCTAssertEqual(PhotoPictureText.sharedRow(count: 2),
                       "2 photos hold this same text, so they share this row.")
    }
}
