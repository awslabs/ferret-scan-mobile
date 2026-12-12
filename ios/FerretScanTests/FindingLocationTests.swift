// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import SwiftUI
@testable import FerretScan

/// A row says where its value is: a line of the file's text, the file's own details,
/// or a file stored inside it.
///
/// Found by checking what a scan shows for a picture placed in a document. A Word file
/// holding one geotagged JPEG listed the picture's GPS position, author, copyright and
/// software beside the document's own rows, each as "Line N", where N is a line of the
/// picture's extracted details and no line of the document. The engine names the
/// picture on those findings ("report.docx -> image1.jpg"); the app's Go layer did not
/// pass it on.
///
/// What these pin, in the iOS bundle and the Mac bundle:
///   - the words for each place, and that a line of text still reads "Line N";
///   - that the name arrives sanitized and does not move a row's identity;
///   - the three places the words are shown: the row, the list across files, the report;
///   - that hiding a revealed value does not take the name away.
///
/// The end of the chain that needs the real engine (the name comes out of a scan of a
/// real Word file) is pinned in the Go facade's `embedded_part_test.go`.
@MainActor
final class FindingLocationTests: XCTestCase {

    private func finding(type: String = "GPS", validator: String = "metadata", line: Int = 1,
                         masked: String = "••.••••••", matchText: String = "",
                         part: String = "") -> Finding {
        Finding(type: type, validator: validator, confidence: .high, confidenceScore: 100,
                line: line, masked: masked, matchText: matchText, rationale: "",
                verdict: "likely_real", ordinal: 0, embeddedPart: part)
    }

    // MARK: - Which place, and the words for it

    func testAValueInTheFilesTextIsOnALine() {
        let location = finding(type: "SSN", validator: "ssn", line: 12).location
        XCTAssertEqual(location, .line(12))
        XCTAssertNil(location.place)
        XCTAssertEqual(location.label, "Line")
        XCTAssertEqual(location.value, "12")
        XCTAssertEqual(location.text, "Line 12")
        XCTAssertEqual(location.caption, "line 12")
        XCTAssertNil(location.embeddedPlace)
    }

    /// The METADATA check's findings are in the file's details, whatever line the
    /// engine counted there.
    func testAMetadataFindingIsInTheFilesDetails() {
        for validator in ["metadata", "METADATA"] {
            let location = finding(validator: validator, line: 1).location
            XCTAssertEqual(location, .fileDetails, "validator \(validator)")
            XCTAssertEqual(location.place, "File details")
            XCTAssertEqual(location.label, "Found in")
            XCTAssertEqual(location.value, "File details")
            XCTAssertEqual(location.text, "File details")
            XCTAssertEqual(location.caption, "file details")
            XCTAssertNil(location.embeddedPlace, "a file's own details are not a file stored inside it")
        }
    }

    func testAPictureStoredInTheFileIsNamed() {
        for name in ["image1.jpg", "IMG_0001.JPEG", "scan.png", "photo.heic", "figure.tiff"] {
            let location = finding(part: name).location
            XCTAssertEqual(location, .embeddedPicture(name))
            XCTAssertEqual(location.place, "Embedded picture \(name)")
            XCTAssertEqual(location.label, "Found in")
            XCTAssertEqual(location.value, "Embedded picture \(name)")
            XCTAssertEqual(location.text, "Embedded picture \(name)")
            XCTAssertEqual(location.caption, "embedded picture \(name)",
                           "the phrase is lowercase after a file name; the name keeps its case")
            XCTAssertEqual(location.embeddedPlace, "Embedded picture \(name)")
        }
    }

    /// The names engine v2.9.0 gives a picture stored in an OpenDocument file (the name it
    /// has under `Pictures/`, often a long hexadecimal one) and a JPEG a PDF stores (the
    /// page and the resource names that lead to it, "page3-Fm1-Im0.jpg" for a picture a form
    /// draws). Each ends in a picture extension, so each is worded as a picture. The first
    /// two were measured through the Go facade on test files; the third is the engine's own
    /// example of a name (`stored_pictures_test.go` pins that the facade passes such a name).
    func testAPictureInAnOpenDocumentFileOrAPDFIsNamedAsAPicture() {
        for name in ["41259BE4B240471090AF49BDCEBC5E06.jpg", "page1-Im0.jpg", "page3-Fm1-Im0.jpg"] {
            let location = finding(part: name).location
            XCTAssertEqual(location, .embeddedPicture(name))
            XCTAssertEqual(location.place, "Embedded picture \(name)")
        }
    }

    /// An attached document, a sound clip, a part with no extension: a file, not a
    /// picture.
    func testAnyOtherFileStoredInTheFileIsNamed() {
        for name in ["attachment.docx", "sheet.xlsx", "attachment.pdf", "clip.mp3", "oleObject1"] {
            let location = finding(part: name).location
            XCTAssertEqual(location, .embeddedFile(name))
            XCTAssertEqual(location.place, "Embedded file \(name)")
            XCTAssertEqual(location.caption, "embedded file \(name)")
            XCTAssertEqual(location.embeddedPlace, "Embedded file \(name)")
        }
    }

