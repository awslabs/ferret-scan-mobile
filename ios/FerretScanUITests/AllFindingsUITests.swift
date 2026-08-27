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
    /// claiming to check that the screen opened grouped by confidence, and it rotted
    /// unnoticed because the UI suites are excluded from CI.
    private func confidenceHeaderExists(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for band in ["High", "Medium", "Low"] {
                let header = app.staticTexts.matching(
                    NSPredicate(format: "label BEGINSWITH %@", band + " · ")).firstMatch
                if header.exists { return true }
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return false
    }

    func testAllFindingsRegroupsAndDrillsIn() {
        let app = XCUIApplication()
        // `-reportEverything` so the default high-risk-only level cannot hide the seeded
        // findings; these tests are about GROUPING and SEARCH, not about the default.
        app.launchArguments = ["-seedLarge", "-autoScan", "-openAllFindings",
                               "-noAutoDashboard", "-reportEverything"]
        app.launch()

        // Default grouping is by confidence — assert the SHAPE, not one version's counts.
        XCTAssertTrue(confidenceHeaderExists(app, timeout: 20),
                      "All Findings did not open grouped by confidence")

        // Regroup by Data type via the Organize menu.
        app.buttons["Organize"].firstMatch.tap()
        app.buttons["Data type"].firstMatch.tap()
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
        let app = XCUIApplication()
        // `-reportEverything` so the default high-risk-only level cannot hide the seeded
        // findings; these tests are about GROUPING and SEARCH, not about the default.
        app.launchArguments = ["-seedLarge", "-autoScan", "-openAllFindings",
                               "-noAutoDashboard", "-reportEverything"]
        app.launch()
        XCTAssertTrue(confidenceHeaderExists(app, timeout: 20),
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
