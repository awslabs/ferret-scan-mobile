// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

final class AllFindingsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testAllFindingsRegroupsAndDrillsIn() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedLarge", "-autoScan", "-openAllFindings", "-noAutoDashboard"]
        app.launch()

        // Default grouping is by confidence.
        XCTAssertTrue(app.staticTexts["High · 5"].waitForExistence(timeout: 15),
                      "All Findings did not open grouped by confidence")

        // Regroup by Data type via the Organize menu.
        app.buttons["Organize"].firstMatch.tap()
        app.buttons["Data type"].firstMatch.tap()
        // A data-type section header should now appear (Phone Number · 5).
        XCTAssertTrue(app.staticTexts["Phone Number · 5"].waitForExistence(timeout: 6),
                      "regrouping by data type did not update sections")

        // Tapping a finding now EXPANDS it in place (no drill-in to a look-alike
        // per-file screen). Assert we STAY on All Findings and the expanded detail
        // appears — the "Reveal value" affordance and the "Line" label are shown
        // only in the expanded row.
        app.staticTexts["Phone Number"].firstMatch.tap()
        let revealAffordance = app.buttons["Reveal value"].firstMatch
        let lineLabel = app.staticTexts["Line"].firstMatch
        XCTAssertTrue(revealAffordance.waitForExistence(timeout: 5) || lineLabel.waitForExistence(timeout: 5),
                      "tapping a finding did not expand it in place")
        XCTAssertTrue(app.navigationBars["All Findings"].exists,
                      "expanding a finding must stay on All Findings (no drill-in)")
    }

    func testSearchNarrowsFindings() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedLarge", "-autoScan", "-openAllFindings", "-noAutoDashboard"]
        app.launch()
        XCTAssertTrue(app.staticTexts["High · 5"].waitForExistence(timeout: 15))

        // Target the All Findings search field specifically (there is another
        // one behind the sheet on the document list).
        let search = app.searchFields["Search findings or files"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("secrets.json")
        // Only the AWS key findings from secrets.json should remain.
        XCTAssertTrue(app.staticTexts["Aws Access Key"].firstMatch.waitForExistence(timeout: 6),
                      "search by file name did not surface secrets.json findings")
    }
}
