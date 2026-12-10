// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Foundation
import ImageIO

// Which photos store where they were taken.
//
// The photo pass reads the text in a picture and scans that text. It never looked at the
// picture's own details, so a camera roll full of geotagged photos reported no location
// at all (found on a real iPhone: "I do not see reports of GPS"). At the time the engine
// could not be given the photo file instead: it read image details from JPEG, PNG, GIF,
// BMP, WebP and TIFF, and the iPhone camera writes HEIC. Engine v2.8.0 reads HEIC, HEIF
// and AVIF too (upstream #1158). This path is unchanged: it asks Photos for the place
// first, which need not be written in the file, and reads the file's tags second.
//
// WHO DECIDES (SPEC §7.3: detection is the engine's, never Swift's). The app does two
// things here, and neither is detection:
//   1. it asks the system where the photo was taken: the place Photos has for it, else
//      the GPS tags in its file, which ImageIO reads in every format, HEIC included;
//   2. it hands that position to the engine in the one form the engine reads a location
//      in, a JPEG's GPS tags, as a one-pixel image that carries nothing else.
// The engine's METADATA check then reports a GPS finding or does not, exactly as it
// would for a JPEG in a folder, and the photo counts when it does. This is the photo
// pass's own pattern: Vision extracts the text, the engine judges it.
//
// WHAT COMES OUT is a count and a list of photos, not findings. One finding per photo
// would be up to 200 high-risk rows on a default scan, burying everything else. No
// coordinate is kept or shown: the one-pixel image is on disk for the length of one
// engine call, protected and deleted like the text of a photo.

enum PhotoLocation {
    /// A place on the map in signed degrees: south and west are negative.
    struct Position: Equatable, Sendable {
        let latitude: Double
        let longitude: Double

        /// nil unless the pair is a place at all: two finite numbers, a latitude within
        /// 90 degrees of the equator and a longitude within 180 of Greenwich. Whether a
        /// place is worth reporting is the engine's decision and is not made here.
        init?(latitude: Double?, longitude: Double?) {
            guard let latitude, let longitude,
                  latitude.isFinite, longitude.isFinite,
                  abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
            self.latitude = latitude
            self.longitude = longitude
        }

        /// From the form an image file uses: a size, and a letter for the hemisphere
        /// ("N" or "S", "E" or "W"). A missing letter leaves the number as it is.
        init?(latitude: Double?, latitudeRef: String?, longitude: Double?, longitudeRef: String?) {
            self.init(latitude: latitude.map { Self.signed($0, ref: latitudeRef, negative: "S") },
                      longitude: longitude.map { Self.signed($0, ref: longitudeRef, negative: "W") })
        }

        private static func signed(_ value: Double, ref: String?, negative: String) -> Double {
            guard let letter = ref?.trimmingCharacters(in: .whitespaces).uppercased(),
                  !letter.isEmpty else { return value }
            return letter.hasPrefix(negative) ? -abs(value) : abs(value)
        }

        /// The hemisphere letters an image file stores beside the sizes.
        var latitudeRef: String { latitude < 0 ? "S" : "N" }
        var longitudeRef: String { longitude < 0 ? "W" : "E" }
    }

    /// The engine check that owns locations, and the finding type it reports for one.
    static let check = "METADATA"
    static let findingType = "GPS"

    /// Whether the detectors the user left on include that check. An empty list is the
    /// engine's "all of them" (ScanSettings.enabledChecks).
    static func isChecked(by checks: [String]) -> Bool {
        checks.isEmpty || checks.contains(check)
    }

    /// Whether the list may draw `photo`'s picture now.
    ///
    /// A photo that also has findings is a picture of the sensitive text, so it follows
    /// the rule of every other photo screen: hidden until the user asks to see it.
    /// `revealed` holds the ones they asked for, by `LocatedPhoto.id`.
    static func showsPicture(of photo: LocatedPhoto, revealed: Set<String>) -> Bool {
        !photo.hasFindings || revealed.contains(photo.id)
    }
}

/// One library photo that stores where it was taken: what the list needs to show it.
///
/// A photo in the library has no name. The list used to show the label the results give
/// it ("Photo 9 · 5 Dec 2026 at 14:03"), and the number in it is only the photo's place
/// in the scan, so it matched nothing the user could look up (found on a real iPhone:
/// "photo 9 does not mean anything unless I can see the actual picture"). The picture
/// is what identifies a photo, so this carries the way to ask the library for it.
///
/// A reference, not a copy: the picture stays in the photo library and is asked for
/// when the list draws it. No coordinate is among the fields.
struct LocatedPhoto: Identifiable, Equatable, Sendable {
    /// `PHAsset.localIdentifier`: how the list asks the photo library for the picture.
    let assetIdentifier: String
    /// The label the results use for this photo, so a photo with findings can be
    /// matched to its row there.
    let label: String
    /// When it was taken, for the date under its picture. nil when the library has none.
    let taken: Date?
    /// It also has findings, so its picture stays hidden until the user asks to see it
    /// (`PhotoLocation.showsPicture`).
    let hasFindings: Bool

    var id: String { assetIdentifier }
}

/// The words for it, in one place so Home's line and the list it opens agree, and so
/// the unit suite pins them in the iOS bundle and in the Mac bundle alike.
enum PhotoLocationText {
    /// The title of the list Home opens.
    static let title = "Photos With a Location"

