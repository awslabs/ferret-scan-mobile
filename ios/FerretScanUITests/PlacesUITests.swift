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
///
/// `-icloudAvailable <0|1>` pins what the device claims about iCloud, so both lists are
/// testable on any machine regardless of its real sign-in state.
final class PlacesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private let title = "Where should Ferret Scan look?"

    func testFirstLaunchOffersOnlyPlacesThisDeviceCanHave() {
        // Signed OUT of iCloud: the common case for a fresh device. iCloud Drive cannot
        // exist, so its row must not be offered — tapping its Allow would open the Files
        // screen somewhere else entirely, with Open enabled on the wrong folder.
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-showPlacesSetup", "-icloudAvailable", "0"]
        app.launch()

        let heading = app.staticTexts[title]
        XCTAssertTrue(heading.waitForExistence(timeout: 20), "the first-launch places screen did not appear")

        for id in ["PlaceAction-downloads", "PlaceAction-onMyDevice"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5),
                          "no Allow on \(id). Buttons: "
                          + "\(app.buttons.allElementsBoundByIndex.map(\.identifier).prefix(16))")
            XCTAssertEqual(app.buttons[id].label, "Allow")
        }
        XCTAssertFalse(app.staticTexts["iCloud Drive"].exists,
                       "iCloud Drive offered on a device with no iCloud account")
        // The app's own folder needs no Allow, so the setup screen does not ask about
        // it; Settings lists it (see testSettingsListsThePlacesIncludingTheAppsOwnFolder).
        XCTAssertFalse(app.staticTexts["Ferret Scan's folder"].exists,
                       "the setup screen should ask only about places that need an answer")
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

    func testICloudDriveIsOfferedOnceICloudIsAvailable() {
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-showPlacesSetup", "-icloudAvailable", "1"]
        app.launch()

        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 20),
                      "the first-launch places screen did not appear")
        XCTAssertTrue(app.buttons["PlaceAction-iCloudDrive"].waitForExistence(timeout: 5),
                      "iCloud Drive missing although iCloud is available")
        XCTAssertEqual(app.buttons["PlaceAction-iCloudDrive"].label, "Allow")
    }

    /// The Debug build this suite runs shares the app's own folder with the user
    /// (`UIFileSharingEnabled`, ios/project.yml), so the folder is a place here. No hook:
    /// this is the build's own answer, read from its Info.plist.
    func testSettingsListsThePlacesIncludingTheAppsOwnFolder() {
        // Home no longer carries the "Scanning N places" card; Settings owns the list.
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-icloudAvailable", "0"]
        app.launch()

        XCTAssertTrue(app.tabBars.buttons["Home"].waitForHittable(timeout: 20), "no tab bar")
        XCTAssertFalse(app.buttons["ManagePlaces"].exists,
                       "the places card should live in Settings now, not on Home")

        app.buttons["Settings"].firstMatch.tap()
        let header = app.staticTexts["PlacesCardTitle"]
        XCTAssertTrue(header.waitForExistence(timeout: 10), "Settings has no places section")
        // The app's own folder is covered without asking, so it alone makes the count.
        XCTAssertTrue(header.label.localizedCaseInsensitiveContains("scanning"),
                      "with the app's own folder auto-covered the header should count it, "
                      + "got: \(header.label)")
        // The row sits at the end of the places section; a Form renders rows lazily, so
        // scroll until it exists rather than asserting from the top.
        let own = app.staticTexts["Ferret Scan's folder"]
        for _ in 0..<4 where !own.exists { app.swipeUp() }
        XCTAssertTrue(own.waitForExistence(timeout: 5),
                      "Settings should list the auto-covered app folder")
        XCTAssertFalse(app.staticTexts["iCloud Drive"].exists,
                       "iCloud Drive listed in Settings on a device with no iCloud account")
    }

    /// A released build does not share that folder: it is not in the Files app and its
    /// user can put no file in it, so the list has no row for it. `-appFolderShared 0`
    /// gives this Debug build the released build's answer.
    func testSettingsHasNoRowForTheAppsOwnFolderInABuildThatDoesNotShareIt() {
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-icloudAvailable", "0", "-appFolderShared", "0"]
        app.launch()

        XCTAssertTrue(app.tabBars.buttons["Home"].waitForHittable(timeout: 20), "no tab bar")
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["PlacesCardTitle"].waitForExistence(timeout: 10),
                      "Settings has no places section")

        // The row would sit between the last offered place and "Another folder…". A Form
        // renders rows lazily, so scroll until both of those exist, then look between.
        let last = app.buttons["PlaceAction-downloads"]
        let another = app.buttons["AddFolder"]
        for _ in 0..<4 where !(last.exists && another.exists) { app.swipeUp() }
        XCTAssertTrue(last.exists, "nothing is allowed, so nothing holds Downloads: it keeps its row")
        XCTAssertEqual(last.label, "Allow")
        XCTAssertTrue(another.exists, "no way to choose another folder")
        XCTAssertFalse(app.staticTexts["Ferret Scan's folder"].exists,
                       "a folder this build does not share is not a place")
    }
}