    /// Today the engine names the embedded file on its METADATA findings only. If it
    /// starts naming it on others, they are in that file too: the name decides, not the
    /// validator.
    func testTheEmbeddedFileDecidesWhateverTheValidator() {
        let location = finding(type: "PERSON_NAME", validator: "PERSON_NAME", line: 24,
                               part: "image1.jpg").location
        XCTAssertEqual(location, .embeddedPicture("image1.jpg"))
    }

    // MARK: - The decode boundary

    private func json(embeddedPart: String?) -> String {
        let part = embeddedPart.map { #","embeddedPart":"\#($0)""# } ?? ""
        return """
        {"results":[{"path":"/d/report.docx","name":"report.docx","findingCount":1,"high":1,
        "medium":0,"low":0,"findings":[{"type":"GPS","validator":"metadata","confidence":"HIGH",
        "confidenceScore":100,"line":1,"masked":"••.••••••","matchText":""\(part)}]}]}
        """
    }

    func testScanDecodeReadsTheEmbeddedPart() throws {
        let decoded = try XCTUnwrap(Scanner.decodeStrict(json(embeddedPart: "image1.jpg"))?.first?.findings.first)
        XCTAssertEqual(decoded.embeddedPart, "image1.jpg")
        XCTAssertEqual(decoded.location, .embeddedPicture("image1.jpg"))
    }

    /// The name is chosen by whoever wrote the scanned file. A right-to-left override in
    /// it would show "image1<U+202E>gpj.exe" as "image1exe.jpg", the trick the decode
    /// boundary already removes from the file's own name.
    func testScanDecodeSanitizesTheEmbeddedPart() throws {
        let rlo = "\u{202E}"
        let decoded = try XCTUnwrap(
            Scanner.decodeStrict(json(embeddedPart: "image1\(rlo)gpj.exe"))?.first?.findings.first)
        XCTAssertEqual(decoded.embeddedPart, "image1gpj.exe")
        XCTAssertEqual(decoded.location, .embeddedFile("image1gpj.exe"),
                       "what it is called once the override is gone decides the wording")
    }

    /// A response with no such key is a finding in the file itself.
    func testScanDecodeWithoutTheKeyLeavesItEmpty() throws {
        let decoded = try XCTUnwrap(Scanner.decodeStrict(json(embeddedPart: nil))?.first?.findings.first)
        XCTAssertEqual(decoded.embeddedPart, "")
        XCTAssertEqual(decoded.location, .fileDetails)
    }

    /// Insights history, the reveal set and the AI verdicts are keyed by `id`. A newer
    /// engine naming a part it did not name before must not move those keys.
    func testTheEmbeddedPartIsNotPartOfTheRowIdentity() {
        XCTAssertEqual(finding(part: "").id, finding(part: "image1.jpg").id)
        XCTAssertEqual(finding(part: "").qualifiedID(inFileAt: "/d/report.docx"),
                       finding(part: "image1.jpg").qualifiedID(inFileAt: "/d/report.docx"))
    }

    // MARK: - Where the words are shown

    /// A single file's list: a closed row has a caption only for a file stored inside
    /// this one. A document that holds one picture twice lists each of the picture's
    /// values twice with the same title, value and level, so the caption is all that
    /// tells the two rows apart.
    func testAClosedRowInAFilesListNamesOnlyAnEmbeddedFile() {
        XCTAssertNil(FindingRow(finding: finding(type: "SSN", validator: "ssn", line: 12), reveal: false).caption)
        XCTAssertNil(FindingRow(finding: finding(), reveal: false).caption,
                     "a file's own details add no caption: every row of a photo would carry one")
        XCTAssertEqual(FindingRow(finding: finding(part: "image1.jpg"), reveal: false).caption,
                       "Embedded picture image1.jpg")
        XCTAssertEqual(FindingRow(finding: finding(part: "image2.jpg"), reveal: false).caption,
                       "Embedded picture image2.jpg")
    }

    /// A list across files passes its own caption, which already says where.
    func testAListAcrossFilesNamesTheFileAndThePlace() {
        func flat(_ finding: Finding, in name: String) -> FlatFinding {
            FlatFinding(finding: finding, filePath: "/d/\(name)", fileName: name,
                        fileExt: "." + (name as NSString).pathExtension)
        }
        XCTAssertEqual(flat(finding(type: "SSN", validator: "ssn", line: 3), in: "contacts.csv").fileCaption,
                       "contacts.csv · line 3", "a line of text reads as it did before")
        XCTAssertEqual(flat(finding(), in: "IMG_0042.jpg").fileCaption, "IMG_0042.jpg · file details")
        let inPicture = flat(finding(part: "image1.jpg"), in: "report.docx")
        XCTAssertEqual(inPicture.fileCaption, "report.docx · embedded picture image1.jpg")
        XCTAssertEqual(FindingRow(finding: inPicture.finding, reveal: false,
                                  fileContext: inPicture.fileCaption).caption,
                       "report.docx · embedded picture image1.jpg",
                       "the list's caption is shown once, not followed by the row's own")
    }

    /// The caption wraps and is not cut. On one line its middle was cut out, and the
    /// middle is where the place starts: All Findings drew "word-embedded-j…picture
    /// image1.jpg", and a large text size drew the place alone as "Embed…age1.jpg"
    /// (seen on the iPhone simulator, 2026-12-10). How the lines are drawn is the
    /// view's, and no unit test sees it. That the view gives the caption no line limit
    /// is what this pins: a limit cuts the place again for a longer file name or a
    /// larger text size.
    func testTheCaptionHasNoLineLimit() {
        XCTAssertNil(FindingRow.captionLineLimit,
                     "a line limit cuts the place out of a long enough caption")
    }

    func testThePDFLineSaysWhereTheValueIs() {
        XCTAssertEqual(ReportGenerator.findingLine(finding(type: "SSN", validator: "ssn", line: 12,
                                                           masked: "•••-••-••••")),
                       "  Social Security Number  ·  High  ·  Line 12  ·  •••-••-••••",
                       "a line of text reads as it did before")
        XCTAssertEqual(ReportGenerator.findingLine(finding()),
                       "  GPS Location  ·  High  ·  File details  ·  ••.••••••")
        XCTAssertEqual(ReportGenerator.findingLine(finding(part: "image1.jpg")),
                       "  GPS Location  ·  High  ·  Embedded picture image1.jpg  ·  ••.••••••")
    }

    private func csv(_ findings: [Finding]) throws -> [String] {
        let file = FileFindings(path: "/tmp/report.docx", name: "report.docx",
                                incomplete: false, error: "", findings: findings)
        let url = try ReportGenerator.generateCSV(folderName: "Test",
                                                  findingsByPath: ["/tmp/report.docx": file])
        defer { try? FileManager.default.removeItem(at: url) }
        return try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
    }

    /// The new column is the last one, so whatever reads the first eight by position is
    /// not disturbed, and "Line" keeps the engine's number.
    func testTheCSVGainsALastColumnAndKeepsTheOthers() throws {
        let lines = try csv([finding(type: "SSN", validator: "ssn", line: 12, masked: "•••-••-••••"),
                             finding(line: 1),
                             finding(line: 2, part: "image1.jpg")])
        XCTAssertEqual(lines.first,
                       "File,Finding Type,Confidence,Score,Line,Masked Value,Detector,Assessment,Found In")
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[1],
                       #""report.docx","Social Security Number","High",100,12,"•••-••-••••","ssn","Likely real","""#,
                       "a value on a line of text leaves the new cell empty")
        XCTAssertEqual(lines[2],
                       #""report.docx","GPS Location","High",100,1,"••.••••••","metadata","Likely real","File details""#)
        XCTAssertEqual(lines[3],
                       #""report.docx","GPS Location","High",100,2,"••.••••••","metadata","Likely real","Embedded picture image1.jpg""#)
    }

    /// The name is text from inside the scanned file. In the cell it follows the words
    /// "Embedded picture", so it cannot begin a formula; a quote in it must still not
    /// end the cell.
    func testTheCSVQuotesAnEmbeddedFileName() throws {
        let lines = try csv([finding(part: #"=cmd|" /C calc"!A1.jpg"#)])
        XCTAssertEqual(lines.count, 2, "the name must not start a second row")
        XCTAssertTrue(lines[1].hasSuffix(#","Embedded picture =cmd|"" /C calc""!A1.jpg""#),
                      "the cell must be quoted, with the name's quotes doubled; got: \(lines[1])")
    }

    // MARK: - Hiding a revealed value

    /// Re-masking rebuilds each finding without its raw value. It must carry the name
    /// across, or a row stops saying which picture it is from once the user hides it.
    func testHidingARevealedValueKeepsTheEmbeddedPart() throws {
        let vm = ScanViewModel()
        let path = "/tmp/report.docx"
        vm.findingsByPath[path] = FileFindings(
            path: path, name: "report.docx", incomplete: false, error: "",
            findings: [finding(matchText: "47.620500, -122.349300", part: "image1.jpg")])

        vm.maskValues(for: path)

        let after = try XCTUnwrap(vm.findingsByPath[path]?.findings.first)
        XCTAssertEqual(after.matchText, "", "the raw value must be gone")
        XCTAssertEqual(after.embeddedPart, "image1.jpg", "the name of the picture must stay")
        XCTAssertEqual(after.location, .embeddedPicture("image1.jpg"))
    }
}
