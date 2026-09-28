// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Walks the app the way a non-technical user would and records what it finds.
///
/// A REVIEW harness, not a regression suite: it asserts only that each step got somewhere,
/// and otherwise dumps the controls and text on each screen so dead ends, duplicated
/// routes and unexplained jargon can be judged from the actual product rather than from
/// reading SwiftUI.
///
/// Mostly NOT in CI any more, although the target is a hard gate. The two print-only
/// walks below skip unless `FERRET_WALKTHROUGH=1` (locally:
/// `TEST_RUNNER_FERRET_WALKTHROUGH=1 xcodebuild test …` — xcodebuild strips the prefix
/// and hands the variable to the runner). In CI one had no assertions at all, so it could
/// fail only on infrastructure errors, and the other needs a real device's data: with no
/// source on a fresh simulator it burned ~213s every run before its guaranteed skip, on a
/// runner already starved enough to time out accessibility queries.
/// `testEveryTabRendersAndRemainsNavigable` asserts, so it stays in the gate.
final class WalkthroughUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func skipUnlessWalkthroughRequested() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FERRET_WALKTHROUGH"] == "1",
                          "review harness: set FERRET_WALKTHROUGH=1 to run it")
    }

    /// ONE accessibility snapshot per screen. `allElementsBoundByIndex` + `.label` is a
    /// round-trip per element — up to ~55 per call, ~9s for one Insights dump on CI —
    /// for output nothing asserts on.
    private func dump(_ app: XCUIApplication, _ screen: String) {
        print("### SCREEN: \(screen)")
        let lines = app.debugDescription.split(separator: "\n")
            .filter { $0.contains("StaticText") || $0.contains("Button") }
        for line in lines.prefix(55) { print("###   \(line.trimmingCharacters(in: .whitespaces))") }
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// THE question: from the dashboard's "Findings by Type", can a user reach a real
    /// value and unmask it? Reported as "does not really allow anyone to view the actual
    /// content", so this walks it and says what each step produced.
    func testDashboardTypeBreakdownReachesRealContent() throws {
        try skipUnlessWalkthroughRequested()
        let app = Self.makeAppUnderTest()
        app.launch()
        _ = app.buttons["ReviewFindings"].waitForExistence(timeout: 20)

        // Home → results/dashboard.
        //
        // SKIP, not fail, when there is nothing to review. This harness needs a completed
        // scan, and a simulator with no remembered folder and no Photos grant has no
        // scannable source at all — `StartDeviceScan` is `.disabled(!hasAnySource)`
        // (DeviceScanSetupView.swift), so the walk can never start. The previous version
        // hard-tapped an absent "ReviewFindings" after burning the 180s wait, which failed
        // the suite for a missing fixture. A review harness that reports "no data on this
        // simulator" is useful; one that reads as a product failure is not.
        if app.buttons["ReviewFindings"].exists {
            app.buttons["ReviewFindings"].tap()
        } else if app.buttons["ScanMyDevice"].exists {
            app.buttons["ScanMyDevice"].tap()
            guard app.buttons["ReviewFindings"].waitForExistence(timeout: 180) else {
                dump(app, "device scan produced no findings to review")
                throw XCTSkip("nothing to review: this simulator has no scannable source "
                              + "(grant Photos, or seed a folder, then re-run)")
            }
            app.buttons["ReviewFindings"].tap()
        } else {
            dump(app, "no route from Home to findings")
            throw XCTSkip("Home offers neither ReviewFindings nor ScanMyDevice")
        }
        Thread.sleep(forTimeInterval: 3)
        dump(app, "after Review (dashboard or results)")
        shot(app, "01-dashboard")

        // "Findings by Type" — tap the first type row.
        if app.staticTexts["Findings by Type"].waitForExistence(timeout: 8) {
            print("### FOUND: Findings by Type section")
            // The type rows are buttons whose label is the friendly type title.
            // The row's accessibility label is "<Type>, <count>", so match by PREFIX
            // rather than equality — an exact match silently found nothing.
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@",
                                                       "Social Security Number")).firstMatch
            if row.exists {
                print("### TAPPING type row: \(row.label)")
                row.tap()
            } else {
                let any = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", ", ")).firstMatch
                print("### falling back to first count-labelled row: \(any.label)")
                if any.exists { any.tap() }
            }
        } else {
            print("### NO 'Findings by Type' section on this screen")
        }
        Thread.sleep(forTimeInterval: 2)
        dump(app, "type drill-down list")
        shot(app, "02-type-list")

        // Tap the first row of the type list — should land on the file detail, focused.
        let firstCell = app.cells.firstMatch
        if firstCell.waitForExistence(timeout: 5) {
            firstCell.tap()
            Thread.sleep(forTimeInterval: 2)
            dump(app, "file detail from type row")
            shot(app, "03-file-detail")
            // Can the value be unmasked from here?
            let canReveal = app.buttons["Reveal"].exists
                || app.buttons.allElementsBoundByIndex.contains { $0.label.contains("Reveal") }
            print("### REVEAL AVAILABLE HERE: \(canReveal)")
        } else {
            print("### type list had no tappable rows — DEAD END")
        }
    }

    /// Every tab must actually render content, and no tab may be a dead end.
    ///
    /// This file began as a print-only exploratory harness — 112 lines that could fail only
    /// if the app refused to launch, which is not a test. The dumps are still useful when
    /// reviewing the flow by hand, so they stay, but each screen now has to prove it rendered
    /// something and that the tab bar survived the visit.
    func testEveryTabRendersAndRemainsNavigable() {
        let app = Self.makeAppUnderTest()
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20), "no tab bar")

        for tab in ["Home", "Scan", "Insights"] {
            let button = app.tabBars.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "no \(tab) tab")
            button.tap()
            Thread.sleep(forTimeInterval: 2)

            // Do NOT enumerate allElementsBoundByIndex here. Each element is an IPC
            // round-trip, and the Scan tab with a seeded folder has 400+ static texts — the
            // first version of this test spent over three minutes walking them and was killed
            // before finishing. Query for named elements instead; `.count` on a matched query
            // is one call.
            XCTAssertGreaterThan(app.staticTexts.count, 1,
                                 "\(tab) rendered nothing — blank screen")
            // The user must always be able to leave.
            XCTAssertTrue(app.tabBars.buttons["Home"].exists,
                          "the tab bar disappeared on \(tab) — no way back")
        }
    }

    /// The rest of the app: every tab and the main screens off them.
    func testWalkEveryTab() throws {
        try skipUnlessWalkthroughRequested()
        let app = Self.makeAppUnderTest()
        app.launch()
        Thread.sleep(forTimeInterval: 4)

        dump(app, "Home")
        shot(app, "10-home")

        for tab in ["Scan", "Insights", "Home"] where app.buttons[tab].exists {
            app.buttons[tab].tap()
            Thread.sleep(forTimeInterval: 2)
            dump(app, "tab: \(tab)")
            shot(app, "11-tab-\(tab)")
        }

        if app.buttons["Settings"].exists {
            app.buttons["Settings"].tap()
            Thread.sleep(forTimeInterval: 2)
            dump(app, "Settings")
            shot(app, "12-settings")
        }
    }
}
