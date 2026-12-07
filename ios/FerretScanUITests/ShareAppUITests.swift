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
        let app = Self.makeAppUnderTest()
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
        //
        // Two separate budgets. PRECONDITION, patient: the sheet appears at all — its first
        // presentation on a fresh simulator does share-extension discovery, which is slow
        // on a starved runner, and a LATE sheet must not read as a flash (the old 5+3+5s
        // budget made it one). In the buggy build the sheet exists for about one frame,
        // so this either never observes it, or does and the next check catches it leaving.
        let sheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 60),
                      "the share sheet never appeared (or flashed away before it could be observed)")

        // THE ASSERTION: once up, it STAYS up.
        //
        // A sheet that dismissed itself stays gone, so "gone" is believed only when the
        // sheet does not come back. One read can miss a sheet that is on screen: its
        // content is drawn by another process, and the test reads it through a
        // placeholder in the app's own tree. On CI the sheet was found 41.6, 43.2 and
        // 44.2 seconds into the test and not at 45.1, while the recording shows it on
        // screen, unchanged, until the test ended (run 47902147845). That one read
        // failed the test with "the share sheet flashed and dismissed itself". In the
        // bug this test is for, the sheet is up for about one frame and never returns,
        // so the wait for it to come back fails, with the same words.
        //
        // Both outcomes go to the job log (the `###` lines), because CI keeps the step
        // log of a failed run only: in a passing run a read that missed the sheet would
        // otherwise leave no trace, and neither would a sheet that left and came back.
        if sheet.waitForNonExistence(timeout: 3) {
            print("### share sheet: one read did not find it; waiting up to 5s to find it again")
            let foundAgain = sheet.waitForExistence(timeout: 5)
            print("### share sheet: \(foundAgain ? "found again" : "not found again")")
            XCTAssertTrue(foundAgain, "the share sheet flashed and dismissed itself")
        }
        // The trailing check guards a starved poll above that timed out without really
        // evaluating, which would otherwise read as "still there". A wait and not one
        // read, for the reason above.
        XCTAssertTrue(sheet.waitForExistence(timeout: 5),
                      "the share sheet is not on screen 3s after it appeared — it dismissed itself")
    }
}
