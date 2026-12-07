// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
import ImageIO

// Whether the camera is still adding a location to new photos, and what to do about it.
//
// Asked from a real iPhone: "It would be great to see if photo location is enabled on
// the phone and how it can be disabled if it is enabled, and only provide that info if
// it is enabled and there are images with GPS data."
//
// iOS gives an app no way to read the Camera's own location setting. Two things can be
// known instead:
//   1. The photos. The scan reads the library newest first and already knows which of
//      the photos it opened store a location, so the newest camera photos say what the
//      camera has been doing lately.
//   2. Whether Location Services is on for the whole device. When it is off the camera
//      cannot add a location, whatever its own setting says.
// From those the scan details screen says what is probably true, in words that show the
// evidence, and gives Apple's steps for turning it off only when the camera is probably
// still doing it. How to send or clean a photo that already has a location is shown
// whenever such photos exist, because those steps are about the photos and not the
// camera.
//
// Free of SwiftUI, so the unit suite pins it in the iOS bundle and in the Mac bundle.

/// The newest camera photos a scan opened, and how many of them store a location.
///
/// "Camera photos" are photos whose file names the camera that took them. That leaves
/// out screenshots and most pictures saved from a message or the web, which never had a
/// location and would make a camera that adds one look as if it did not.
struct NewestCameraPhotos: Equatable, Sendable {
    /// How many of the newest camera photos are looked at.
    static let sampleSize = 10

    /// Camera photos counted so far, newest first; never more than `sampleSize`.
    private(set) var considered: Int
    /// How many of those store where they were taken.
    private(set) var withLocation: Int

    init() {
        considered = 0
        withLocation = 0
    }

    /// For a sample that is already known. Kept inside what `add` could have produced.
    init(considered: Int, withLocation: Int) {
        self.considered = min(max(considered, 0), Self.sampleSize)
        self.withLocation = min(max(withLocation, 0), self.considered)
    }

    /// The scan stops looking for camera photos once this is true.
    var isFull: Bool { considered >= Self.sampleSize }

    /// Count one camera photo. Called in the order the scan opens them, which is newest
    /// first, so the first `sampleSize` calls are the newest photos. Later calls change
    /// nothing.
    mutating func add(storesLocation: Bool) {
        guard !isFull else { return }
        considered += 1
        if storesLocation { withLocation += 1 }
    }
}

extension PhotoLocation {
    /// Whether an image file names the camera that took it: a maker in its own details
    /// ("Apple" for an iPhone photo). Reads the file's properties only, like `position`.
    static func namesACamera(_ imageData: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
              let maker = tiff[kCGImagePropertyTIFFMake as String] as? String
        else { return false }
        return !maker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// What can be said about the camera's location setting.
enum CameraLocationStatus: Equatable {
    /// Location Services is off for the whole device. Certain: the camera cannot add a
    /// location to a new photo.
    case locationServicesOff
    /// Some of the newest camera photos store a location.
    case stillAdding(withLocation: Int, of: Int)
    /// None of the newest camera photos stores a location; the ones that do are older,
    /// or came from someone else.
    case stopped(of: Int)
    /// Nothing to go on: the scan opened no camera photo.
    case unknown

    /// `locationServicesOn` is nil until it has been read; then the photos decide.
    static func current(newest: NewestCameraPhotos?,
                        locationServicesOn: Bool?) -> CameraLocationStatus {
        if locationServicesOn == false { return .locationServicesOff }
        guard let newest, newest.considered > 0 else { return .unknown }
        return newest.withLocation > 0
            ? .stillAdding(withLocation: newest.withLocation, of: newest.considered)
            : .stopped(of: newest.considered)
    }

    /// The steps for turning it off are shown for this status and no other.
    var offersTurnOffSteps: Bool {
        if case .stillAdding = self { return true }
        return false
    }
}

/// The words, in one place so the unit suite pins them.
enum CameraLocationText {
    /// The line that says what the camera is probably doing; nil when nothing is known.
    /// `device` is "iPhone" or "iPad".
    static func status(_ status: CameraLocationStatus, device: String) -> String? {
        switch status {
        case .locationServicesOff:
            return "Location Services is off on this \(device), so the camera does not add a "
                + "location to new photos."
        case .stillAdding(let withLocation, let considered):
            // More than half is "probably". Fewer could be a few photos someone sent.
            return withLocation * 2 > considered
                ? "The camera is probably still adding a location to new photos."
                : "The camera may still be adding a location to new photos."
        case .stopped:
            return "The camera has probably stopped adding a location to new photos."
        case .unknown:
            return nil
        }
    }

    /// Under it: what that was read from, so the reader can judge it.
    static func evidence(_ status: CameraLocationStatus) -> String? {
        switch status {
        case .locationServicesOff:
            return "The photos above got theirs earlier, or came from someone else."
        case .stillAdding(let withLocation, let considered):
            if considered == 1 { return "Your newest camera photo stores one." }
            if withLocation == 1 { return "1 of your \(considered) newest camera photos stores one." }
            return "\(withLocation) of your \(considered) newest camera photos store one."
        case .stopped(let considered):
            let older = "The photos above are older, or came from someone else."
            return considered == 1
                ? "Your newest camera photo does not store one. \(older)"
                : "None of your \(considered) newest camera photos stores one. \(older)"
        case .unknown:
            return nil
        }
    }

    /// Why "probably": the app cannot read the setting itself.
    static let howItIsKnown = "Ferret Scan cannot read the Camera's own setting, so this is "
        + "worked out from your newest photos. Screenshots and saved pictures are not counted."

    // Apple's steps, from "Manage location metadata in Photos" in its Personal Safety
    // User Guide (support.apple.com/guide/personal-safety/ips0d7a5df82/web), in this
    // app's words. An app cannot open the Camera's page in Settings, so they are steps
    // to follow and not a button.

    static let turnOffTitle = "To stop the camera adding it"
    static let turnOffSteps = "Open Settings, then Privacy & Security, then Location Services, "
        + "then Camera, and choose Never."

    static let shareTitle = "To send a photo without its location"
    static let shareSteps = "In Photos, tap Share, then Options, and turn off Location."

    static let removeTitle = "To remove it from a photo"
    static let removeSteps = "In Photos, open the photo and tap the info button. Then tap "
        + "Adjust Info, Adjust Location and No Location."
}
