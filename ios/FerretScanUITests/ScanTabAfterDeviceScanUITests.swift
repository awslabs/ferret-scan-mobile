// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// The Scan tab showing a device scan's results, through the real UI.
///
/// `-seedDeviceScan` shows Home as a finished device scan leaves it, with made-up
/// results scanned at High risk only (`DeviceScanCoordinator.seedFinishedScan`), and
/// `-reportEverything` sets Report to Everything. So the settings differ from the ones
/// the results were scanned with, which is the state these checks need. The line under
/// the verdict must describe the scan and not the settings, the tab must name the
/// setting that changed, and its button must scan the device again and not the files
/// alone.
///
/// What the results keep is pinned by ScannedWithTests, and the words of the line by
/// DetectionOptionsTests. This proves the Scan tab shows them, and that its button
/// reaches Home and starts the device scan there.
///
/// No screenshots are taken (see ScanDetailsUITests).
final class ScanTabAfterDeviceScanUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTheScanTabDescribesTheDeviceScanAndScansItAgainOnHome() {
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-seedDeviceScan", "-reportEverything"]
        app.launch()

        let sampleCounts = app.staticTexts["DeviceScanSummary"]
        XCTAssertTrue(sampleCounts.waitForExistence(timeout: 30),
                      "Home did not show the finished device scan")
        XCTAssertTrue(sampleCounts.label.contains("3 high-risk files"),
                      "Home should show the sample scan's counts, it says: \(sampleCounts.label)")

        // To the Scan tab by its tab, so no dashboard opens over the results.
        let scanTab = app.tabBars.buttons["Scan"]
        XCTAssertTrue(scanTab.waitForHittable(timeout: 10), "no Scan tab")
        scanTab.tap()

        // The button that scans again is there once the results are on screen. For a
        // device scan's results it has Home's words, and Rescan, which reads the files
        // alone, is not offered.
        let again = app.buttons["Scan again"]
        XCTAssertTrue(again.waitForHittable(timeout: 20),
                      "no Scan again in the results bar of a device scan's results")
        XCTAssertFalse(app.buttons["Rescan"].exists,
                       "Rescan reads the files alone and should not be offered for a device scan")

        // The line under the verdict is about the scan, which ran at High risk only.
        // With Report at Everything the settings have no line to write, and the line
        // used to follow the settings.
        XCTAssertTrue(says("Scanned with high-risk findings only", in: app),
                      "the Scan tab does not say what these results were scanned with")
        // The setting that changed since, by name with both values, in the sentence the
        // scan details screen uses.
        XCTAssertTrue(says("You changed Report from High risk only to Everything after this scan.",
                           in: app),
                      "the Scan tab does not say which setting changed since the scan")

        again.tap()

        // Home, where the device scan runs: its progress and its Stop are on Home's
        // card. It starts by letting go of the results on screen, so the sample counts
        // go away. A simulator has nothing to scan, which leaves the Scan My Device
        // button; with files to scan it would leave Review over other counts.
        let home = app.tabBars.buttons["Home"]
        XCTAssertTrue(home.waitForExistence(timeout: 10), "no Home tab")
        let sampleReplaced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !(sampleCounts.exists && sampleCounts.label.contains("3 high-risk files"))
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [sampleReplaced], timeout: 90), .completed,
                       "Scan again did not start the device scan: the sample results are still on Home")
        XCTAssertTrue(home.isSelected, "Scan again did not go to Home, where the device scan runs")
        XCTAssertTrue(app.buttons["ScanMyDevice"].waitForExistence(timeout: 90)
                        || app.buttons["ReviewFindings"].exists,
                      "the device scan did not come to an end on Home")
    }

    // MARK: - Helpers

    /// Whether the screen shows these words. Asked of any element, because the lines of
    /// the risk banner can be one element or several, depending on how it is combined.
    private func says(_ words: String, in app: XCUIApplication) -> Bool {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.exists
    }
}
