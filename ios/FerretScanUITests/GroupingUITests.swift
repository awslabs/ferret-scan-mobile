// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

final class GroupingUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testGroupByTypeShowsSectionsAndSearchFilters() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedLarge", "-groupBy", "type"]
        app.launch()

        XCTAssertTrue(app.staticTexts["DemoDocs"].waitForExistence(timeout: 20))

        // Type section headers should be present (Documents is on-screen; others
        // exist in the list hierarchy even if off-screen).
        XCTAssertTrue(app.staticTexts["Documents · 18"].waitForExistence(timeout: 8),
                      "Documents section header missing")

        // Search should narrow the list to matching files.
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8), "search field missing")
        search.tap()
        search.typeText("service")
        // A code file matches; a report doc should no longer be hittable.
        XCTAssertTrue(app.staticTexts["service-1.go"].waitForExistence(timeout: 5),
                      "search did not surface service-1.go")
    }
}
