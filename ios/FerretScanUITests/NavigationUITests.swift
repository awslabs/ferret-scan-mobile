// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// UI test that reproduces the "can't tap a row to see more" bug: with a demo
/// folder loaded and scanned, tapping a document row must push its detail view.
final class NavigationUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTappingDocumentRowOpensDetail() {
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-seedDemo", "-autoScan", "-noAutoDashboard"]
        app.launch()

        // The folder header should appear once the demo folder loads.
        XCTAssertTrue(app.staticTexts["DemoDocs"].waitForExistence(timeout: 10),
                      "demo folder did not load")

        // PRECONDITION, waited for patiently: the seeded scan runs in detached tasks
        // XCUITest's launch-idle does not wait for, and on a starved CI runner one file
        // has taken ~30s. "Rescan" (ResultsSummaryBar) renders only once the scan has
        // FINISHED (!isDetecting && hasScanned); until then the row can open
        // NotYetScannedView — same nav title, no findings — and the list reshapes under
        // the tap as results land.
        XCTAssertTrue(app.buttons["Rescan"].waitForExistence(timeout: 180),
                      "the seeded scan never finished")

        // Find the contacts.csv row and tap it.
        let row = app.buttons["contacts.csv"].firstMatch
        let cell = app.staticTexts["contacts.csv"].firstMatch
        let target = row.exists ? row : cell
        XCTAssertTrue(target.waitForExistence(timeout: 10), "contacts.csv row not found")
        XCTAssertTrue(target.waitForHittable(timeout: 10), "contacts.csv row not tappable")
        target.tap()

        // Assert we navigated, by the ONE signal only the detail has: its nav bar. The old
        // alternative, a "2 findings" text, was satisfiable WITHOUT navigating — the root
        // list's risk banner renders the same pluralized total — so an inert row could pass.
        XCTAssertTrue(app.navigationBars["contacts.csv"].waitForExistence(timeout: 10),
                      "tapping the row did not open the detail view")
    }
}