    /// The line that opens the list, or nil when no photo that was checked stores a
    /// location: the row under "Photo locations" on the scan details screen, which
    /// Home's row leads to. It was a line under Review on Home itself, hence the name.
    /// `checked` is the count the Photos row on that screen shows ("163 of 200
    /// checked"), so the two name the same photos. It says what tapping it shows.
    static func homeLine(withLocation: Int, checked: Int) -> String? {
        guard withLocation > 0, checked > 0 else { return nil }
        if checked == 1 {
            return "The photo stores where it was taken. Tap to see it."
        }
        if withLocation >= checked {
            return "All \(checked) photos store where they were taken. Tap to see them."
        }
        if withLocation == 1 {
            return "1 of \(checked) photos stores where it was taken. Tap to see it."
        }
        return "\(withLocation) of \(checked) photos store where they were taken. Tap to see which."
    }

    /// Under the list: what it means, what to do about it, and what the app did not do.
    static let listFooter = "Each of these photos has the place it was taken saved with it, "
        + "and anyone you send the original to can read it. To send one without it, tap "
        + "Options on the share screen in Photos and turn off Location. Ferret Scan does not "
        + "keep the coordinates, and these photos are not counted as findings."

    // MARK: The pictures

    /// Under a picture in the list: the day the photo was taken, which is how the
    /// Photos app orders them too.
    static func day(_ taken: Date?,
                    formatter: DateFormatter = PhotoLocationText.dayFormatter) -> String {
        taken.map { formatter.string(from: $0) } ?? noDate
    }

    /// The title over one photo opened from the list: day and time, the same words the
    /// photo's label in the results ends with.
    static func dayAndTime(_ taken: Date?,
                           formatter: DateFormatter = PhotoLocationText.dayAndTimeFormatter) -> String {
        taken.map { formatter.string(from: $0) } ?? noDate
    }

    static let noDate = "No date"

    /// What VoiceOver says for a picture in the list. A hidden one says why.
    static func cellLabel(for photo: LocatedPhoto, showsPicture: Bool,
                          formatter: DateFormatter = PhotoLocationText.dayFormatter) -> String {
        let name = photo.taken == nil ? "Photo with no date"
                                      : "Photo taken \(day(photo.taken, formatter: formatter))"
        return showsPicture ? name : "\(name), hidden because it has findings"
    }

    /// In place of a photo that also has findings, until the user asks to see it.
    static let hiddenTitle = "Photo hidden"
    static let hiddenReason = "This photo also has findings, so it shows the sensitive text "
        + "itself. Tap Show Photo to see it."
    static let showButton = "Show Photo"
    static let hideButton = "Hide Photo"

    /// Under a shown photo that has findings: the name its row has in the results.
    static func resultsNote(for photo: LocatedPhoto) -> String {
        "In the results this photo is \u{201C}\(photo.label)\u{201D}."
    }

    /// When the library no longer hands the picture over: deleted since the scan, or
    /// access to it was taken away.
    static let unavailable = "This photo is no longer available in your library."

    /// The day alone, in the user's own format.
    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    /// Day and time, as the scan writes them into a photo's label.
    static let dayAndTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

// MARK: - Reading the photo, asking the engine

extension PhotoLocation {
    /// The position in an image file's own GPS tags, or nil when it has none.
    ///
    /// Reads the file's properties only. No pixel is decoded, so a 48-megapixel photo
    /// costs the same as a screenshot.
    static func position(in imageData: Data) -> Position? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any]
        else { return nil }
        return Position(
            latitude: (gps[kCGImagePropertyGPSLatitude as String] as? NSNumber)?.doubleValue,
            latitudeRef: gps[kCGImagePropertyGPSLatitudeRef as String] as? String,
            longitude: (gps[kCGImagePropertyGPSLongitude as String] as? NSNumber)?.doubleValue,
            longitudeRef: gps[kCGImagePropertyGPSLongitudeRef as String] as? String)
    }

    /// A one-pixel JPEG whose only metadata is `position`: the form the engine reads a
    /// location in. nil if the image could not be written.
    static func carrier(for position: Position) -> Data? {
        guard let pixel = onePixel else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, "public.jpeg" as CFString, 1, nil) else { return nil }
        let gps: [String: Any] = [
            kCGImagePropertyGPSLatitude as String: abs(position.latitude),
            kCGImagePropertyGPSLatitudeRef as String: position.latitudeRef,
            kCGImagePropertyGPSLongitude as String: abs(position.longitude),
            kCGImagePropertyGPSLongitudeRef as String: position.longitudeRef,
        ]
        let properties: [String: Any] = [kCGImagePropertyGPSDictionary as String: gps]
        CGImageDestinationAddImage(destination, pixel, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static let onePixel: CGImage? = CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()

    /// Whether the engine reports a location for `position`, at the user's settings.
    ///
    /// The engine's answer, not the app's. The position goes to the METADATA check as a
    /// file, like everything else this app scans, so the answer honours the detector
    /// switch (off means it is not asked, and the answer is no) and the report level.
    ///
    /// The file follows the photo pass's scratch lifecycle: written protected, scanned,
    /// deleted. Its folder shares the `scan-` prefix, so the launch and background sweeps
    /// (ScanViewModel.purgeScratch) remove one that a crash left behind.
    static func isReported(_ position: Position, checks: [String], policy: FindingPolicy) -> Bool {
        guard isChecked(by: checks), let image = carrier(for: position) else { return false }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scan-location-\(UUID().uuidString)", isDirectory: true)
        let file = dir.appendingPathComponent("location.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try image.write(to: file, options: .atomic)
            FileProtection.harden(directory: dir, file: file)
        } catch {
            return false
        }
        guard let result = Scanner.scan(paths: [file.path], checks: [check]).first else { return false }
        return policy.apply(to: result).findings.contains { $0.type == findingType }
    }
}
