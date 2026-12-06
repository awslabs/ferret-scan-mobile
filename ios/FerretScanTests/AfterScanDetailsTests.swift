// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// What Home says under Review once a device scan has finished.
///
/// Two findings from a real iPhone. The line read "12 of 200 photos read", which counted
/// only the photos that held text, so it read as 188 photos the app could not read. And
/// "2 files not fully examined" was a phrase with nothing behind it: no way to see which
/// files, or why. Photos are now counted in full, and the files that were not fully
/// examined are a list, each with its reason.
@MainActor
final class AfterScanDetailsTests: XCTestCase {

    private typealias Outcome = DeviceScanCoordinator.PhotoOutcome

    private func photos(_ requested: Int, withText: Int, noText: Int, unreadable: Int = 0,
                        withLocation: [String] = [], attempted: Bool = true) -> Outcome {
        // One entry per label; the identifier stands in for the library's own.
        let located = withLocation.enumerated().map { index, label in
            LocatedPhoto(assetIdentifier: "asset-\(index)", label: label, taken: nil,
                         hasFindings: false)
        }
        return Outcome(requested: requested, withText: withText, noText: noText,
                       unreadable: unreadable, withFindings: 0, locatedPhotos: located,
                       attempted: attempted)
    }

    // MARK: - Photos

    /// The case from the device: mostly ordinary pictures, a few screenshots. Every
    /// photo is accounted for, and nothing is flagged, because nothing went wrong.
    func testEveryPhotoIsAccountedFor() {
        let outcome = photos(200, withText: 12, noText: 188)
        XCTAssertEqual(outcome.summary, ["200 photos checked", "12 had text", "188 had no text"])
        XCTAssertNil(outcome.caveat, "a photo with no text in it was looked at; it is not a gap")
    }

    /// The false alarm this replaces. A library with no text in it used to be told "None
    /// of your 200 photos could be read. Photos stored only in iCloud are not
    /// downloaded", about photos that had been read perfectly well.
    func testALibraryWithNoTextIsNotToldItsPhotosCouldNotBeRead() {
        let outcome = photos(200, withText: 0, noText: 200)
        XCTAssertNil(outcome.caveat)
        XCTAssertEqual(outcome.summary, ["200 photos checked", "none had text"])
    }

    func testWhenEveryPhotoHadTextTheLineSaysSoOnce() {
        XCTAssertEqual(photos(5, withText: 5, noText: 0).summary, ["5 photos checked", "all had text"])
    }

    func testASinglePhotoReadsAsOne() {
        XCTAssertEqual(photos(1, withText: 1, noText: 0).summary, ["1 photo checked", "it had text"])
        XCTAssertEqual(photos(1, withText: 0, noText: 1).summary, ["1 photo checked", "it had no text"])
    }

    /// A photo that could not be opened IS a gap: the count of photos checked falls
    /// short of the photos asked for, and the amber caveat says how many and why.
    func testPhotosThatCouldNotBeOpenedAreTheGap() throws {
        let outcome = photos(200, withText: 10, noText: 180, unreadable: 10)
        XCTAssertEqual(outcome.checked, 190)
        XCTAssertEqual(outcome.summary, ["190 of 200 photos checked", "10 had text", "180 had no text"])
        let caveat = try XCTUnwrap(outcome.caveat)
        XCTAssertTrue(caveat.hasPrefix("10 of 200 photos couldn't be read"), caveat)
    }

    func testWhenNoPhotoCouldBeOpenedTheCaveatSaysNone() throws {
        let outcome = photos(200, withText: 0, noText: 0, unreadable: 200)
        XCTAssertEqual(outcome.summary, ["0 of 200 photos checked"])
        let caveat = try XCTUnwrap(outcome.caveat)
        XCTAssertTrue(caveat.hasPrefix("None of your 200 photos could be read"), caveat)
    }

    /// Stop pressed part-way: fewer photos were checked than asked for, and none of the
    /// rest was unreadable. Home's "Scan stopped" line explains it; an iCloud caveat
    /// here would blame storage for the user's own Stop.
    func testAStoppedScanIsNotBlamedOnICloud() {
        let partWay = photos(200, withText: 3, noText: 4)
        XCTAssertEqual(partWay.summary, ["7 of 200 photos checked", "3 had text", "4 had no text"])
        XCTAssertNil(partWay.caveat)

        let beforeTheFirst = photos(200, withText: 0, noText: 0)
        XCTAssertEqual(beforeTheFirst.summary, ["0 of 200 photos checked"])
        XCTAssertNil(beforeTheFirst.caveat)
    }

