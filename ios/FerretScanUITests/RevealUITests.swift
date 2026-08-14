// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Reproduces the "tapping the eye pops me back to the list" bug: toggling
/// Reveal on the detail screen must keep us on that screen and show the value.
final class RevealUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testRevealStaysOnDetailAndShowsValue() {
        let app = XCUIApplication()
        // Manual navigation flow (matches how a user reaches the screen): seed +
        // auto-scan, then TAP the row rather than using -openFile.
        app.launchArguments = ["-seedDemo", "-autoScan", "-noAutoDashboard"]
        app.launch()

        XCTAssertTrue(app.staticTexts["DemoDocs"].waitForExistence(timeout: 20), "folder did not load")

        // Tap the contacts.csv row to push its detail view.
        let row = app.buttons["contacts.csv"].firstMatch
        let cell = app.staticTexts["contacts.csv"].firstMatch
        let target = row.exists ? row : cell
        XCTAssertTrue(target.waitForExistence(timeout: 10), "contacts.csv row not found")
        target.tap()

        XCTAssertTrue(app.navigationBars["contacts.csv"].waitForExistence(timeout: 5),
                      "detail screen did not open")

        // Expand the first finding so the value field is visible.
        let firstFinding = app.staticTexts["Business Contact"].firstMatch
        if firstFinding.waitForExistence(timeout: 5) { firstFinding.tap() }

        // Tap the Reveal (eye) toggle.
        let reveal = app.buttons["Reveal"].firstMatch
        XCTAssertTrue(reveal.waitForExistence(timeout: 5), "Reveal toggle not found")
        reveal.tap()

        // Assert we're STILL on the detail (the earlier bug popped back).
        XCTAssertTrue(app.navigationBars["contacts.csv"].waitForExistence(timeout: 3),
                      "tapping Reveal popped back to the file list")

        // The raw value should appear in place. Reveal triggers an on-demand
        // re-scan (materialize + scan) — the documented slow path, done on demand
        // because raw values are deliberately never cached. Under full-suite
        // simulator contention (this test runs after several others) that re-scan
        // can be starved of CPU, so the wait is sized to the operation, not the UI.
        let revealed = app.staticTexts["jordan@example.com"]
        XCTAssertTrue(revealed.waitForExistence(timeout: 90),
                      "revealed value did not appear on the detail screen")
    }
}
