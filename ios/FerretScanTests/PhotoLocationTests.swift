// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import CoreGraphics
import ImageIO
@testable import FerretScan

/// Which photos store where they were taken.
///
/// Found on a real iPhone: a camera roll of geotagged photos, scanned, and no word
/// about location. The photo pass read the text in a picture and nothing about the
/// picture, and the engine does not read HEIC, the format the iPhone camera writes.
///
/// What these pin is the division of labour (SPEC §7.3). The app reads a position and
/// hands it to the engine as a one-pixel JPEG. The ENGINE says whether that is a
/// location, so the last group runs the real engine, in the iOS bundle and the Mac
/// bundle, and fails if a newer engine stops calling it `GPS`.
///
/// Every position is a public landmark.
@MainActor
final class PhotoLocationTests: XCTestCase {

    private typealias Position = PhotoLocation.Position

    /// The Space Needle: north and west, so one sign of each kind.
    private let northWest = Position(latitude: 47.6205, longitude: -122.3493)
    /// The Sydney Opera House: south and east, the other two.
    private let southEast = Position(latitude: -33.8568, longitude: 151.2153)

    // MARK: - Home's line

    func testHomesLineSaysHowManyAndWhatTappingItShows() {
        XCTAssertEqual(PhotoLocationText.homeLine(withLocation: 143, checked: 200),
                       "143 of 200 photos store where they were taken. Tap to see which.")
        XCTAssertEqual(PhotoLocationText.homeLine(withLocation: 1, checked: 200),
                       "1 of 200 photos stores where it was taken. Tap to see it.")
        XCTAssertEqual(PhotoLocationText.homeLine(withLocation: 200, checked: 200),
                       "All 200 photos store where they were taken. Tap to see them.")
        XCTAssertEqual(PhotoLocationText.homeLine(withLocation: 1, checked: 1),
                       "The photo stores where it was taken. Tap to see it.")
    }

    /// Nothing to say is no line at all, not "0 of 200".
    func testThereIsNoLineWithoutAPhotoThatStoresALocation() {
        XCTAssertNil(PhotoLocationText.homeLine(withLocation: 0, checked: 200))
        XCTAssertNil(PhotoLocationText.homeLine(withLocation: 0, checked: 0))
    }

    // MARK: - A position

    /// An image file stores a size and a letter for the hemisphere; the letter decides
    /// the sign. Getting this wrong would put a photo from Sydney in the North Pacific.
    func testTheHemisphereLetterDecidesTheSign() throws {
        let sydney = try XCTUnwrap(Position(latitude: 33.8568, latitudeRef: "S",
                                            longitude: 151.2153, longitudeRef: "E"))
        XCTAssertEqual(sydney, southEast)
        XCTAssertEqual(sydney.latitudeRef, "S")
        XCTAssertEqual(sydney.longitudeRef, "E")

        let seattle = try XCTUnwrap(Position(latitude: 47.6205, latitudeRef: "N",
                                             longitude: 122.3493, longitudeRef: "W"))
        XCTAssertEqual(seattle, northWest)
        XCTAssertEqual(seattle.latitudeRef, "N")
        XCTAssertEqual(seattle.longitudeRef, "W")
    }

    /// A file with no letter is taken at its word, sign included.
    func testWithoutALetterTheNumberStandsAsItIs() throws {
        let position = try XCTUnwrap(Position(latitude: -33.8568, latitudeRef: nil,
                                              longitude: 151.2153, longitudeRef: nil))
        XCTAssertEqual(position, southEast)
    }

    /// Only a pair that is a place at all is handed to the engine.
    func testAPairThatIsNotAPlaceIsNotAPosition() {
        XCTAssertNil(Position(latitude: nil, longitude: 12.5))
        XCTAssertNil(Position(latitude: 47.6205, longitude: nil))
        XCTAssertNil(Position(latitude: .nan, longitude: 12.5))
        XCTAssertNil(Position(latitude: 12.5, longitude: .infinity))
        XCTAssertNil(Position(latitude: 90.5, longitude: 12.5))
        XCTAssertNil(Position(latitude: 12.5, longitude: -180.5))
        XCTAssertNil(Position(latitude: nil, latitudeRef: "N", longitude: nil, longitudeRef: "E"))
    }

    // MARK: - The detector switch

    /// The location line is the METADATA detector's. An empty list is the engine's
    /// "all detectors".
    func testTheLocationCheckFollowsTheMetadataDetector() {
        XCTAssertTrue(PhotoLocation.isChecked(by: []))
        XCTAssertTrue(PhotoLocation.isChecked(by: ["EMAIL", "METADATA"]))
        XCTAssertFalse(PhotoLocation.isChecked(by: ["EMAIL", "SSN"]))
    }

