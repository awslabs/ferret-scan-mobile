// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Reproduces the "tapping the eye pops me back to the list" bug: toggling
/// Reveal on the detail screen must keep us on that screen and show the value.
final class RevealUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testRevealStaysOnDetailAndShowsValue() {
        let app = Self.makeAppUnderTest()
        // Manual navigation flow (matches how a user reaches the screen): seed +
        // auto-scan, then TAP the row rather than using -openFile.
        app.launchArguments = ["-seedDemo", "-autoScan", "-noAutoDashboard"]
        app.launch()

        XCTAssertTrue(app.staticTexts["DemoDocs"].waitForExistence(timeout: 20), "folder did not load")
        // PRECONDITION, waited for patiently: the seeded scan runs in detached tasks
        // XCUITest's launch-idle does not wait for, and on a starved CI runner one file
        // has taken ~30s. "Rescan" (ResultsSummaryBar) renders only once the scan has
        // FINISHED (!isDetecting && hasScanned); until then the row can open
        // NotYetScannedView — same nav title, no Reveal — and each completed file
        // reassigns findingsByPath wholesale, overwriting a reveal that already landed.
        XCTAssertTrue(app.buttons["Rescan"].waitForExistence(timeout: 180),
                      "the seeded scan never finished")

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

        // Reveal, RE-TAPPING on a miss via the shared helper. Reveal triggers an
        // on-demand re-scan (materialize + scan) — raw values are deliberately never
        // cached — and FileFindingsView.failsafeUnstick drops the reveal flag if that
        // re-scan hasn't landed within 8s. So on a starved runner a single tap can finish
        // into a MASKED row, and no amount of waiting on that one tap sees the value; the
        // old 90s wait was sized to an operation the app itself abandons at 8s.
        XCTAssertTrue(app.buttons["Reveal"].waitForExistence(timeout: 5), "Reveal toggle not found")
        XCTAssertTrue(revealAll(in: app, expecting: "jordan@example.com"),
                      "revealed value did not appear on the detail screen")

        // Assert we're STILL on the detail AFTER the value landed — the earlier bug popped
        // back when the reveal's result ARRIVED, which a check right after the tap cannot see.
        XCTAssertTrue(app.navigationBars["contacts.csv"].exists,
                      "revealing the value popped back to the file list")
    }
}
