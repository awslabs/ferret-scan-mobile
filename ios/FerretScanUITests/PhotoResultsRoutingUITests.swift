// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Where do photo results END UP?
///
/// "Scan Photos" wrote its results into a `ScanViewModel` the sheet privately owned, so
/// dismissing the sheet destroyed them and the Scan tab behind it still described whatever
/// folder was loaded. The photos the user had just scanned then existed nowhere.
///
/// Only checkable through the UI: the defect was in which OBJECT the results were written
/// to, so a unit test that reaches for the shared model cannot see it — it would have to
/// pick the same wrong instance to fail. Driven by `-seedPhotos`, which injects synthetic
/// results through the real completion path (the PhotosPicker is out-of-process and cannot
/// be driven by XCUITest).
final class PhotoResultsRoutingUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    func testPhotoScanResultsSurviveOntoTheScanTab() {
        let app = Self.makeAppUnderTest()
        app.launchArguments += ["-seedPhotos", "-reportEverything"]
        app.launch()

        // The seeded scan presents its dashboard OVER the sheet, so two things are stacked
        // above the tab. Verify we got past both, because an earlier version of this test
        // asserted from the dashboard and passed by matching the "Scan Photos" BUTTON
        // label, which proves nothing about the tab underneath.
        unwindSeededPhotoScan(app)

        // Prove we are on the tab before reading anything off it.
        XCTAssertFalse(app.navigationBars["Dashboard"].exists,
                       "dashboard still presented — the assertions below would describe it")
        XCTAssertFalse(app.navigationBars["Scan Photos"].exists,
                       "photo sheet still presented — the tab underneath was not reached")
        XCTAssertTrue(app.navigationBars["Ferret Scan"].exists, "not on the Scan tab")

