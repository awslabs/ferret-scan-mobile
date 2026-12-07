// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// The words of the "Scanned with" line, written from what a scan ran with.
///
/// The line sits under a verdict so a narrowed scan never reads as a full one. It was
/// written from the settings as they are now. Results keep what they were scanned with
/// (`DetectionOptions`, `ScanViewModel.scannedWith`), and the line is written from
/// that. These pin the words; `ScannedWithTests` pins what the results keep.
final class DetectionOptionsTests: XCTestCase {

    private func ran(_ sensitivity: FindingSensitivity, checks: [String] = [],
                     allOff: Bool = false) -> DetectionOptions {
        DetectionOptions(checks: checks, allDetectorsDisabled: allOff, sensitivity: sensitivity)
    }

    private let nine = ["A", "B", "C", "D", "E", "F", "G", "H", "I"]

    // MARK: - The line

    func testAFullScanHasNoLine() {
        XCTAssertNil(ran(.everything).coverageCaveat(detectorCount: 12))
    }

    /// The band or bands that were withheld, by name.
    func testTheLineNamesWhatTheLevelWithheld() {
        XCTAssertEqual(ran(.highOnly).coverageCaveat(detectorCount: 12), "high-risk findings only")
        XCTAssertEqual(ran(.balanced).coverageCaveat(detectorCount: 12), "low-confidence hidden")
    }

    func testTheLineCountsTheDetectorsThatRan() {
        XCTAssertEqual(ran(.everything, checks: nine).coverageCaveat(detectorCount: 12),
                       "9 of 12 detectors")
    }

    func testBothAreNamedTogether() {
        XCTAssertEqual(ran(.highOnly, checks: nine).coverageCaveat(detectorCount: 12),
                       "9 of 12 detectors · high-risk findings only")
        XCTAssertEqual(ran(.balanced, checks: nine).coverageCaveat(detectorCount: 12),
                       "9 of 12 detectors · low-confidence hidden")
    }

    /// "All off" and "all on" both give the engine an empty list, so the list alone
    /// would call a scan with no detectors a full one.
    func testAllDetectorsOffIsNotAllOn() {
        XCTAssertEqual(ran(.everything, allOff: true).coverageCaveat(detectorCount: 12),
                       "0 of 12 detectors")
        XCTAssertNil(ran(.everything).coverageCaveat(detectorCount: 12))
    }

    /// A list that names every detector is all of them.
    func testEveryDetectorByNameIsAFullScan() {
        let all = (1...12).map { "D\($0)" }
        XCTAssertNil(ran(.everything, checks: all).coverageCaveat(detectorCount: 12))
    }

    /// Without the engine's count there is no "of N" to write, so the line names the
    /// level alone and never a made-up total.
    func testWithoutADetectorCountTheLineNamesTheLevelAlone() {
        XCTAssertEqual(ran(.highOnly, checks: nine).coverageCaveat(detectorCount: 0),
                       "high-risk findings only")
        XCTAssertNil(ran(.everything, checks: nine).coverageCaveat(detectorCount: 0))
    }

    // MARK: - The part of a folder scan's settings the line names

    func testAFolderScansOptionsCarryWhatTheLineNames() {
        let options = ScanOptions(recursive: false, includeHidden: true, checks: nine,
                                  allDetectorsDisabled: false, sensitivity: .balanced)
        XCTAssertEqual(options.detection, ran(.balanced, checks: nine))
    }

    /// Listing more or fewer files does not change what a line about detectors says.
    func testWhatIsListedIsNotPartOfIt() {
        let one = ScanOptions(recursive: true, includeHidden: false, checks: [],
                              allDetectorsDisabled: false, sensitivity: .highOnly)
        let other = ScanOptions(recursive: false, includeHidden: true, checks: [],
                                allDetectorsDisabled: false, sensitivity: .highOnly)
        XCTAssertNotEqual(one, other)
        XCTAssertEqual(one.detection, other.detection)
    }

    /// Two scans differ when the detectors differ, even at the same count.
    func testDifferentDetectorsAreDifferentOptions() {
        XCTAssertNotEqual(ran(.everything, checks: ["EMAIL", "SSN"]),
                          ran(.everything, checks: ["EMAIL", "PHONE"]))
        XCTAssertNotEqual(ran(.everything), ran(.everything, allOff: true))
        XCTAssertNotEqual(ran(.highOnly), ran(.balanced))
    }
}