    /// With no photos to count there is no count: the caveat alone says why.
    func testNoCountWhenPhotosWereNotLookedAt() throws {
        let notAllowed = photos(0, withText: 0, noText: 0, attempted: false)
        XCTAssertEqual(notAllowed.summary, [])
        XCTAssertTrue(try XCTUnwrap(notAllowed.caveat).contains("isn't allowed"))

        let emptyLibrary = photos(0, withText: 0, noText: 0)
        XCTAssertEqual(emptyLibrary.summary, [])
        XCTAssertTrue(try XCTUnwrap(emptyLibrary.caveat).hasPrefix("No photos were found"))
    }

    // MARK: - Photos that store where they were taken

    /// A third finding from the same iPhone: a camera roll of geotagged photos, and no
    /// word about location anywhere. The line counts against the photos that were
    /// checked, the number the summary beside it already shows, and the list it opens
    /// holds exactly the photos it counts.
    func testTheLocationLineCountsAgainstThePhotosThatWereChecked() {
        let labels = (1...143).map { "Photo \($0)" }
        let outcome = photos(200, withText: 12, noText: 188, withLocation: labels)
        XCTAssertEqual(outcome.locationLine,
                       "143 of 200 photos store where they were taken. Tap to see which.")
        XCTAssertEqual(outcome.withLocation, 143)
        XCTAssertEqual(outcome.locatedPhotos.map(\.label), labels,
                       "the list and the count are one value")
        XCTAssertNil(outcome.caveat, "a photo that stores a location was read; it is not a gap")
    }

    /// A photo that could not be opened was not asked, so it is in neither number.
    func testPhotosThatCouldNotBeOpenedAreNotInTheLocationLine() {
        let outcome = photos(200, withText: 10, noText: 180, unreadable: 10,
                             withLocation: ["Photo 1", "Photo 2"])
        XCTAssertEqual(outcome.summary.first, "190 of 200 photos checked")
        XCTAssertEqual(outcome.locationLine,
                       "2 of 190 photos store where they were taken. Tap to see which.")
    }

    /// The commonest photo with a location is one with no text in it, the kind the
    /// text pass reports nothing about.
    func testAPhotoWithNoTextCanStoreALocation() {
        let outcome = photos(3, withText: 0, noText: 3, withLocation: ["Photo 2"])
        XCTAssertEqual(outcome.summary, ["3 photos checked", "none had text"])
        XCTAssertEqual(outcome.locationLine,
                       "1 of 3 photos stores where it was taken. Tap to see it.")
    }

    func testThereIsNoLocationLineWhenNoPhotoStoresOne() {
        XCTAssertNil(photos(200, withText: 12, noText: 188).locationLine)
        XCTAssertNil(photos(0, withText: 0, noText: 0).locationLine)
        XCTAssertNil(photos(0, withText: 0, noText: 0, attempted: false).locationLine)
    }

    // MARK: - Files that were not fully examined

    private func finding() -> Finding {
        Finding(type: "EMAIL", validator: "email", confidence: .high, confidenceScore: 90,
                line: 1, masked: "a@b", matchText: "", rationale: "", verdict: "match", ordinal: 0)
    }

    private func file(_ name: String, incomplete: Bool = false, cause: String? = nil,
                      prose: String = "", error: String = "", findings: [Finding] = []) -> FileFindings {
        FileFindings(path: "/folder/\(name)", name: name, incomplete: incomplete,
                     incompleteReason: prose,
                     notExamined: cause.map { [NotExaminedInfo(cause: $0, detail: "engine detail")] } ?? [],
                     error: error, findings: findings)
    }

    func testAFullyExaminedFileHasNoReason() {
        XCTAssertNil(file("clean.txt").coverageGapReason)
        XCTAssertNil(file("hit.txt", findings: [finding()]).coverageGapReason)
    }

