// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// UI coverage for the Photo Scan flow. The system PhotosPicker is out-of-process
/// and XCUITest cannot drive it, so these rely on the DEBUG `-seedPhotos` launch
/// hook: it presents the Photo Scan sheet and injects genuine scanned results
/// (real engine over canned OCR text), running the exact completion path a real
/// photo scan does — dashboard present, Insights record, badge/widget.
///
/// The headline case is the regression these tests exist for: completing a photo
/// scan must SHOW RESULTS, never tear the sheet down back to Home. That bug came
/// from an export `.sheet` coexisting with a `.fullScreenCover` on this same host;
/// so the export → share-sheet test below guards the very interaction that broke.
final class PhotoScanUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launchSeeded(_ extraArgs: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seedPhotos"] + extraArgs
        app.launch()
        return app
    }

    /// After seeding, findings > 0 auto-presents the photo Dashboard as a
    /// full-screen cover over the Photo Scan sheet (production behavior). Dismiss
    /// it so the underlying results list can be exercised.
    @discardableResult
    private func dismissAutoDashboard(_ app: XCUIApplication) -> Bool {
        let dashboard = app.navigationBars["Dashboard"]
        guard dashboard.waitForExistence(timeout: 30) else { return false }
        app.buttons["Done"].firstMatch.tap()
        return true
    }

    /// THE regression: a completed photo scan presents the results (here, the
    /// Dashboard over the Photo Scan sheet), and dismissing that cover returns to
    /// the Photo Scan RESULTS — not to Home / the folder list. The old bug tore
    /// the whole PhotoScanView sheet down on scan-complete, dropping the user back
    /// on the Scan tab. Surviving to the results list proves the sheet held.
    func testCompletedPhotoScanShowsResultsNotHome() {
        let app = launchSeeded()

        // Scan completed → Dashboard auto-presented (results shown, NOT dismissed).
        XCTAssertTrue(dismissAutoDashboard(app),
                      "photo scan did not present the Dashboard — results were not shown")

        // Dismissing the Dashboard returns to the Photo Scan results list, still
        // presented. If the sheet had been torn down we'd be on the Scan tab's
        // document/empty view (a "Scan Photos" title would be absent).
        XCTAssertTrue(app.navigationBars["Scan Photos"].waitForExistence(timeout: 5),
                      "returned to Home/Scan tab instead of the Photo Scan results (sheet torn down)")

        // And the results summary is present — a real result set, not an empty state.
        let summary = app.staticTexts["Read text from 2 photos"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5),
                      "photo results summary missing — scan results were not retained")
    }

    /// Export → format chooser → system share sheet, then dismiss. This is the
    /// exact host interaction that regressed: presenting a share surface from a
    /// view that also owns a `.fullScreenCover`. The fix presents the share sheet
    /// imperatively (UIKit), so it must NOT tear down the Photo Scan sheet.
    func testPhotoExportChooserAndShareSheetKeepSheet() {
        let app = launchSeeded()
        XCTAssertTrue(dismissAutoDashboard(app), "Dashboard did not present")
        XCTAssertTrue(app.navigationBars["Scan Photos"].waitForExistence(timeout: 5))

        // Overflow menu → Export Report.
        app.buttons["More options"].firstMatch.tap()
        let exportButton = app.buttons["Export Report"].firstMatch
        XCTAssertTrue(exportButton.waitForExistence(timeout: 5), "Export Report menu item missing")
        exportButton.tap()

        // The shared PDF/CSV/Both chooser (confirmationDialog).
        let pdf = app.buttons["PDF Report"].firstMatch
        XCTAssertTrue(pdf.waitForExistence(timeout: 5), "export format chooser did not appear")
        pdf.tap()

        // The system share sheet presents (imperative UIActivityViewController).
        // Its Close/Cancel affordance is enough to confirm it opened; dismiss it.
        let shareSheetSignal = app.otherElements["ActivityListView"].firstMatch
        let closeButton = app.buttons["Close"].firstMatch
        let appeared = shareSheetSignal.waitForExistence(timeout: 15) || closeButton.waitForExistence(timeout: 5)
        XCTAssertTrue(appeared, "share sheet did not present after choosing a format")
        if closeButton.exists { closeButton.tap() }
        else if shareSheetSignal.exists {
            // Dismiss by swiping down if no explicit Close is exposed.
            app.swipeDown()
        }

        // The Photo Scan sheet must still be alive after the share sheet closes —
        // the crux of the fix (a nested `.sheet` here would have collapsed it).
        XCTAssertTrue(app.navigationBars["Scan Photos"].waitForExistence(timeout: 5),
                      "sharing tore down the Photo Scan sheet (nested-presentation regression)")
    }

    /// Reset Scan from the overflow menu clears results back to the empty state,
    /// staying within the Photo Scan sheet.
    func testResetScanReturnsToEmptyState() {
        let app = launchSeeded()
        XCTAssertTrue(dismissAutoDashboard(app), "Dashboard did not present")
        XCTAssertTrue(app.navigationBars["Scan Photos"].waitForExistence(timeout: 5))

        app.buttons["More options"].firstMatch.tap()
        let reset = app.buttons["Reset Scan"].firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout: 5), "Reset Scan menu item missing")
        reset.tap()

        // Back to the empty state (the Choose Photos CTA), still on the sheet.
        let choose = app.buttons["Choose Photos"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5),
                      "Reset did not return the Photo Scan to its empty state")
        XCTAssertTrue(app.navigationBars["Scan Photos"].exists,
                      "Reset unexpectedly left the Photo Scan sheet")
    }

    /// Reveal on the photo results list surfaces the raw value in place and stays
    /// on the Photo Scan sheet (the photo analog of RevealUITests for folders).
    func testRevealAllShowsValueInPhotoResults() {
        let app = launchSeeded()
        XCTAssertTrue(dismissAutoDashboard(app), "Dashboard did not present")
        XCTAssertTrue(app.navigationBars["Scan Photos"].waitForExistence(timeout: 5))

        // Reveal all findings for the first photo section.
        let revealAll = app.buttons["Reveal all"].firstMatch
        XCTAssertTrue(revealAll.waitForExistence(timeout: 5), "Reveal all control missing")
        revealAll.tap()

        // The seeded AWS example key should appear once revealed. Reveal re-scans
        // the retained OCR text on demand (never cached), so size the wait to that
        // operation under simulator contention, matching RevealUITests.
        let revealed = app.staticTexts["AKIAIOSFODNN7EXAMPLE"].firstMatch
        XCTAssertTrue(revealed.waitForExistence(timeout: 90),
                      "revealed value did not appear in the photo results")
        XCTAssertTrue(app.navigationBars["Scan Photos"].exists,
                      "revealing a photo value left the Photo Scan sheet")
    }

    // MARK: - Shared changes that also ship on iOS

    /// PRIVACY (shared with macOS): the source photo is a picture OF the sensitive
    /// text, so it stays withheld until values are revealed. This change is NOT
    /// platform-guarded, so iPhone must honour it too.
    func testSourcePhotoHiddenUntilRevealedOnIOS() {
        let app = launchSeeded()
        dismissAutoDashboard(app)
        let header = app.buttons["PhotoHeader_Photo 1"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 30), "seeded photo row missing")
        header.tap()
        let hidden = app.descendants(matching: .any)["PhotoHidden"].firstMatch
        XCTAssertTrue(hidden.waitForExistence(timeout: 20),
                      "the photo must be withheld until values are revealed on iOS too")
    }

    /// DISCOVERABILITY (shared with macOS): the AI second opinion is offered on the
    /// results list and states its prerequisite, instead of existing only inside a
    /// photo detail. Uses -aiStub so it does not depend on Apple Intelligence.
    func testResultsListOffersAIEntryPointOnIOS() {
        let app = launchSeeded(["-aiStub"])
        dismissAutoDashboard(app)
        let needsReveal = app.descendants(matching: .any)["AINeedsReveal"].firstMatch
        XCTAssertTrue(needsReveal.waitForExistence(timeout: 30),
                      "the iOS results list must offer the AI check and explain the reveal prerequisite")
    }
}
