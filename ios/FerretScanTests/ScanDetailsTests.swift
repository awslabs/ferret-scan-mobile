// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Home's "Scan details" row after a device scan, and the screen it opens.
///
/// Asked from a real iPhone: Home piled up to five lines of small text under the Review
/// button, and three of them were buttons that looked like text. Home now keeps one row,
/// which still says in amber how much the scan could not check, and the screen behind it
/// has room for the rest: what was scanned, what was not checked, the photos that store
/// a location, and the settings the scan ran with.
///
/// These pin what the row and the screen say (ScanDetails.swift). Nothing here needs a
/// view or a file system, so the suite runs in the Mac bundle too.
final class ScanDetailsTests: XCTestCase {

    private typealias Outcome = DeviceScanCoordinator.PhotoOutcome

    // MARK: - Fixtures

    /// The photo pass of the sample scan: 200 asked for, 37 stored only in iCloud, and
    /// `located` of the rest storing where they were taken.
    private func photos(_ requested: Int = 200, withText: Int = 12, noText: Int = 151,
                        unreadable: Int = 37, located: Int = 0, attempted: Bool = true) -> Outcome {
        let withLocation = (0..<located).map { index in
            LocatedPhoto(assetIdentifier: "asset-\(index)", label: "Photo \(index + 1)",
                         taken: nil, hasFindings: false)
        }
        return Outcome(requested: requested, withText: withText, noText: noText,
                       unreadable: unreadable, withFindings: 0, locatedPhotos: withLocation,
                       attempted: attempted)
    }

    private func options(_ sensitivity: FindingSensitivity = .highOnly, checks: [String] = [],
                         allOff: Bool = false, recursive: Bool = true, hidden: Bool = false,
                         photoLimit: Int = 200) -> DeviceScanOptions {
        DeviceScanOptions(scan: ScanOptions(recursive: recursive, includeHidden: hidden,
                                            checks: checks, allDetectorsDisabled: allOff,
                                            sensitivity: sensitivity),
                          photoScanLimit: photoLimit)
    }

