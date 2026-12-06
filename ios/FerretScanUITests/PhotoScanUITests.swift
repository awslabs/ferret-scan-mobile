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
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-seedPhotos"] + extraArgs
        app.launch()
        return app
    }

    /// After seeding, findings > 0 auto-presents the photo Dashboard as a
    /// full-screen cover over the Photo Scan sheet (production behavior). Dismiss
    /// it so the underlying results list can be exercised.
    ///
    /// Same shape as PhotoResultsRoutingUITests' unwind, for the same reasons: the
    /// Dashboard arrives only when the seed's DETACHED engine scan finishes (launch-idle
    /// does not wait for it, so the wait is patient); `app.buttons["Done"].firstMatch` is
    /// ambiguous while the Dashboard is up (the Photo Scan sheet under it has a Done too),
    /// so tap the Dashboard's OWN; and confirm it actually left — otherwise the callers'
    /// "Scan Photos" check passes against the sheet still sitting UNDER the Dashboard.
    @discardableResult
    private func dismissAutoDashboard(_ app: XCUIApplication,
                                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let dashboard = app.navigationBars["Dashboard"]
        guard dashboard.waitForExistence(timeout: 120) else { return false }
        let done = dashboard.buttons["Done"]
        guard done.waitForHittable(timeout: 30) else {
            XCTFail("the Dashboard's Done never became tappable", file: file, line: line)
            return false
        }
        done.tap()
        guard dashboard.waitForNonExistence(timeout: 30) else {
            XCTFail("the Dashboard was still presented after its Done was tapped",
                    file: file, line: line)
            return false
        }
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

        // Overflow menu → Export Report. Scoped to the sheet's own bar: the Scan tab
        // BEHIND the sheet now shows photo results too, so it has a "More options" of its
        // own, and a tap on that one lands inside this sheet's Done button.
        app.navigationBars["Scan Photos"].buttons["More options"].tap()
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
        // Patient: the PDF is rendered on the main thread BEFORE the share sheet presents,
        // so this budget includes report generation on the runner, not just a transition.
        let appeared = shareSheetSignal.waitForExistence(timeout: 60) || closeButton.waitForExistence(timeout: 5)
        XCTAssertTrue(appeared, "share sheet did not present after choosing a format")
        XCTAssertTrue(closeShareSheet(shareSheetSignal, closeButton: closeButton),
                      "share sheet did not close")

        // The Photo Scan sheet must still be alive after the share sheet closes —
        // the crux of the fix (a nested `.sheet` here would have collapsed it).
        XCTAssertTrue(app.navigationBars["Scan Photos"].waitForExistence(timeout: 5),
                      "sharing tore down the Photo Scan sheet (nested-presentation regression)")
    }

    /// Closes the system share sheet. False when it is still up afterwards.
    ///
    /// The sheet EXISTS before it can be closed. Its content is drawn by a separate
    /// system process, and until that process answers, `ActivityListView` is an empty
    /// panel with nothing inside it. The first share sheet on a fresh simulator also
    /// looks up the share extensions, so on a slow runner the wait is long. Measured from
    /// the screen recording of CI run 47599526135: the panel stayed empty for about 10
    /// seconds, this test swiped it 5 seconds in, the swipe did nothing, the real sheet
    /// arrived 4 seconds later and stayed, and the test reported "share sheet did not close".
    ///
    /// So wait for the sheet's own cells (its share and action buttons), which arrive
    /// only with the real content, and close it after that. The wait is best effort, not
    /// an assertion: the cells are system UI this app does not own, and what this test
    /// asserts is that the Photo Scan sheet survives.
    ///
    /// More than one try, because the sheet changes height when its content arrives and
    /// a swipe is aimed at the frame the sheet had a moment earlier.
    private func closeShareSheet(_ sheet: XCUIElement, closeButton: XCUIElement) -> Bool {
        if sheet.exists, !sheet.cells.firstMatch.waitForExistence(timeout: 60) {
            print("### share sheet: no content after 60s, trying to close it anyway")
        }
        for _ in 0..<3 {
            if closeButton.exists { closeButton.tap() }
            else if sheet.exists {
                // Swipe the SHARE SHEET, not the app's centre. At the medium detent it leaves
                // the Photo Scan sheet uncovered above it, so `app.swipeDown()` (which starts
                // mid-screen) could drag closed the very sheet this test asserts survives —
                // a false report of exactly the regression it guards.
                sheet.swipeDown()
            }
            if sheet.waitForNonExistence(timeout: 10) { return true }
        }
        return false
    }

    /// Reset Scan from the overflow menu clears results back to the empty state,
    /// staying within the Photo Scan sheet.
    func testResetScanReturnsToEmptyState() {
        let app = launchSeeded()
        XCTAssertTrue(dismissAutoDashboard(app), "Dashboard did not present")
        XCTAssertTrue(app.navigationBars["Scan Photos"].waitForExistence(timeout: 5))

        app.navigationBars["Scan Photos"].buttons["More options"].tap()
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
        // Asserted, not ignored: with the Dashboard late or still up, the row below still
        // "exists" (the list stays in the tree under it), the tap hits the Dashboard, and
        // the test fails as a false PRIVACY regression.
        XCTAssertTrue(dismissAutoDashboard(app), "Dashboard did not present")
        let header = app.buttons["PhotoHeader_Photo 1"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 30), "seeded photo row missing")
        header.tap()
        let hidden = app.descendants(matching: .any)["PhotoHidden"].firstMatch
        XCTAssertTrue(hidden.waitForExistence(timeout: 20),
                      "the photo must be withheld until values are revealed on iOS too")
    }

}
