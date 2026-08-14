// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// UI test that reproduces the "can't tap a row to see more" bug: with a demo
/// folder loaded and scanned, tapping a document row must push its detail view.
final class NavigationUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTappingDocumentRowOpensDetail() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedDemo", "-autoScan", "-noAutoDashboard"]
        app.launch()

        // The folder header should appear once the demo folder loads.
        XCTAssertTrue(app.staticTexts["DemoDocs"].waitForExistence(timeout: 10),
                      "demo folder did not load")

        // Find the contacts.csv row and tap it.
        let row = app.buttons["contacts.csv"].firstMatch
        let cell = app.staticTexts["contacts.csv"].firstMatch
        let target = row.exists ? row : cell
        XCTAssertTrue(target.waitForExistence(timeout: 10), "contacts.csv row not found")
        target.tap()

        // The detail screen shows a "findings" header — assert we navigated.
        let navigated = app.staticTexts["2 findings"].waitForExistence(timeout: 5)
            || app.navigationBars["contacts.csv"].waitForExistence(timeout: 5)
        XCTAssertTrue(navigated, "tapping the row did not open the detail view")
    }
}