    /// One format everywhere, so the suite gives the same answer on any machine. The
    /// app itself uses the user's own.
    private var fixedFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "d MMM yyyy 'at' HH:mm"
        return formatter
    }

    /// 5 December 2026, 14:03:11 UTC.
    private let finished = Date(timeIntervalSince1970: 1_796_479_391)

    // MARK: - Home's row

    /// The sample: two files and 37 photos the scan could not vouch for, and a setting
    /// changed since. One short amber line, where Home used to stack three.
    func testHomesRowCountsWhatWasNotCheckedAndSaysTheSettingsChanged() {
        let details = ScanDetails(files: 1423, photos: photos(), filesNotFullyExamined: 2,
                                  scannedWith: options(), settingsNow: options(.everything))
        XCTAssertEqual(details.homeGapLine, "2 files and 37 photos not checked · settings changed")
    }

    /// A file that was opened and not checked completely, one that could not be opened,
    /// and one the listing never returned are all files the scan cannot vouch for.
    func testEveryKindOfFileTheScanCouldNotVouchForIsCounted() {
        let details = ScanDetails(filesNotFullyExamined: 2, filesNotRead: 1, filesNotListed: 4)
        XCTAssertEqual(details.filesNotChecked, 7)
        XCTAssertEqual(details.homeGapLine, "7 files not checked")
        XCTAssertEqual(ScanDetails(filesNotRead: 1).homeGapLine, "1 file not checked")
    }

    func testPhotosThatCouldNotBeOpenedAreCountedAlone() {
        XCTAssertEqual(ScanDetails(photos: photos()).homeGapLine, "37 photos not checked")
        XCTAssertEqual(ScanDetails(photos: photos(unreadable: 1)).homeGapLine, "1 photo not checked")
    }

    /// What was left out whole is named, not counted: Photos when the app may not read
    /// them, and each place the scan could not read.
    func testWhatWasLeftOutWholeIsNamed() {
        let notAllowed = photos(0, withText: 0, noText: 0, unreadable: 0, attempted: false)
        let downloads = ScanDetails.PlaceGap(name: "Downloads", reason: "Access lost.")
        XCTAssertEqual(ScanDetails(photos: notAllowed).homeGapLine, "Photos not scanned")
        XCTAssertEqual(ScanDetails(placesNotScanned: [downloads]).homeGapLine, "Downloads not scanned")
        XCTAssertEqual(ScanDetails(photos: notAllowed, filesNotFullyExamined: 1,
                                   placesNotScanned: [downloads]).homeGapLine,
                       "1 file not checked · Photos and Downloads not scanned")
    }

    /// Photos that were not allowed are not also counted as photos that could not be
    /// opened: nothing was asked for.
    func testPhotosThatWereNotAllowedAreNotCounted() {
        let notAllowed = photos(0, withText: 0, noText: 0, unreadable: 0, attempted: false)
        XCTAssertEqual(ScanDetails(photos: notAllowed).photosNotChecked, 0)
        XCTAssertTrue(ScanDetails(photos: notAllowed).photosNotAllowed)
        XCTAssertFalse(ScanDetails(photos: photos()).photosNotAllowed)
        XCTAssertFalse(ScanDetails().photosNotAllowed, "no photo pass at all is not a refusal")
    }

    func testAnEmptyLibraryAndACutShortListingAreSaid() {
        let empty = photos(0, withText: 0, noText: 0, unreadable: 0)
        XCTAssertEqual(ScanDetails(photos: empty).homeGapLine, "No photos found")
        XCTAssertEqual(ScanDetails(listingCutShort: true).homeGapLine, "Folder listing cut short")
        XCTAssertEqual(ScanDetails(filesNotListed: 3, listingCutShort: true).homeGapLine,
                       "3 files not checked", "a listing with a count is said once, as the count")
    }

    /// A line that opens with a word, not a count, starts with a capital.
    func testALineThatOpensWithAWordStartsWithACapital() {
        let details = ScanDetails(scannedWith: options(), settingsNow: options(photoLimit: 500))
        XCTAssertEqual(details.homeGapLine, "Settings changed")
    }

    /// With nothing missed the row is not amber. It says what was checked.
    func testWithNothingMissedTheRowSaysWhatWasChecked() {
        let all = photos(200, withText: 12, noText: 188, unreadable: 0)
        let details = ScanDetails(files: 1423, photos: all, scannedWith: options(),
                                  settingsNow: options())
        XCTAssertNil(details.homeGapLine)
        XCTAssertEqual(details.homeCoveredLine, "1423 files and 200 photos checked")
        XCTAssertEqual(ScanDetails(files: 1).homeCoveredLine, "1 file checked")
        XCTAssertEqual(ScanDetails(photos: all).homeCoveredLine, "200 photos checked")
        XCTAssertNil(ScanDetails().homeCoveredLine)
    }

    func testTheRowSaysHowManyPhotosStoreALocation() {
        XCTAssertEqual(ScanDetails(photos: photos(located: 143)).homeLocationLine,
                       "143 photos store a location")
        XCTAssertEqual(ScanDetails(photos: photos(located: 1)).homeLocationLine,
                       "1 photo stores a location")
        XCTAssertNil(ScanDetails(photos: photos()).homeLocationLine)
        XCTAssertNil(ScanDetails().homeLocationLine)
    }

    /// The grey line under Review keeps what needs a look and what was cleared. The
    /// photo counts that used to open it are on the details screen.
    func testHomesCountsLineIsHighRiskFilesAndCleanOnes() {
        XCTAssertEqual(ScanDetailsText.homeCounts(highRiskFiles: 3, clean: 1412),
                       "3 high-risk files · 1412 clean")
        XCTAssertEqual(ScanDetailsText.homeCounts(highRiskFiles: 1, clean: 0), "1 high-risk file")
        XCTAssertEqual(ScanDetailsText.homeCounts(highRiskFiles: 0, clean: 7), "7 clean")
        XCTAssertNil(ScanDetailsText.homeCounts(highRiskFiles: 0, clean: 0))
    }

    // MARK: - What was scanned

    func testWhatWasScannedNamesTheFilesThePlacesAndThePhotos() {
        let details = ScanDetails(files: 1423,
                                  places: ["Ferret Scan's folder", "Downloads", "iCloud Drive"],
                                  filesLeftOut: 340, photos: photos(), finished: finished)
        let rows = details.scannedRows(formatter: fixedFormatter)

        XCTAssertEqual(rows.map(\.id), ["files", "photos", "leftOut", "finished"])
        XCTAssertEqual(rows[0].value, "1423 in 3 places")
        XCTAssertEqual(rows[0].detail, "Ferret Scan's folder, Downloads and iCloud Drive")
        XCTAssertEqual(rows[1].value, "163 of 200 checked")
        XCTAssertEqual(rows[1].detail, "12 had text, 151 had no text")
        XCTAssertEqual(rows[2].value, "340 files")
        XCTAssertEqual(rows[2].opens, .filesLeftOut, "the count leads to the files it counts")
        XCTAssertEqual(rows[3].value, "5 Dec 2026 at 14:03")
        XCTAssertNil(rows[0].opens)
        XCTAssertNil(rows[1].opens)
    }

    func testTheFilesRowSaysSoWhenAPlaceHeldNothingToScan() throws {
        let details = ScanDetails(files: 0, places: ["Ferret Scan's folder"])
        let row = try XCTUnwrap(details.scannedRows().first)
        XCTAssertEqual(row.value, "None found")
        XCTAssertEqual(row.detail, "Ferret Scan's folder")
        XCTAssertEqual(ScanDetails(files: 5, places: ["Downloads"]).scannedRows().first?.value,
                       "5 in 1 place")
    }

    /// Only what there is something to say about gets a row.
    func testRowsAppearOnlyForWhatTheScanHad() {
        XCTAssertEqual(ScanDetails().scannedRows().map(\.id), [])
        XCTAssertEqual(ScanDetails(photos: photos()).scannedRows().map(\.id), ["photos"],
                       "a scan that read no folder has no Files row")
    }

    func testThePhotosRowCoversEveryOutcome() {
        let all = photos(200, withText: 12, noText: 188, unreadable: 0)
        XCTAssertEqual(ScanDetailsText.photosValue(all), "200 checked")
        XCTAssertEqual(ScanDetailsText.photosDetail(all), "12 had text, 188 had no text")

        let notAllowed = photos(0, withText: 0, noText: 0, unreadable: 0, attempted: false)
        XCTAssertEqual(ScanDetailsText.photosValue(notAllowed), "Not scanned")
        XCTAssertNil(ScanDetailsText.photosDetail(notAllowed))

        let empty = photos(0, withText: 0, noText: 0, unreadable: 0)
        XCTAssertEqual(ScanDetailsText.photosValue(empty), "None found")
        XCTAssertNil(ScanDetailsText.photosDetail(empty))

        let noneOpened = photos(200, withText: 0, noText: 0, unreadable: 200)
        XCTAssertEqual(ScanDetailsText.photosValue(noneOpened), "0 of 200 checked")
        XCTAssertNil(ScanDetailsText.photosDetail(noneOpened))
    }

    /// The default format is the user's own, and never empty.
    func testTheUsersOwnDateFormatIsUsedByDefault() throws {
        let row = try XCTUnwrap(ScanDetails(finished: finished).scannedRows().first)
        XCTAssertEqual(row.id, "finished")
        XCTAssertFalse(try XCTUnwrap(row.value).isEmpty)
    }

    // MARK: - Not checked

    /// The sentences Home and the results already used are the ones the screen shows,
    /// so the two cannot disagree about the same scan.
    func testNotCheckedKeepsTheSentencesTheAppAlreadyUsed() throws {
        let outcome = photos()
        let details = ScanDetails(photos: outcome, filesNotFullyExamined: 2)
        let rows = details.notCheckedRows

        XCTAssertEqual(rows.map(\.id), ["notFullyExamined", "photosNotChecked"])
        XCTAssertEqual(rows[0].title, CoverageGapText.homeLine(count: 2))
        XCTAssertEqual(rows[0].opens, .filesNotFullyExamined)
        XCTAssertEqual(rows[1].title, try XCTUnwrap(outcome.caveat))
        XCTAssertNil(rows[1].opens, "photos stored only in iCloud have nothing to tap")
    }

    /// The one photo caveat with something to tap: Photos was never allowed, and the
    /// row opens the places screen, as the line on Home did.
    func testPhotosThatWereNotAllowedOpenThePlacesScreen() throws {
        let notAllowed = photos(0, withText: 0, noText: 0, unreadable: 0, attempted: false)
        let row = try XCTUnwrap(ScanDetails(photos: notAllowed).notCheckedRows.first)
        XCTAssertEqual(row.title, try XCTUnwrap(notAllowed.caveat))
        XCTAssertEqual(row.opens, .places)
    }

    func testEveryGapHasARowThatSaysWhatHappened() {
        let details = ScanDetails(
            filesNotRead: 1, filesNotListed: 4,
            placesNotScanned: [.init(name: "Downloads", reason: "Access lost. Tap Allow again on Home to scan it."),
                               .init(name: "Taxes", reason: "Folder missing. Tap Allow again on Home to scan it.")],
            stopped: true)
        let rows = details.notCheckedRows

        XCTAssertEqual(rows.map(\.id), ["stopped", "notRead", "notListed", "place-0", "place-1"])
        XCTAssertEqual(rows[0].title,
                       "You stopped this scan before it finished, so not everything was checked.")
        XCTAssertEqual(rows[1].title, "1 file could not be read. Tap to see which.")
        XCTAssertEqual(rows[1].opens, .filesLeftOut, "the list that names the files that could not be read")
        XCTAssertEqual(rows[2].title,
                       "4 files not scanned, because a folder is too large to list in full.")
        XCTAssertEqual(rows[3].title, "Downloads was not scanned")
        XCTAssertEqual(rows[3].detail, "Access lost. Tap Allow again on Home to scan it.")
        XCTAssertEqual(rows[4].title, "Taxes was not scanned")
        for row in rows { XCTAssertFalse(row.title.isEmpty, row.id) }
    }

    func testACutShortListingIsSaidOnce() {
        XCTAssertEqual(ScanDetails(listingCutShort: true).notCheckedRows.map(\.title),
                       ["The folder listing was cut short, so these results are partial."])
        XCTAssertEqual(ScanDetails(filesNotListed: 3, listingCutShort: true).notCheckedRows.map(\.id),
                       ["notListed"])
    }

    /// A scan that missed nothing has no "Not checked" section. Files left out for
    /// their type are not a failure: they are under "What was scanned".
    func testNothingIsListedWhenNothingWasMissed() {
        let all = photos(200, withText: 12, noText: 188, unreadable: 0)
        let details = ScanDetails(files: 1423, places: ["Downloads"], filesLeftOut: 340, photos: all)
        XCTAssertEqual(details.notCheckedRows, [])
        XCTAssertNil(details.homeGapLine, "left-out files do not turn Home's row amber")
    }

    // MARK: - Photo locations

    /// The line Home carried is the row, and it opens the pictures.
    func testTheLocationRowIsTheLineHomeCarried() throws {
        let outcome = photos(located: 143)
        let row = try XCTUnwrap(ScanDetails(photos: outcome).locationRows().first)
        XCTAssertEqual(row.title, "143 of 163 photos store where they were taken. Tap to see which.")
        XCTAssertEqual(row.title, try XCTUnwrap(outcome.locationLine))
        XCTAssertEqual(row.opens, .photosWithLocation)
    }

    func testThereIsNoLocationSectionWhenNoPhotoStoresOne() {
        XCTAssertEqual(ScanDetails(photos: photos()).locationRows(), [])
        XCTAssertEqual(ScanDetails().locationRows(), [])
        XCTAssertNil(ScanDetails(photos: photos()).locationFootnote(locationServicesOn: true),
                     "there is no section, so there is nothing to explain under it")
    }

    // MARK: - Scanned with

    /// The settings the scan ran with, by the names Settings gives them.
    func testScannedWithNamesEachSettingAsSettingsDoes() {
        let details = ScanDetails(scannedWith: options(), detectorCount: 12)
        XCTAssertEqual(details.settingsRows.map(\.title),
                       ["Report", "Detectors", "Include subfolders", "Include hidden files",
                        "Photos to scan"])
        XCTAssertEqual(details.settingsRows.map(\.value),
                       ["High risk only", "All on", "On", "Off", "200 most recent"])
    }

    func testDetectorsAndThePhotoLimitAreWrittenAsSettingsWritesThem() {
        let some = ScanOptions(recursive: true, includeHidden: false, checks: ["EMAIL", "SSN", "PHONE"],
                               allDetectorsDisabled: false, sensitivity: .balanced)
        XCTAssertEqual(ScanSettingsText.detectors(some, of: 12), "3 of 12 on")
        XCTAssertEqual(ScanSettingsText.detectors(some, of: 0), "3 on",
                       "the engine's list did not load, so there is no total to give")
        XCTAssertEqual(ScanSettingsText.detectors(options(allOff: true).scan, of: 12), "All off")
        XCTAssertEqual(ScanSettingsText.detectors(options().scan, of: 12), "All on")

        XCTAssertEqual(ScanSettingsText.photoLimit(100, allPhotosLimit: -1), "100 most recent")
        XCTAssertEqual(ScanSettingsText.photoLimit(1000, allPhotosLimit: -1), "1,000 most recent")
        XCTAssertEqual(ScanSettingsText.photoLimit(-1, allPhotosLimit: -1), "All photos")
    }

    func testThereAreNoSettingsRowsBeforeAScanFinished() {
        XCTAssertEqual(ScanDetails(settingsNow: options()).settingsRows, [])
        XCTAssertNil(ScanDetails(settingsNow: options()).settingsChangeNote)
        XCTAssertFalse(ScanDetails(settingsNow: options()).settingsChanged)
    }

    /// One changed setting is named with both values: what the results on screen were
    /// scanned with, and what a new scan would use. It says who changed it, because
    /// "Report is now set to Everything" read as if the app had.
    func testOneChangedSettingIsNamedWithBothValues() {
        let details = ScanDetails(scannedWith: options(.highOnly), settingsNow: options(.everything),
                                  detectorCount: 12)
        XCTAssertTrue(details.settingsChanged)
        XCTAssertEqual(details.settingsChangeNote,
                       "You changed Report from High risk only to Everything after this scan. "
                       + "Scan again to apply it.")
    }

    func testEachSettingCanBeTheOneThatChanged() {
        let before = options()
        let cases: [(DeviceScanOptions, String)] = [
            (options(checks: ["EMAIL", "SSN"]), "You changed Detectors from All on to 2 of 12 on"),
            (options(recursive: false), "You changed Include subfolders from On to Off"),
            (options(hidden: true), "You changed Include hidden files from Off to On"),
            (options(photoLimit: -1), "You changed Photos to scan from 200 most recent to All photos"),
        ]
        for (now, opening) in cases {
            let note = ScanSettingsText.changeNote(scannedWith: before, now: now,
                                                   detectorCount: 12, allPhotosLimit: -1)
            XCTAssertEqual(note, "\(opening) after this scan. Scan again to apply it.")
        }
    }

    func testSeveralChangedSettingsAreNamedTogether() {
        let details = ScanDetails(scannedWith: options(),
                                  settingsNow: options(.balanced, hidden: true, photoLimit: 500),
                                  detectorCount: 12)
        XCTAssertEqual(details.settingsChangeNote,
                       "You changed Report, Include hidden files and Photos to scan after this scan. "
                       + "Scan again to apply them.")
    }

    /// Two different sets of detectors can have the same count. The settings changed
    /// all the same, and the note does not claim two values that read alike.
    func testADifferentSetOfDetectorsWithTheSameCountIsStillAChange() {
        let details = ScanDetails(scannedWith: options(checks: ["EMAIL", "SSN"]),
                                  settingsNow: options(checks: ["EMAIL", "PHONE"]),
                                  detectorCount: 12)
        XCTAssertTrue(details.settingsChanged)
        XCTAssertEqual(details.settingsChangeNote,
                       "You changed Detectors after this scan. Scan again to apply it.")
    }

    func testThereIsNoNoteWhileTheSettingsAreTheOnesTheScanRanWith() {
        let details = ScanDetails(scannedWith: options(), settingsNow: options(), detectorCount: 12)
        XCTAssertFalse(details.settingsChanged)
        XCTAssertNil(details.settingsChangeNote)
        XCTAssertNil(details.homeGapLine)
    }

    /// Home's row and the note under the settings agree on whether anything changed.
    func testHomesRowAndTheNoteAgreeOnWhetherTheSettingsChanged() {
        let changes: [DeviceScanOptions] = [
            options(.everything), options(checks: ["EMAIL"]), options(allOff: true),
            options(recursive: false), options(hidden: true), options(photoLimit: 1000),
        ]
        for now in changes {
            let details = ScanDetails(scannedWith: options(), settingsNow: now, detectorCount: 12)
            XCTAssertTrue(details.settingsChanged)
            XCTAssertNotNil(details.settingsChangeNote)
            XCTAssertEqual(details.homeGapLine, "Settings changed")
        }
    }
}
