// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Where in a file a finding is, in words the person reading the row can act on.
///
/// Every row used to say "Line N". That is right for a value in a file's text. For two
/// other kinds of finding the engine's line number counts lines of text the engine
/// extracted, and is no line of anything the user can open:
///
///   • a value in the file's own details (document properties, a photo's Exif, audio
///     and video tags), which the engine's METADATA check reports. "Line 1" beside a
///     photo's GPS position is the first line of the details read out of the photo;
///   • a value in a file stored inside the scanned one: a picture placed in a Word,
///     PowerPoint or Excel file (and, from engine v2.9.0, in an OpenDocument file, or the
///     JPEG a PDF stores), a document attached to another. The engine reads
///     those too and reports what it finds as findings of the outer file. A Word file
///     holding one geotagged picture listed "GPS Location, Line 1" beside its own rows,
///     and nothing said the position came from the picture (measured on a test file:
///     7 of its 11 rows came from the picture).
///
/// WHO DECIDES (SPEC §7.3: detection is the engine's, never Swift's). Nothing here
/// detects anything. The engine says which validator raised a finding and which
/// embedded file it was in; this type only chooses the words.
///
/// WHAT IT CANNOT SAY:
///   • The engine names the embedded file for the findings of its METADATA check only.
///     A person's name that the name check finds in a picture's Artist field arrives
///     with a line number and no embedded file, so it still reads "Line N" (engine
///     v2.7.0, v2.8.0 and v2.9.0). The same holds for such a finding in the file's own
///     details.
///   • The name is the one the file has INSIDE the document ("image1.jpg"), which a
///     person never sees in Word. It says the value is in a picture. With several
///     pictures it does not say which one.
///   • A picture inside an attached document is reported under the attachment's name:
///     the engine names one level.
enum FindingLocation: Equatable {
    /// A line of the file's text.
    case line(Int)
    /// The file's own details.
    case fileDetails
    /// A picture stored inside the file, by the name it has there.
    case embeddedPicture(String)
    /// Any other file stored inside the file: an attached document, a sound clip.
    case embeddedFile(String)

    /// The validator the engine names on its METADATA check's findings.
    static let detailsValidator = "metadata"

    /// - Parameters:
    ///   - line: the engine's line number.
    ///   - validator: the validator that raised the finding (`Finding.validator`).
    ///   - embeddedPart: the embedded file the engine says the finding is in, or "".
    init(line: Int, validator: String, embeddedPart: String) {
        if !embeddedPart.isEmpty {
            // The app's one list of picture extensions (FileCategory), so a format
            // added there is worded as a picture here without a second list to update.
            let ext = (embeddedPart as NSString).pathExtension
            self = FileCategory.from(ext: ext) == .images
                ? .embeddedPicture(embeddedPart) : .embeddedFile(embeddedPart)
        } else if validator.caseInsensitiveCompare(Self.detailsValidator) == .orderedSame {
            self = .fileDetails
        } else {
            self = .line(line)
        }
    }

    /// The place in words, or nil when it is a line of the file's text.
    var place: String? {
        switch self {
        case .line: return nil
        case .fileDetails: return "File details"
        case .embeddedPicture(let name): return "Embedded picture \(name)"
        case .embeddedFile(let name): return "Embedded file \(name)"
        }
    }

    /// The heading of the entry in an open row: "Line", or "Found in" for a place.
    var label: String { place == nil ? "Line" : "Found in" }

    /// What goes beside `label`: the line number, or the place.
    var value: String {
        if case .line(let number) = self { return "\(number)" }
        return place ?? ""
    }

    /// One phrase, for a line of the exported report: "Line 12", "File details",
    /// "Embedded picture image1.jpg".
    var text: String {
        if case .line(let number) = self { return "Line \(number)" }
        return place ?? ""
    }

    /// The same phrase to follow a file name, in a list of findings from many files:
    /// "line 12", "file details", "embedded picture image1.jpg". Written out per case
    /// and not lowercased from `text`, which would lowercase the file's name too.
    var caption: String {
        switch self {
        case .line(let number): return "line \(number)"
        case .fileDetails: return "file details"
        case .embeddedPicture(let name): return "embedded picture \(name)"
        case .embeddedFile(let name): return "embedded file \(name)"
        }
    }

    /// The place, when it is a file stored inside the scanned one; nil otherwise.
    ///
    /// What a closed row shows under its value in a single file's list. Rows of a file
    /// that holds one picture twice agree on title, value and level, so this is the only
    /// thing on a closed row that tells them apart.
    var embeddedPlace: String? {
        switch self {
        case .embeddedPicture, .embeddedFile: return place
        case .line, .fileDetails: return nil
        }
    }
}
