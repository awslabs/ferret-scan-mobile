// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// The places screens (issue #78, part 2), through the real UI.
///
/// Every UI suite launches with the first-launch screen suppressed
/// (`LaunchOptions.suppressPlacesSetup`), so the other tests keep landing where they
/// expect; `-showPlacesSetup` is how this suite reaches it. Allow itself is not driven
/// here: it opens the system Files screen, which runs out of process, and the Photos
/// question is a system alert. What each button does is pinned by PlacesFlowTests; these
/// prove the screens offer them and that the way out works.
final class PlacesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private let title = "Where should Ferret Scan look?"

    func testFirstLaunchAsksWhereToLookAndSkipForNowLeavesIt() {
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-showPlacesSetup"]
        app.launch()

        let heading = app.staticTexts[title]
        XCTAssertTrue(heading.waitForExistence(timeout: 20), "the first-launch places screen did not appear")

        // Each offered folder place has a row with its one button (a fresh simulator has
        // allowed nothing, so each says Allow), plus another folder and the walk.
        for id in ["PlaceAction-downloads", "PlaceAction-iCloudDrive", "PlaceAction-onMyDevice"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5),
                          "no Allow on \(id). Buttons: "
                          + "\(app.buttons.allElementsBoundByIndex.map(\.identifier).prefix(16))")
            XCTAssertEqual(app.buttons[id].label, "Allow")
        }
        XCTAssertTrue(app.buttons["AddFolder"].exists, "no way to choose another folder")
        XCTAssertTrue(app.buttons["AllowEverything"].exists, "Allow everything is not offered")

        let skip = app.buttons["PlacesSetupDismiss"]
        XCTAssertTrue(skip.waitForHittable(timeout: 10), "no way out of the screen")
        XCTAssertEqual(skip.label, "Skip for now", "nothing is allowed yet, so the way out is a skip")
        skip.tap()

        XCTAssertTrue(heading.waitForNonExistence(timeout: 10), "Skip for now did not close the screen")
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForHittable(timeout: 10),
                      "closing the screen did not land on the tabs")
    }

    func testHomeReOffersThePlacesScreenWhileNothingIsAllowed() {
        let app = Self.makeAppUnderTest()
        app.launch()

        // A plain UI-test launch must not open on the first-launch screen: every other
        // suite depends on landing on the tabs.
        let manage = app.buttons["ManagePlaces"]
        XCTAssertTrue(manage.waitForExistence(timeout: 20), "Home has no Places card")
        XCTAssertFalse(app.staticTexts[title].exists, "the first-launch screen covered a UI-test launch")

        XCTAssertTrue(manage.waitForHittable(timeout: 10), "the Places card's button is not tappable")
        manage.tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10),
                      "the Places card did not open the places screen")
        XCTAssertTrue(app.buttons["PlaceAction-downloads"].waitForExistence(timeout: 5),
                      "the places screen has no Downloads row")
    }
}
