// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Home's card after a device scan and the scan details screen behind its row, through
/// the real UI.
///
/// No other UI test reaches this state: a device scan needs a photo library and folders
/// with files in them, and a simulator in CI has neither. `-seedDeviceScan` shows Home
/// as a finished scan leaves it, with made-up results that fill every section
/// (`DeviceScanCoordinator.seedFinishedScan`). What each line says is pinned by
/// ScanDetailsTests; this proves the row is on Home, that it opens the screen, that the
/// screen has its four sections, and that a row opens its list.
///
/// `-reportEverything` is here for the changed-setting note: the seeded scan "ran" at
/// High risk only, so with Everything as the setting the screen must name the change.
///
/// The photo locations row is checked and NOT tapped. Its list asks the photo library
/// for the pictures, and on a simulator that was never asked about Photos the first
/// request puts the system's permission alert over the app.
///
/// Set FERRET_SCREENSHOT_DIR to get a PNG of each step, also attached to the test
/// (`TEST_RUNNER_FERRET_SCREENSHOT_DIR=/tmp/shots xcodebuild test …`; xcodebuild strips
/// the prefix and hands the variable to the runner). That is how to look at these
/// screens with sample data, without a device that has photos and files on it. Off
/// unless asked for: on the hosted CI runner the simulator did not answer a screenshot
/// request in time, and XCTest records that as a failure of the test (run 47847863823).
final class ScanDetailsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTheRowOnHomeOpensTheDetailsOfTheScan() {
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-seedDeviceScan", "-reportEverything"]
        app.launch()

        // Home: Review, the counts, and ONE row for everything else the scan has to say.
        XCTAssertTrue(app.buttons["ReviewFindings"].waitForExistence(timeout: 30),
                      "Home did not show the finished device scan")
        XCTAssertTrue(says("3 high-risk files", in: app),
                      "the counts under Review should lead with the files that need a look")
        let homeRow = app.buttons["ScanDetails"]
        XCTAssertTrue(homeRow.waitForExistence(timeout: 5), "no Scan details row under Review")
        // A partial scan must not read as a complete one without a tap, so the row
        // itself counts what was not checked and says the settings changed since.
        for words in ["2 files and 37 photos not checked", "settings changed",
                      "143 photos store a location"] {
            XCTAssertTrue(says(words, in: app),
                          "Home's row should say \"\(words)\", it says: \(homeRow.label)")
        }
        shot(app, "1-home-after-device-scan")

        XCTAssertTrue(homeRow.waitForHittable(timeout: 5), "the Scan details row cannot be tapped")
        homeRow.tap()
        XCTAssertTrue(app.navigationBars["Scan Details"].waitForExistence(timeout: 10),
                      "the row did not open the scan details screen")

        // What was scanned.
        XCTAssertTrue(row("files", in: app).waitForExistence(timeout: 10),
                      "no Files row. \(rowsOnScreen(app))")
        XCTAssertTrue(says("1423 in 3 places", in: app),
                      "Files should count the files and the places they were in")
        XCTAssertTrue(row("photos", in: app).exists, "no Photos row. \(rowsOnScreen(app))")
        XCTAssertTrue(says("163 of 200 checked", in: app),
                      "Photos should say how many of the photos were looked at")

        // Not checked: the row with a list behind it opens that list, and it closes.
        let gaps = app.buttons["ScanDetailsRow-notFullyExamined"]
        scroll(app, until: gaps)
        XCTAssertTrue(gaps.waitForHittable(timeout: 5),
                      "no row for the files not fully examined. \(rowsOnScreen(app))")
        shot(app, "2-scan-details")
        gaps.tap()
        let list = app.navigationBars["Not Fully Examined"]
        XCTAssertTrue(list.waitForExistence(timeout: 10),
                      "the row did not open the list of files not fully examined")
        for name in ["scan-0042.pdf", "export.docx"] {
            XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 5),
                          "\(name) is missing from the list of files not fully examined")
        }
        shot(app, "3-not-fully-examined")
        list.buttons["Done"].tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 10), "Done did not close the list")

        // Photo locations: there, and left alone (see the note on this class).
        let locations = app.buttons["ScanDetailsRow-locations"]
        scroll(app, until: locations)
        XCTAssertTrue(locations.exists,
                      "no row for the photos that store a location. \(rowsOnScreen(app))")

        // Scanned with: the settings the scan ran with, the one that changed since by
        // name with both values, and Scan again right under it.
        let scanAgain = app.buttons["ScanDetailsScanAgain"]
        scroll(app, until: scanAgain)
        XCTAssertTrue(scanAgain.waitForExistence(timeout: 5),
                      "no Scan again under the changed setting. \(rowsOnScreen(app))")
        XCTAssertTrue(row("report", in: app).exists,
                      "no Report row under Scanned with. \(rowsOnScreen(app))")
        XCTAssertTrue(says("You changed Report from High risk only to Everything after this scan.",
                           in: app),
                      "the screen does not say which setting changed. \(rowsOnScreen(app))")
        shot(app, "4-scan-details-scanned-with")
    }

    // MARK: - Helpers

    /// A row of the details screen by its identifier, whatever kind of element it is: a
    /// row that opens a list is a button, one that is only read is its texts combined.
    private func row(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "ScanDetailsRow-\(id)").firstMatch
    }

    /// Whether the screen shows these words. Asked of any element, because the words of
    /// a row can be one element or several, depending on how the row is combined.
    private func says(_ words: String, in app: XCUIApplication) -> Bool {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.exists
    }

    /// Scrolls down until `element` is on screen. A List builds its rows as they come
    /// into view, so a row further down does not exist until it is scrolled to. Slow
    /// swipes, so a row cannot be thrown past the top before it is seen.
    private func scroll(_ app: XCUIApplication, until element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) {
            app.swipeUp(velocity: .slow)
        }
    }

    /// The identifiers of the rows on screen, for a failure message: which rows the
    /// screen did draw says more than "not found".
    private func rowsOnScreen(_ app: XCUIApplication) -> String {
        let ids = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "ScanDetails"))
            .allElementsBoundByIndex.map(\.identifier)
        return "Rows on screen: \(Array(Set(ids)).sorted())"
    }

    /// With FERRET_SCREENSHOT_DIR set: writes the screen there as a PNG and attaches it
    /// to the test. Without it, nothing (see the note on this class). A short wait
    /// first, so a push or a sheet has finished moving.
    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["FERRET_SCREENSHOT_DIR"],
              !directory.isEmpty else { return }
        Thread.sleep(forTimeInterval: 1)
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }
}