    /// The name is the engine's, not this app's: it has to be one the engine lists.
    func testTheCheckIsOneTheEngineKnows() {
        XCTAssertTrue(Scanner.availableChecks().contains(PhotoLocation.check))
    }

    // MARK: - Reading a photo's own file

    private func pixel() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    /// An image file of `type` (a uniform type identifier), with `position` in its GPS
    /// tags when one is given. nil when this machine cannot write the format.
    private func photo(_ type: String, at position: Position?) throws -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, type as CFString, 1, nil) else { return nil }
        var properties: [String: Any] = [:]
        if let position {
            properties[kCGImagePropertyGPSDictionary as String] = [
                kCGImagePropertyGPSLatitude as String: abs(position.latitude),
                kCGImagePropertyGPSLatitudeRef as String: position.latitudeRef,
                kCGImagePropertyGPSLongitude as String: abs(position.longitude),
                kCGImagePropertyGPSLongitudeRef as String: position.longitudeRef,
            ] as [String: Any]
        }
        CGImageDestinationAddImage(destination, try pixel(), properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private func assertSamePlace(_ found: Position?, _ expected: Position?,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let found = try XCTUnwrap(found, "no position was read", file: file, line: line)
        let expected = try XCTUnwrap(expected, file: file, line: line)
        // A file stores degrees as fractions, so the round trip is close, not exact.
        XCTAssertEqual(found.latitude, expected.latitude, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(found.longitude, expected.longitude, accuracy: 0.0001, file: file, line: line)
    }

    func testAJPEGWithGPSTagsHasItsPositionRead() throws {
        for place in [northWest, southEast] {
            let jpeg = try XCTUnwrap(try photo("public.jpeg", at: place))
            try assertSamePlace(PhotoLocation.position(in: jpeg), place)
        }
    }

    /// The format the iPhone camera writes, and the one the engine cannot read: this is
    /// why the app reads the position itself. Skipped where the machine cannot WRITE a
    /// HEIC to test with; reading one needs no encoder.
    func testAHEICWithGPSTagsHasItsPositionRead() throws {
        guard let heic = try photo("public.heic", at: northWest) else {
            throw XCTSkip("this machine cannot encode HEIC, so there is no file to read back")
        }
        try assertSamePlace(PhotoLocation.position(in: heic), northWest)
    }

    func testAPhotoWithNoGPSTagsHasNoPosition() throws {
        let jpeg = try XCTUnwrap(try photo("public.jpeg", at: nil))
        XCTAssertNil(PhotoLocation.position(in: jpeg))
        let png = try XCTUnwrap(try photo("public.png", at: nil))
        XCTAssertNil(PhotoLocation.position(in: png))
    }

    func testBytesThatAreNotAnImageHaveNoPosition() {
        XCTAssertNil(PhotoLocation.position(in: Data()))
        XCTAssertNil(PhotoLocation.position(in: Data("not an image".utf8)))
    }

    // MARK: - Handing it to the engine

    /// What the engine is given holds the position it was made from.
    func testTheCarrierHoldsThePosition() throws {
        for place in [northWest, southEast] {
            let carrier = try XCTUnwrap(PhotoLocation.carrier(for: try XCTUnwrap(place)))
            try assertSamePlace(PhotoLocation.position(in: carrier), place)
        }
    }

    /// The decision is the engine's, so this runs the engine. At the default report
    /// level (high risk only), because that is what a new install scans with.
    func testTheEngineReportsALocationForAPosition() throws {
        let highOnly = FindingPolicy(sensitivity: .highOnly)
        for place in [northWest, southEast] {
            XCTAssertTrue(PhotoLocation.isReported(try XCTUnwrap(place), checks: [], policy: highOnly))
        }
        XCTAssertTrue(PhotoLocation.isReported(try XCTUnwrap(northWest),
                                               checks: ["EMAIL", "METADATA"], policy: highOnly))
    }

    /// With the METADATA detector off the engine is not asked, and nothing is reported.
    func testNothingIsReportedWhenTheMetadataDetectorIsOff() throws {
        XCTAssertFalse(PhotoLocation.isReported(try XCTUnwrap(northWest), checks: ["EMAIL", "SSN"],
                                                policy: FindingPolicy(sensitivity: .everything)))
    }

    /// The one-pixel image holds a real position, so it must not outlive the check.
    func testTheScratchFileIsGoneAfterTheCheck() throws {
        func leftovers() -> [String] {
            let entries = (try? FileManager.default.contentsOfDirectory(
                atPath: FileManager.default.temporaryDirectory.path)) ?? []
            return entries.filter { $0.hasPrefix("scan-location-") }
        }
        XCTAssertTrue(PhotoLocation.isReported(try XCTUnwrap(northWest), checks: [],
                                               policy: FindingPolicy(sensitivity: .highOnly)))
        XCTAssertEqual(leftovers(), [])
    }
}
