// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import CoreGraphics
import ImageIO
@testable import FerretScan

/// Whether the camera is still adding a location to new photos, and what the scan
/// details screen says and offers about it.
///
/// Asked from a real iPhone: "It would be great to see if photo location is enabled on
/// the phone and how it can be disabled if it is enabled, and only provide that info if
/// it is enabled and there are images with GPS data."
///
/// An app cannot read the Camera's setting. These pin what is read instead (the newest
/// camera photos the scan opened, and the device's Location Services switch), what is
/// concluded from them, the words, and when the steps are shown.
@MainActor
final class CameraLocationTests: XCTestCase {

    // MARK: - Helpers

    private func pixel() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    /// An image file of `type` whose details name `maker` as its camera, or name none.
    /// nil when this machine cannot write the format.
    private func photo(_ type: String, maker: String?) throws -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, type as CFString, 1, nil) else { return nil }
        var properties: [String: Any] = [:]
        if let maker {
            properties[kCGImagePropertyTIFFDictionary as String] = [
                kCGImagePropertyTIFFMake as String: maker,
                kCGImagePropertyTIFFModel as String: "Test Camera",
            ] as [String: Any]
        }
        CGImageDestinationAddImage(destination, try pixel(), properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private func newest(_ withLocation: Int, of considered: Int) -> NewestCameraPhotos {
        NewestCameraPhotos(considered: considered, withLocation: withLocation)
    }

    /// A photo pass that opened 163 of 200 photos. `located` of them store a location.
    private func outcome(located: Int, newest: NewestCameraPhotos?) -> DeviceScanCoordinator.PhotoOutcome {
        let photos = (0..<located).map {
            LocatedPhoto(assetIdentifier: "library-\($0)", label: "Photo \($0 + 1)",
                         taken: nil, hasFindings: false)
        }
        return DeviceScanCoordinator.PhotoOutcome(
            requested: 200, withText: 12, noText: 151, unreadable: 37, withFindings: 0,
            locatedPhotos: photos, attempted: true, newestCameraPhotos: newest)
    }

    private func rowIDs(_ details: ScanDetails, locationServicesOn: Bool?) -> [String] {
        details.locationRows(locationServicesOn: locationServicesOn, device: "iPhone").map(\.id)
    }

    // MARK: - Which photos are counted

    /// The scan opens the library newest first and counts as it goes: the first ten
    /// camera photos are the sample, and a long library changes nothing after them.
    func testOnlyTheNewestTenCameraPhotosAreCounted() {
        var sample = NewestCameraPhotos()
        XCTAssertFalse(sample.isFull)
        for index in 0..<NewestCameraPhotos.sampleSize {
            sample.add(storesLocation: index < 7)
        }
        XCTAssertTrue(sample.isFull)
        XCTAssertEqual(sample, newest(7, of: 10))

        for _ in 0..<500 { sample.add(storesLocation: true) }
        XCTAssertEqual(sample, newest(7, of: 10), "older photos changed what the newest ones say")
    }

    func testASampleCannotClaimMoreThanItCounted() {
        XCTAssertEqual(newest(9, of: 4), newest(4, of: 4))
        XCTAssertEqual(newest(3, of: 40), newest(3, of: 10))
        XCTAssertEqual(newest(-2, of: -1), NewestCameraPhotos())
    }

    /// A photo from a camera names its maker. A screenshot or a picture saved from a
    /// message does not, and it never had a location: counted, it would make a camera
    /// that adds one look as if it had stopped.
    func testAPhotoThatNamesItsCameraIsACameraPhoto() throws {
        let fromCamera = try XCTUnwrap(try photo("public.jpeg", maker: "Apple"))
        XCTAssertTrue(PhotoLocation.namesACamera(fromCamera))

        let saved = try XCTUnwrap(try photo("public.jpeg", maker: nil))
        XCTAssertFalse(PhotoLocation.namesACamera(saved))
        let screenshot = try XCTUnwrap(try photo("public.png", maker: nil))
        XCTAssertFalse(PhotoLocation.namesACamera(screenshot))
        let blank = try XCTUnwrap(try photo("public.jpeg", maker: "   "))
        XCTAssertFalse(PhotoLocation.namesACamera(blank), "a maker of spaces names nobody")

        XCTAssertFalse(PhotoLocation.namesACamera(Data()))
        XCTAssertFalse(PhotoLocation.namesACamera(Data("not an image".utf8)))
    }

    /// The format the iPhone camera writes. Skipped where the machine cannot write one.
    func testAHEICThatNamesItsCameraIsACameraPhoto() throws {
        guard let heic = try photo("public.heic", maker: "Apple") else {
            throw XCTSkip("this machine cannot encode HEIC, so there is no file to read back")
        }
        XCTAssertTrue(PhotoLocation.namesACamera(heic))
    }

    // MARK: - What is concluded

    /// Certain, whatever the photos say: with Location Services off no app gets a
    /// location, the Camera included.
    func testLocationServicesOffIsCertain() {
        XCTAssertEqual(CameraLocationStatus.current(newest: newest(10, of: 10), locationServicesOn: false),
                       .locationServicesOff)
        XCTAssertEqual(CameraLocationStatus.current(newest: nil, locationServicesOn: false),
                       .locationServicesOff)
    }

    func testOtherwiseTheNewestPhotosDecide() {
        for on in [true, nil] as [Bool?] {
            XCTAssertEqual(CameraLocationStatus.current(newest: newest(8, of: 10), locationServicesOn: on),
                           .stillAdding(withLocation: 8, of: 10))
            XCTAssertEqual(CameraLocationStatus.current(newest: newest(1, of: 10), locationServicesOn: on),
                           .stillAdding(withLocation: 1, of: 10))
            XCTAssertEqual(CameraLocationStatus.current(newest: newest(0, of: 10), locationServicesOn: on),
                           .stopped(of: 10))
        }
    }

    /// No camera photo was opened, or the scan did not look at locations: say nothing
    /// about the camera.
    func testWithNoCameraPhotoNothingIsClaimed() {
        XCTAssertEqual(CameraLocationStatus.current(newest: nil, locationServicesOn: true), .unknown)
        XCTAssertEqual(CameraLocationStatus.current(newest: NewestCameraPhotos(), locationServicesOn: true),
                       .unknown)
        XCTAssertNil(CameraLocationText.status(.unknown, device: "iPhone"))
        XCTAssertNil(CameraLocationText.evidence(.unknown))
    }

    /// The request: say how to turn it off only when it is on.
    func testTheTurnOffStepsAreOfferedOnlyWhileTheCameraIsStillAddingIt() {
        XCTAssertTrue(CameraLocationStatus.stillAdding(withLocation: 1, of: 10).offersTurnOffSteps)
        XCTAssertFalse(CameraLocationStatus.stopped(of: 10).offersTurnOffSteps)
        XCTAssertFalse(CameraLocationStatus.locationServicesOff.offersTurnOffSteps)
        XCTAssertFalse(CameraLocationStatus.unknown.offersTurnOffSteps)
    }

    // MARK: - The words

    /// "Probably" for most of the newest photos, "may" for a few: a few could be
    /// photos someone sent.
    func testTheLineSaysHowSureItIs() {
        XCTAssertEqual(CameraLocationText.status(.stillAdding(withLocation: 8, of: 10), device: "iPhone"),
                       "The camera is probably still adding a location to new photos.")
        XCTAssertEqual(CameraLocationText.status(.stillAdding(withLocation: 6, of: 10), device: "iPhone"),
                       "The camera is probably still adding a location to new photos.")
        XCTAssertEqual(CameraLocationText.status(.stillAdding(withLocation: 5, of: 10), device: "iPhone"),
                       "The camera may still be adding a location to new photos.")
        XCTAssertEqual(CameraLocationText.status(.stillAdding(withLocation: 1, of: 1), device: "iPhone"),
                       "The camera is probably still adding a location to new photos.")
        XCTAssertEqual(CameraLocationText.status(.stopped(of: 10), device: "iPhone"),
                       "The camera has probably stopped adding a location to new photos.")
    }

    func testLocationServicesOffNamesTheDevice() {
        XCTAssertEqual(CameraLocationText.status(.locationServicesOff, device: "iPhone"),
                       "Location Services is off on this iPhone, so the camera does not add a location "
                       + "to new photos.")
        XCTAssertEqual(CameraLocationText.status(.locationServicesOff, device: "iPad"),
                       "Location Services is off on this iPad, so the camera does not add a location "
                       + "to new photos.")
    }

    /// The line under it shows what it was read from, so the reader can judge it.
    func testTheEvidenceCountsTheNewestCameraPhotos() {
        XCTAssertEqual(CameraLocationText.evidence(.stillAdding(withLocation: 8, of: 10)),
                       "8 of your 10 newest camera photos store one.")
        XCTAssertEqual(CameraLocationText.evidence(.stillAdding(withLocation: 1, of: 10)),
                       "1 of your 10 newest camera photos stores one.")
        XCTAssertEqual(CameraLocationText.evidence(.stillAdding(withLocation: 1, of: 1)),
                       "Your newest camera photo stores one.")
        XCTAssertEqual(CameraLocationText.evidence(.stopped(of: 10)),
                       "None of your 10 newest camera photos stores one. "
                       + "The photos above are older, or came from someone else.")
        XCTAssertEqual(CameraLocationText.evidence(.stopped(of: 1)),
                       "Your newest camera photo does not store one. "
                       + "The photos above are older, or came from someone else.")
        XCTAssertEqual(CameraLocationText.evidence(.locationServicesOff),
                       "The photos above got theirs earlier, or came from someone else.")
    }

    /// Apple's steps, in this app's words. If Apple moves a setting, these are the
    /// sentences to change.
    func testTheStepsAreApples() {
        XCTAssertEqual(CameraLocationText.turnOffTitle, "To stop the camera adding it")
        XCTAssertEqual(CameraLocationText.turnOffSteps,
                       "Open Settings, then Privacy & Security, then Location Services, then Camera, "
                       + "and choose Never.")
        XCTAssertEqual(CameraLocationText.shareTitle, "To send a photo without its location")
        XCTAssertEqual(CameraLocationText.shareSteps,
                       "In Photos, tap Share, then Options, and turn off Location.")
        XCTAssertEqual(CameraLocationText.removeTitle, "To remove it from a photo")
        XCTAssertEqual(CameraLocationText.removeSteps,
                       "In Photos, open the photo and tap the info button. Then tap Adjust Info, "
                       + "Adjust Location and No Location.")
    }

    // MARK: - The rows of the screen

    func testWhileTheCameraIsStillAddingItTheScreenSaysSoAndHowToStop() {
        let details = ScanDetails(photos: outcome(located: 143, newest: newest(8, of: 10)))
        XCTAssertEqual(rowIDs(details, locationServicesOn: true),
                       ["locations", "cameraStatus", "cameraTurnOff", "shareWithoutLocation", "removeLocation"])

        let rows = details.locationRows(locationServicesOn: true, device: "iPhone")
        XCTAssertEqual(rows[1].title, "The camera is probably still adding a location to new photos.")
        XCTAssertEqual(rows[1].detail, "8 of your 10 newest camera photos store one.")
        XCTAssertNil(rows[1].opens, "the line about the camera is read, not tapped")
        XCTAssertEqual(rows[2].detail, CameraLocationText.turnOffSteps)
        XCTAssertEqual(details.locationFootnote(locationServicesOn: true), CameraLocationText.howItIsKnown)
    }

    /// Before the switch has been read the photos decide, so the rows do not wait.
    func testTheRowsDoNotWaitForTheSwitch() {
        let details = ScanDetails(photos: outcome(located: 143, newest: newest(8, of: 10)))
        XCTAssertEqual(rowIDs(details, locationServicesOn: nil), rowIDs(details, locationServicesOn: true))
    }

    func testOnceItHasStoppedThereAreNoStepsForTheCamera() {
        let details = ScanDetails(photos: outcome(located: 143, newest: newest(0, of: 10)))
        XCTAssertEqual(rowIDs(details, locationServicesOn: true),
                       ["locations", "cameraStatus", "shareWithoutLocation", "removeLocation"])
        XCTAssertEqual(details.locationFootnote(locationServicesOn: true), CameraLocationText.howItIsKnown)
    }

    func testWithLocationServicesOffTheScreenSaysSoForCertain() {
        let details = ScanDetails(photos: outcome(located: 143, newest: newest(8, of: 10)))
        XCTAssertEqual(rowIDs(details, locationServicesOn: false),
                       ["locations", "cameraStatus", "shareWithoutLocation", "removeLocation"])
        let status = details.locationRows(locationServicesOn: false, device: "iPhone")[1]
        XCTAssertEqual(status.title,
                       "Location Services is off on this iPhone, so the camera does not add a location "
                       + "to new photos.")
        XCTAssertNil(details.locationFootnote(locationServicesOn: false),
                     "nothing was worked out from the photos, so there is nothing to explain")
    }

    /// The steps for a photo that already has a location are about the photos, so they
    /// show whenever such photos exist, whatever is known about the camera.
    func testThePhotoStepsShowWheneverPhotosStoreALocation() {
        let details = ScanDetails(photos: outcome(located: 143, newest: nil))
        XCTAssertEqual(rowIDs(details, locationServicesOn: true),
                       ["locations", "shareWithoutLocation", "removeLocation"])
        XCTAssertNil(details.locationFootnote(locationServicesOn: true))
    }

    /// The request again: nothing about the camera when no photo has a location.
    func testWithNoPhotoThatStoresALocationThereIsNothingAboutTheCamera() {
        let details = ScanDetails(photos: outcome(located: 0, newest: newest(0, of: 10)))
        XCTAssertEqual(rowIDs(details, locationServicesOn: true), [])
        XCTAssertEqual(rowIDs(details, locationServicesOn: false), [])
        XCTAssertNil(details.locationFootnote(locationServicesOn: true))
    }

    // MARK: - The scan carries it

    func testAScannerThatHasNotReadTheLibraryHasNothingToSay() {
        XCTAssertNil(PhotoOCRScanner().newestCameraPhotos)
    }

    func testAnOutcomeBuiltWithoutASampleHasNone() {
        let outcome = DeviceScanCoordinator.PhotoOutcome(
            requested: 200, withText: 12, noText: 151, unreadable: 37, withFindings: 0,
            locatedPhotos: [], attempted: true)
        XCTAssertNil(outcome.newestCameraPhotos)
    }
}
