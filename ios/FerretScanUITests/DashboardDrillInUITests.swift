// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Guards Dashboard drill-through: tap a stat tile to open a drill-down list, then
/// tap a file row to open that file's detail. This is exactly the path that broke
/// silently when the Dashboard's NavigationStack was bound to a typed [DashboardDest]
/// path while the file rows pushed a raw String (which a typed path drops), leaving
/// every file row inert. The AllFindings sibling of this bug had a test; the
/// Dashboard one did not — which is why it shipped unnoticed.
final class DashboardDrillInUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testDashboardTileToFileDrillIn() {
        let app = Self.makeAppUnderTest()
        // Seed + auto-scan and auto-present the Dashboard (-openDashboard, parity
        // with the -openAllFindings hook the other UI tests use).
        app.launchArguments = ["-seedLarge", "-autoScan", "-openDashboard"]
        app.launch()

        // Land on the Dashboard. PRECONDITION, waited for patiently: -openDashboard
        // presents it only when the -seedLarge scan FINISHES (ContentView's
        // onChange(of: vm.isDetecting)), in detached tasks launch-idle does not wait for;
        // on CI that scan has run past 70s. The drill-in below keeps its short budgets.
        XCTAssertTrue(app.navigationBars["Dashboard"].waitForExistence(timeout: 180),
                      "Dashboard did not open — the seeded -seedLarge scan never finished")

        // Open a drill-down list via a stat tile. "Total Findings" routes to the
        // files-with-findings list (guaranteed non-empty with -seedLarge).
        let totalFindings = app.staticTexts["Total Findings"].firstMatch
        XCTAssertTrue(totalFindings.waitForExistence(timeout: 5), "Total Findings tile not found")
        totalFindings.tap()

        // We should be in the drill-down list now, with at least one file row.
        let firstCell = app.cells.firstMatch
        XCTAssertTrue(firstCell.waitForExistence(timeout: 5), "drill-down list has no file rows")
        firstCell.tap()

        // The file row must actually navigate to FileFindingsView. Assert a signal
        // UNIQUE to that screen — its "Reveal" toolbar button (accessibilityIdentifier
        // "Reveal"), which exists only on the file-detail screen for a file with
        // findings. Asserting merely "left the dashboard" would be vacuous: the
        // drill-down list already replaced the tile grid on the FIRST tap, so it
        // would pass even if this second (file-row) tap were inert — which is
        // exactly the bug. Requiring "Reveal" proves the file-row tap navigated.
        let reveal = app.buttons["Reveal"].firstMatch
        XCTAssertTrue(reveal.waitForExistence(timeout: 6),
                      "tapping a file row did not open file detail — Dashboard drill-in is inert (nav-path type mismatch?)")
    }
}