    /// The list and the file's own screen must say the same thing about the same file.
    func testTheReasonIsTheSentenceTheFilesOwnScreenShows() {
        for cause in ["cannot read", "cannot parse", "no body text (metadata still scanned)",
                      "coverage cut short", "symlink not followed", "file too large to scan"] {
            let f = file("x.pdf", incomplete: true, cause: cause)
            XCTAssertEqual(f.coverageGapReason, f.coverageExplanation, cause)
            XCTAssertEqual(f.coverageGapReason, NotExaminedInfo(cause: cause, detail: "").sentence, cause)
        }
    }

    func testWithNoStatedCauseTheEnginesOwnLineIsTheReason() {
        let f = file("x.docx", incomplete: true, prose: "no document text extracted")
        XCTAssertEqual(f.coverageGapReason, "no document text extracted")
    }

    func testAReadErrorIsTheReason() {
        let f = file("locked.pdf", error: "permission denied")
        XCTAssertTrue(f.notFullyExamined)
        XCTAssertEqual(f.coverageGapReason, "permission denied")
    }

    /// A row that says a file was not fully examined and then says nothing is the dead
    /// end this replaces: whatever the engine did or did not state, there is a sentence.
    func testEveryFileThatWasNotFullyExaminedHasSomethingToSay() throws {
        let cases = [
            file("a", incomplete: true),
            file("b", incomplete: true, cause: ""),
            file("c", incomplete: true, cause: "a-cause-from-a-newer-engine"),
            file("d", incomplete: true, prose: "cut short", error: "and an error"),
            file("e", error: "an error"),
            file("f", incomplete: true, findings: [finding()]),
        ]
        for f in cases {
            let reason = try XCTUnwrap(f.coverageGapReason, f.name)
            XCTAssertFalse(reason.isEmpty, f.name)
        }
        XCTAssertEqual(file("a", incomplete: true).coverageGapReason, "This file was not fully examined.")
    }

    func testHomesLineSaysWhatTappingItShows() {
        XCTAssertEqual(CoverageGapText.homeLine(count: 1),
                       "1 file not fully examined. Tap to see which, and why.")
        XCTAssertEqual(CoverageGapText.homeLine(count: 2),
                       "2 files not fully examined. Tap to see which, and why.")
    }

    /// The list holds exactly the files the count beside it names, on both routes: Home
    /// counts every file that was not fully examined, and the dashboard's yellow tier
    /// counts only the ones with no findings (the others are drawn in red or orange).
    func testEachListHoldsExactlyTheFilesItsCountNames() {
        let files = [
            file("clean.txt"),
            file("hit.txt", findings: [finding()]),
            file("b-scan.pdf", incomplete: true, cause: "no body text (metadata still scanned)"),
            file("a-partial.docx", incomplete: true, cause: "coverage cut short", findings: [finding()]),
            file("c-locked.txt", error: "permission denied"),
        ]
        let vm = ScanViewModel()
        vm.findingsByPath = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })

        let all = CoverageGapText.files(in: vm.findingsByPath)
        XCTAssertEqual(all.map(\.name), ["a-partial.docx", "b-scan.pdf", "c-locked.txt"], "by name")
        XCTAssertEqual(all.count, vm.filesNotFullyExamined, "Home's count and Home's list")

        let tier = CoverageGapText.files(in: vm.findingsByPath, withoutFindingsOnly: true)
        XCTAssertEqual(tier.map(\.name), ["b-scan.pdf", "c-locked.txt"])
        XCTAssertEqual(tier.count, vm.filesNotExaminedWithoutFindings, "the tier's count and its list")
    }

    /// Two files with one name in different folders keep a fixed order, so the list does
    /// not reshuffle between two looks at it.
    func testFilesThatShareANameKeepAFixedOrder() {
        let one = FileFindings(path: "/a/report.pdf", name: "report.pdf", incomplete: true,
                               error: "", findings: [])
        let two = FileFindings(path: "/b/report.pdf", name: "report.pdf", incomplete: true,
                               error: "", findings: [])
        for _ in 0..<5 {
            let listed = CoverageGapText.files(in: [two.path: two, one.path: one])
            XCTAssertEqual(listed.map(\.path), ["/a/report.pdf", "/b/report.pdf"])
        }
    }
}
