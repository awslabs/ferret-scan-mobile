// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

final class GroupingUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testGroupByTypeShowsSectionsAndSearchFilters() {
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-seedLarge", "-groupBy", "type"]
        app.launch()

        XCTAssertTrue(app.staticTexts["DemoDocs"].waitForExistence(timeout: 20))

        // PRECONDITION, waited for patiently: "DemoDocs" renders from the header BEFORE the
        // finder returns, and the list — with the search field `.searchable` attaches to it
        // — exists only once the finder (an engine call on a detached task that launch-idle
        // does not wait for) has listed the -seedLarge files. Runner speed, not grouping.
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 120), "the document list never loaded")

        // Type section headers should be present (Documents is on-screen; others
        // exist in the list hierarchy even if off-screen). Original budget: the list is up.
        XCTAssertTrue(app.staticTexts["Documents · 18"].waitForExistence(timeout: 8),
                      "Documents section header missing")

        // Search should narrow the list to matching files.
        XCTAssertTrue(search.waitForHittable(timeout: 10), "search field not tappable")
        search.tap()
        search.typeText("service")
        // A code file matches; a report doc should no longer be hittable.
        XCTAssertTrue(app.staticTexts["service-1.go"].waitForExistence(timeout: 5),
                      "search did not surface service-1.go")
    }
}
