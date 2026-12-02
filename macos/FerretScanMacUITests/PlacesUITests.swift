// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Settings ▸ Places and the main window's way into it (issue #78).
///
/// NEVER CLICK DOWNLOADS' "Allow" HERE. Under the Downloads entitlement that click reads
/// ~/Downloads, which makes macOS show its own Files and Folders question; on a CI runner
/// nobody answers it and the suite hangs. These tests only look: the rows exist, each with
/// its status, and "Manage places…" lands on the Places tab. The rules behind each row's
/// button are pinned without a window in FerretScanMacTests/MacPlacesTests.swift.
///
/// Every test closes the Settings window it opened, so a later test never meets a second
/// window it did not ask for (the photo chooser test counts windows).
final class PlacesUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private let offeredPlaces = ["downloads", "desktop", "documents", "iCloudDrive"]

    /// The Settings window's Places tab. SwiftUI renders Settings tabs as toolbar items,
    /// which the accessibility tree has reported as plain buttons or as toolbar buttons
    /// across macOS releases, so accept either.
    private func placesTab(in app: XCUIApplication, timeout: TimeInterval) -> XCUIElement? {
        let candidates = [app.toolbars.buttons["Places"].firstMatch,
                          app.buttons["Places"].firstMatch,
                          app.radioButtons["Places"].firstMatch]
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let found = candidates.first(where: { $0.exists }) { return found }
            usleep(250_000)
        } while Date() < deadline
        return nil
    }

    /// Close the Settings window this test opened.
    private func closeSettings(_ app: XCUIApplication) {
        app.typeKey("w", modifierFlags: .command)
    }

    func testSettingsHasAPlacesTabWithEveryOfferedPlace() {
        let app = Self.makeAppUnderTest()
        // Pin iCloud as available: a signed-out machine otherwise (correctly) drops the
        // iCloud Drive row, and this test asserts the full offered list.
        app.launchArguments = ["-icloudAvailable", "1"]
        app.launch()
        app.activate()

        // ⌘, retried: a single keystroke is occasionally swallowed while focus moves
        // between the runner and the app, which would read as "no Settings window".
        var tab: XCUIElement?
        for _ in 0..<3 where tab == nil {
            app.activate()
            app.typeKey(",", modifierFlags: .command)
            tab = placesTab(in: app, timeout: 8)
        }
        guard let tab else {
            XCTFail("⌘, should open Settings with a Places tab beside General")
            return
        }
        tab.click()

        for kind in offeredPlaces {
            XCTAssertTrue(app.descendants(matching: .any)["PlaceStatus_\(kind)"].waitForExistence(timeout: 15),
                          "Places should list \(kind) with its status")
        }
        XCTAssertTrue(app.buttons["PlaceAction_another"].exists,
                      "Places should end with Another folder… and its Choose… button")
        closeSettings(app)
    }

    func testManagePlacesOpensSettingsOnThePlacesTab() {
        let app = Self.makeAppUnderTest()
        app.launch()
        app.activate()

        // The Files section (⌘2) carries the Places header in every state, empty included.
        let manage = app.buttons["ManagePlaces"].firstMatch
        for _ in 0..<3 where !manage.exists {
            app.activate()
            app.typeKey("2", modifierFlags: .command)
            _ = manage.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(manage.exists, "the Files section should offer Manage places…")
        manage.click()

        // The Places tab, not General: the pane's rows are on screen without a tab click.
        XCTAssertTrue(app.descendants(matching: .any)["PlaceStatus_downloads"].waitForExistence(timeout: 15),
                      "Manage places… should open Settings on the Places tab")
        closeSettings(app)
    }
}
