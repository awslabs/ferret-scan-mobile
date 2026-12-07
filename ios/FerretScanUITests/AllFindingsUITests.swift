// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

final class AllFindingsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// A confidence-grouped section header, whichever bands the engine happens to produce.
    ///
    /// Replaces a hardcoded "High · 5". The seed is built from AWS's own published
    /// documentation example credentials, which the engine reasonably scores as MEDIUM
    /// rather than HIGH — it currently yields "Medium · 6" / "Low · 6" and no high band at
    /// all. (The literal key is deliberately not repeated here: it trips the repo's
    /// detect-secrets pre-commit hook, and a comment does not need it.) The old
    /// assertion therefore pinned one engine version's confidence distribution while
    /// claiming to check that the screen opened grouped by confidence.
    ///
    /// ONE query with an OR predicate. This used to be a hand-rolled `Date()` deadline
    /// loop running three separate full-tree queries per pass; on a starved CI runner one
    /// of those took ~41s (a 30s snapshot timeout plus a retry), so only three fit in the
    /// budget and the loop gave up while the query it was waiting on was still running.
    private func confidenceHeader(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@",
            "High · ", "Medium · ", "Low · ")).firstMatch
    }

    /// The PRECONDITION, waited for patiently and reported separately.
    ///
    /// `-openAllFindings` presents the list only when the `-seedLarge` scan FINISHES
    /// (ContentView's `onChange(of: vm.isDetecting)`), and that scan runs in detached
    /// tasks XCUITest's launch-idle does not wait for. On CI it has run past 70s — one
    /// file alone took ~30s — so it outlasted the 20s the grouping check used to share
    /// with it, and "the scan has not finished" failed as "All Findings did not open
    /// grouped by confidence". Runner speed is not what these tests are about; the
    /// grouping assertion after this keeps its own short budget.
    private func waitForAllFindingsToOpen(_ app: XCUIApplication,
                                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.navigationBars["All Findings"].waitForExistence(timeout: 180),
                      "All Findings never opened: the seeded -autoScan did not finish "
                      + "(slow runner or a broken -openAllFindings — NOT a grouping failure)",
                      file: file, line: line)
    }

    func testAllFindingsRegroupsAndDrillsIn() {
        let app = Self.makeAppUnderTest()
        // `-reportEverything` so the default high-risk-only level cannot hide the seeded
        // findings; these tests are about GROUPING and SEARCH, not about the default.
        app.launchArguments = ["-seedLarge", "-autoScan", "-openAllFindings",
                               "-noAutoDashboard", "-reportEverything"]
        app.launch()

        // Default grouping is by confidence — assert the SHAPE, not one version's counts.
        waitForAllFindingsToOpen(app)
        XCTAssertTrue(confidenceHeader(app).waitForExistence(timeout: 20),
                      "All Findings did not open grouped by confidence")

        // Regroup by Data type via the Organize menu. The menu item is waited for: a tap
        // that looks it up once, before the menu is populated, fails with "No matches"
        // and reads as a regrouping failure. (firstMatch is the Group-by row, which
        // precedes Sort-by's own "Data type".)
        //
        // The button is waited for too, until it can take a tap. This test failed once on
        // CI with "the Organize menu did not open": the recording showed All Findings
        // open and no menu after the tap, and the re-run passed. The cause was not
        // established. All Findings is presented the moment the seeded scan ends, and a
        // control that is covered or still sliding reports that it exists and takes no
        // tap, so the tap now waits until the button is hittable. One tap, not a retry: a
        // menu that needs two taps would be a defect, and a retry would hide it.
        let organize = app.buttons["Organize"].firstMatch
        XCTAssertTrue(organize.waitForHittable(timeout: 20),
                      "the Organize button never became tappable")
        organize.tap()
        let byType = app.buttons["Data type"].firstMatch
        XCTAssertTrue(byType.waitForExistence(timeout: 10), "the Organize menu did not open")
        byType.tap()
        // A data-type section header should now appear. Prefix match, not "· 5": the count
        // depends on what the engine finds in the seed, which is not what this asserts.
        let typeHeader = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Phone Number · ")).firstMatch
        XCTAssertTrue(typeHeader.waitForExistence(timeout: 8),
                      "regrouping by data type did not update sections")

        // Tapping a finding now EXPANDS it in place (no drill-in to a look-alike
        // per-file screen). Assert we STAY on All Findings and the expanded detail
        // appears — the "Reveal value" affordance and the "Line" label are shown
        // only in the expanded row.
        app.staticTexts["Phone Number"].firstMatch.tap()
        let revealAffordance = app.buttons["Reveal value"].firstMatch
        let lineLabel = app.staticTexts["Line"].firstMatch
        XCTAssertTrue(revealAffordance.waitForExistence(timeout: 5) || lineLabel.waitForExistence(timeout: 5),
                      "tapping a finding did not expand it in place")
        XCTAssertTrue(app.navigationBars["All Findings"].exists,
                      "expanding a finding must stay on All Findings (no drill-in)")
    }

    func testSearchNarrowsFindings() {
        let app = Self.makeAppUnderTest()
        // `-reportEverything` so the default high-risk-only level cannot hide the seeded
        // findings; these tests are about GROUPING and SEARCH, not about the default.
        app.launchArguments = ["-seedLarge", "-autoScan", "-openAllFindings",
                               "-noAutoDashboard", "-reportEverything"]
        app.launch()
        waitForAllFindingsToOpen(app)
        XCTAssertTrue(confidenceHeader(app).waitForExistence(timeout: 20),
                      "All Findings did not open grouped by confidence")

        // Target the All Findings search field specifically (there is another
        // one behind the sheet on the document list).
        let search = app.searchFields["Search findings or files"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("secrets.json")
        // Only the AWS key findings from secrets.json should remain.
        // "AWS Access Key", not "Aws Access Key" — the old string was the acronym-blind
        // `.capitalized` fallback that this change set fixed, so the test encoded the bug.
        XCTAssertTrue(app.staticTexts["AWS Access Key"].firstMatch.waitForExistence(timeout: 8),
                      "search by file name did not surface secrets.json findings")
    }
}
