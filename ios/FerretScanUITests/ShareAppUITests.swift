// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Regression test for the "Share the app" bug: the share sheet appeared for about
/// one frame and dismissed itself, so the user never got to pick a destination.
///
/// Root cause: `AboutSections` presented it with a nested SwiftUI `.sheet`, but those
/// sections live inside `SettingsView`, which is itself presented as a sheet. The two
/// competed for the same per-host presentation slot and the inner one lost. The fix
/// routes it through `.shareSheet(items:)`, which presents on the UIKit side.
///
/// The assertion has to be that the sheet is still up after a delay — measured with a
/// probe, the buggy build DID briefly report an `ActivityListView`, so merely checking
/// that it appeared passes against the bug. Settings staying presented is likewise not
/// sufficient: it survived in the buggy build too.
final class ShareAppUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSharingTheAppKeepsSettingsPresented() {
        let app = XCUIApplication()
        app.launch()

        // Open Settings from the Home nav bar.
        let gear = app.buttons["Settings"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10), "Settings button not found on Home")
        gear.tap()

        // Settings is a sheet with a "Settings" nav bar.
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5),
                      "Settings sheet did not present")

        // Scroll to the "Share the app" row in the More section. It is the last row
        // of a long Settings list, so scroll until it is hittable.
        let share = app.buttons["Share the app"].firstMatch
        var tries = 0
        while !share.exists || !share.isHittable, tries < 12 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(share.exists, "'Share the app' row not found after \(tries) swipes")
        share.tap()

        // The symptom was a FLASH: the sheet appeared for roughly one frame and was
        // gone. So assert it is STILL up after a delay, not merely that it appeared.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        _ = app.otherElements["ActivityListView"].waitForExistence(timeout: 5)
        sleep(3)

        // THE ASSERTION: the share UI must actually be up. In the bug it flashes and
        // disappears, so nothing share-like is on screen a second later.
        let shareUIUp = app.otherElements["ActivityListView"].waitForExistence(timeout: 5)
            || springboard.otherElements["ActivityListView"].waitForExistence(timeout: 5)
            || app.buttons["Copy"].exists
            || springboard.buttons["Copy"].exists
        XCTAssertTrue(shareUIUp,
                      "the share sheet is not on screen — it flashed and dismissed itself")
    }
}