        // What is on screen, computed ONLY inside failure messages (XCTAssert messages are
        // autoclosures): enumerating every static text is one accessibility round-trip per
        // element, which on a starved runner costs tens of seconds on the PASS path.
        func onScreen() -> [String] {
            Array(app.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }.prefix(14))
        }

        // THE assertion, on the results HEADER specifically (`resultsSourceTitle`), not on
        // any string containing "photo". Before the fix this said the folder's name. Waited
        // for briefly: it is the positive anchor the two absence checks below rely on.
        XCTAssertTrue(app.staticTexts["Photos"].waitForExistence(timeout: 5),
                      "the results header does not name Photos after a photo scan — the "
                      + "results went somewhere the tab cannot see. Saw: \(onScreen())")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@", "FerretTestFiles"))
                        .firstMatch.exists,
                       "the tab is still describing the remembered FOLDER after a photo "
                       + "scan. Saw: \(onScreen())")

        // And it must NOT still be offering the remembered places as if nothing happened.
        // Checked by the launcher's scan button: the "Saved folder" line it used to look
        // for became the Places card (issue #78), and the button is the launcher's one
        // control that exists in no other state.
        XCTAssertFalse(app.buttons["RescanRememberedFolder"].exists,
                       "a completed photo scan must replace the remembered-places launcher")

        // Photo findings must be REVEALABLE from the shared results list. Only the device
        // scan installed a reveal provider, so photos scanned this way could never unmask
        // here — the same finding was revealable or not depending on how it was scanned.
        let review = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Review"))
            .firstMatch
        if review.waitForExistence(timeout: 5) && review.waitForHittable(timeout: 10) {
            review.tap()
            // Waited for, not slept-then-sampled once: a lower layer's Reveal All exists at
            // hit=false, so existence proves nothing, and a push can outlast a fixed pause.
            let revealAll = app.buttons["Reveal All"]
            XCTAssertTrue(revealAll.waitForHittable(timeout: 15),
                          "photo findings are not revealable from the shared list — the "
                          + "manual photo route did not install a reveal provider. Buttons: "
                          + "\(app.buttons.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }.prefix(12))")
        } else {
            XCTFail("no Review control to reach the findings list from")
        }
    }

    /// The dashboard's "Findings by Type" must reach a REVEALABLE value.
    ///
    /// It used to push a list of its own that could only show masked text — reveal lived a
    /// screen deeper — so the type breakdown could not answer "what is this value?". The
    /// rows now open the real findings list with the type pre-filtered, which brings reveal,
    /// per-row actions and the AI second opinion with it, and keeps ONE reveal
    /// implementation rather than a third copy of the privacy invariants.
    func testTypeBreakdownReachesARevealableValue() {
        let app = Self.makeAppUnderTest()
        // `-reportEverything` because the default is now high-risk-only and the demo
        // fixtures are mostly MEDIUM confidence — without it the seeded scan reports zero
        // findings and there is no breakdown to drill into.
        //
        // FILE findings, not photos — but no longer because photos are unrevealable. They ARE
        // revealable now, when a provider is installed. The reason is narrower: this test
        // drives the DASHBOARD, reached via -openDashboard on a seeded FOLDER scan, and a
        // photo-only seed has no folder results for the type breakdown to describe.
        app.launchArguments += ["-seedDemo", "-autoScan", "-openDashboard", "-reportEverything"]
        app.launch()

        // The seeded scan finishes and presents its dashboard, which is where the type
        // breakdown lives. PRECONDITION, patient: the finder and the content scan run in
        // detached tasks launch-idle does not wait for, and on CI one file has taken ~30s —
        // so this is scan time, not the behaviour under test (asserted after the row tap).
        XCTAssertTrue(app.staticTexts["Findings by Type"].waitForExistence(timeout: 120),
                      "the dashboard's type breakdown never appeared")

        // Rows are buttons labelled "<Type>, <count>". Matching on ", " alone ALSO matches
        // the four stat tiles above the breakdown ("4, Files Scanned", "3, Total Findings",
        // …), and firstMatch would pick one of those — tapping a tile pushes a file list
        // that has its own Reveal All, so the assertion below could pass without the type
        // breakdown working at all. Require a digit-suffixed count and exclude the tiles by
        // their known labels.
        // ONE query with the same rule as before (has ", ", ends in a number, is not a tile),
        // instead of resolving every button on the pass path one round-trip at a time.
        let tileWords = ["Files Scanned", "Total Findings", "High Risk", "Clean"]
        let typeRow = NSCompoundPredicate(andPredicateWithSubpredicates:
            [NSPredicate(format: "label CONTAINS %@", ", "),
             NSPredicate(format: "label MATCHES %@", ".* [0-9]+")]
            + tileWords.map { NSPredicate(format: "NOT (label CONTAINS %@)", $0) })
        let row = app.buttons.matching(typeRow).firstMatch
        guard row.waitForExistence(timeout: 10) else {
            return XCTFail("no type-breakdown row found; buttons were "
                           + "\(app.buttons.allElementsBoundByIndex.map(\.label).prefix(16))")
        }
        XCTAssertTrue(row.waitForHittable(timeout: 10), "type row not hittable: \(row.label)")
        row.tap()

        // THE assertion: reveal is available right here, on the type list — and HITTABLE.
        // `exists` alone is not enough: "Reveal All" was already present in the tree at
        // hit=false before this change (from a layer below), so an existence check passes
        // whether or not the type row leads anywhere. Waited for, not slept-then-sampled.
        let revealAll = app.buttons["Reveal All"]
        XCTAssertTrue(revealAll.waitForHittable(timeout: 15),
                      "no Reveal All on the type list — the breakdown still cannot show a "
                      + "real value. Buttons: "
                      + "\(app.buttons.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }.prefix(12))")
    }

    /// Settings section order: things to CHOOSE first, things to READ last.
    ///
    /// "Usage Statistics" has no control at all and "Privacy" is three statements plus one
    /// setting, yet both sat above the detector list and Notifications — between a user and
    /// the options they opened Settings to change.
    func testInformationalSettingsSectionsComeLast() {
        let app = Self.makeAppUnderTest()
        app.launch()
        Thread.sleep(forTimeInterval: 3)

        // Home has a DIRECT Settings button. The Scan tab's overflow menu also reaches it,
        // but driving a menu adds a failure mode that has nothing to do with what is
        // being asserted here.
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "no Settings button on Home")
        settings.tap()
        XCTAssertTrue(app.staticTexts["Scan Options"].waitForExistence(timeout: 10),
                      "Settings did not open")

        // Record the order headers FIRST become visible while scrolling down. Checking
        // frames in one screenful cannot work — these sections are below the fold, and an
        // absent element would silently skip the assertion.
        // Order comes from the SCREEN, not from this array. The previous version appended in
        // `wanted` order whenever an element merely existed, so on any screenful showing two
        // of them it recorded the array's order — and would have "passed" with the sections
        // in any arrangement at all.
        let wanted = ["Scan Options", "Detectors", "Privacy", "Usage Statistics"]
        var order: [String] = []
        for _ in 0..<12 {
            // Sort the ones visible right now by their actual vertical position.
            let visible = wanted
                .filter { !order.contains($0) && app.staticTexts[$0].exists }
                .map { ($0, app.staticTexts[$0].frame.minY) }
                .sorted { $0.1 < $1.1 }
                .map(\.0)
            order.append(contentsOf: visible)
            if order.count == wanted.count { break }
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.6)
        }
        print("### SETTINGS HEADER ORDER: \(order)")

        func pos(_ name: String) -> Int? { order.firstIndex(of: name) }
        guard let scanOptions = pos("Scan Options") else {
            return XCTFail("never saw Scan Options; order was \(order)")
        }
        guard let privacy = pos("Privacy"), let usage = pos("Usage Statistics") else {
            return XCTFail("never reached the informational sections; order was \(order)")
        }
        XCTAssertGreaterThan(privacy, scanOptions,
                             "Privacy must come after Scan Options; order was \(order)")
        XCTAssertGreaterThan(usage, scanOptions,
                             "Usage Statistics must come after Scan Options; order was \(order)")
        if let detectors = pos("Detectors") {
            XCTAssertGreaterThan(privacy, detectors,
                                 "Privacy must come after the Detectors group; order was \(order)")
            XCTAssertGreaterThan(usage, detectors,
                                 "Usage Statistics must come after Detectors; order was \(order)")
        }
    }

    /// Settings must be able to change WHAT is scanned, not only options about it.
    ///
    /// Scan Options already held "Photos to scan" and "Remember last folder" — two settings
    /// about sources — with no way to change the sources. The only route was Home, which is
    /// the wrong place to look for a permission-shaped thing, and the gap bit hardest for a
    /// user who had DENIED Photos: the "Open Settings to allow" link lived in the setup sheet.
    /// A "What's scanned" row then opened that sheet; since issue #78 the places are listed
    /// in Settings itself ("Places Ferret Scan can scan"), with the same rows and buttons.
    func testSettingsListsThePlacesItCanScan() {
        let app = Self.makeAppUnderTest()
        app.launch()
        Thread.sleep(forTimeInterval: 3)

        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "no Settings button on Home")
        settings.tap()
        XCTAssertTrue(app.staticTexts["Scan Options"].waitForExistence(timeout: 10),
                      "Settings did not open")

        // The section sits right below Scan Options. Slow swipes: a flick can carry a long
        // list straight past a section in its middle.
        let anotherFolder = app.buttons["AddFolder"]
        let downloads = app.buttons["PlaceAction-downloads"]
        var swipes = 0
        while !(anotherFolder.exists && downloads.exists) && swipes < 6 {
            app.swipeUp(velocity: .slow)
            swipes += 1
        }
        // A fresh simulator has allowed nothing, so the Downloads row offers Allow.
        XCTAssertTrue(downloads.exists,
                      "Settings lists no Downloads place to allow (after \(swipes) swipes). Buttons: "
                      + "\(app.buttons.allElementsBoundByIndex.map(\.label).prefix(16))")
        XCTAssertTrue(anotherFolder.exists, "Settings has no way to choose a folder of its own")
    }

    /// A photo row in All Findings → Files must OPEN, like every other row.
    ///
    /// Reported from a real phone: rows reading "Photo 9 · Aug 22, 2026 · 1 high" showed a
    /// count and a flame but no chevron and did nothing when tapped — a finding the app told
    /// you about and would not let you see. The exclusion predated photo results moving into
    /// the shared view model, and it was inconsistent: the Dashboard's file lists navigated
    /// the same row fine.
    func testPhotoRowInFilesModeOpensItsDetail() {
        let app = Self.makeAppUnderTest()
        app.launchArguments += ["-seedPhotos", "-reportEverything"]
        app.launch()

        unwindSeededPhotoScan(app)
        XCTAssertTrue(app.navigationBars["Ferret Scan"].waitForExistence(timeout: 10),
                      "did not reach the Scan tab")

        // Open All Findings, then switch to the Files segment.
        let review = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Review"))
            .firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 8), "no Review control")
        XCTAssertTrue(review.waitForHittable(timeout: 10), "Review control not tappable")
        review.tap()
        XCTAssertTrue(app.navigationBars["All Findings"].waitForExistence(timeout: 10),
                      "All Findings did not open")
        let filesSegment = app.buttons["Files"].firstMatch
        XCTAssertTrue(filesSegment.waitForExistence(timeout: 5), "no Files segment")
        filesSegment.tap()
        Thread.sleep(forTimeInterval: 2)

        // A camera-roll row: the seeded labels are "Photo N · <date>".
        let photoRow = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Photo ")).firstMatch
        let photoCell = app.cells.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Photo ")).firstMatch
        let target = photoRow.exists ? photoRow : photoCell
        XCTAssertTrue(target.waitForExistence(timeout: 8),
                      "no photo row in Files mode; cells were "
                      + "\(app.cells.allElementsBoundByIndex.map(\.label).prefix(8))")
        target.tap()

        // THE assertion: we left All Findings for a detail screen. Before the fix the tap
        // did nothing and we stayed put. Waited for rather than sampled after a fixed pause:
        // an absence checked once cannot tell "did not navigate" from "has not navigated
        // YET", and a push on a loaded runner can outlast any fixed sleep.
        XCTAssertTrue(app.navigationBars["All Findings"].waitForNonExistence(timeout: 10),
                      "tapping a photo row did nothing — the finding is unreachable. "
                      + "Nav bars: \(app.navigationBars.allElementsBoundByIndex.map(\.identifier))")
    }

    /// Dismiss a `-seedPhotos` launch down to the Scan tab.
    ///
    /// The seed builds its stack in stages, and the last stage is invisible to XCUITest's
    /// launch-idle wait: the tab presents the Photo Scan sheet, the sheet's `onAppear`
    /// starts a real engine scan in a DETACHED task, and only when that finishes does the
    /// scan-complete handler present the Dashboard over the sheet. Idle tracks the main run
    /// loop and animations, not background tasks — so on a slow runner `launch()` returns
    /// before the Dashboard exists, and whatever the test does next races it.
    ///
    /// The old unwind sampled the stack once per pass and broke on "no hittable Done",
    /// which lost that race in both directions. On CI it sampled mid-presentation — one
    /// Done, covered by the incoming Dashboard — broke with ZERO taps, and every assertion
    /// after it described the Dashboard. With the scan merely finishing late, it tapped the
    /// sheet's Done first and dismissed the screen the results were about to land on.
    ///
    /// So: wait for the seed's LAST presentation before dismissing anything, then close
    /// each layer through its OWN navigation bar's Done — which removes the "which of two
    /// Done buttons" ambiguity by construction — and wait for that bar to be gone before
    /// touching the next, since a dismissal animates too. Hittable, not merely existing:
    /// a covered or still-sliding control reports `exists == true` and swallows the tap.
    private func unwindSeededPhotoScan(_ app: XCUIApplication,
                                       file: StaticString = #filePath, line: UInt = #line) {
        guard app.navigationBars["Dashboard"].waitForExistence(timeout: 120) else {
            XCTFail("the seeded photo scan never presented its dashboard", file: file, line: line)
            return
        }
        for layer in ["Dashboard", "Scan Photos"] {
            let bar = app.navigationBars[layer]
            let done = bar.buttons["Done"]
            let tappable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: done)
            guard XCTWaiter().wait(for: [tappable], timeout: 30) == .completed else {
                XCTFail("\(layer)'s Done never became tappable. Nav bars: "
                        + "\(app.navigationBars.allElementsBoundByIndex.map(\.identifier))",
                        file: file, line: line)
                return
            }
            done.tap()
            guard bar.waitForNonExistence(timeout: 30) else {
                XCTFail("\(layer) was still presented after its Done was tapped",
                        file: file, line: line)
                return
            }
        }
    }
}
