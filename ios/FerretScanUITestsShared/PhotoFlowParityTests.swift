// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Behavioural invariants for the photo flow that MUST hold identically on iOS and
/// macOS. This file is compiled into both UI-test targets, so each assertion runs
/// twice — once per app — from a single definition.
///
/// Each test names the rule it protects, because these were all learned from a
/// divergence that shipped: a control that existed on one platform only, a privacy
/// gate honoured in one place and not the other.
///
/// STATUS — 2026-08-28: this suite now runs as a whole suite. Four consecutive full
/// macOS runs came in 19/19; a fifth had ONE failure
/// (`testResultsListOffersAIOnceRevealed`), which was a real robustness bug in the test
/// and is fixed — it open-coded a single `reveal.click()` instead of using the retrying
/// `revealAll(in:expecting:)`, so it no-opped whenever focus moved. The parity test
/// asserting the SAME rule passed in that run, which is how the product was cleared.
/// The parity tests are also 4/4 on iOS.
///
/// These were each mutation-verified when written (revert the fix, watch it fail) — but
/// treat that claim with care: `testSourcePhotoAppearsOnceRevealed` was found PASSING
/// VACUOUSLY in ~3s, because waiting for an element to be ABSENT also succeeds against a
/// blank screen. It now asserts a positive precondition first and takes ~20s. If you add
/// a test whose assertion is an absence, give it a positive anchor too.
///
/// The header here used to say the suite was inherently FLAKY — "a different two or
/// three fail each run" — and told you to discount a red run. That was almost certainly
/// this bug, not flakiness: on macOS, `XCUIApplication()` launched the app with NO WINDOW
/// at all, so every window assertion burned its full timeout while menu-bar assertions
/// passed. Launching from the built bundle URL fixed it; see AppUnderTest.swift for the
/// measurements and the ruled-out list. Green runs are not proof of zero flakiness,
/// so re-run an isolated failure before calling it a product fault — but a whole-suite
/// red run is now worth investigating rather than excusing.
///
/// Still NOT a CI gate: `tests-apple.yml` runs the unit suites only, and wiring the UI
/// suites in remains open (docs/macos-design.md P5 CI TCC work).
final class PhotoFlowParityTests: FerretParityUITestCase {

    // MARK: - The reveal gate

    /// RULE: the on-device AI may only ever see values the user has explicitly
    /// revealed. So the AI control appears on reveal and is ABSENT before it —
    /// never a control whose own action performs the reveal, which would unmask
    /// values as a side effect of asking for an AI check.
    func testAIControlIsAbsentUntilValuesAreRevealed() {
        let app = launchSeededPhotos(["-aiStub"])
        XCTAssertTrue(reachPhotoResults(app), "photo results should be reachable")
        XCTAssertFalse(app.descendants(matching: .any)["AIDoubleCheck"].exists,
                       "the AI control must not be offered while every value is masked")
    }

    /// RULE: `-reportEverything` must actually widen the sensitivity ON BOTH SHELLS.
    ///
    /// It was applied in `RootTabView.onAppear` only, so on macOS the flag was a silent
    /// no-op and the reported band came from whatever the container held —
    /// `ScanSettings.init` derives the default from stored state, so a lived-in container
    /// migrates to `.everything` while a fresh one gets `.highOnly`. The macOS UI suite
    /// was therefore green on a developer's machine and red on CI, where the first test
    /// met a virgin container, had its seeded MEDIUM/LOW findings filtered away, and
    /// found no Reveal control at all.
    ///
    /// This asserts the FLAG's effect rather than the symptom: with it set, the seeded
    /// photo findings must be reported whatever the container's history. It is the third
    /// one-platform-only launch hook found in this suite's history (`-openFirstPhoto` and
    /// `-aiStub` were the others), which is why it is pinned here rather than fixed quietly.
    func testReportEverythingIsHonouredOnBothShells() {
        let app = launchSeededPhotos()
        XCTAssertTrue(reachPhotoResults(app),
                      "-reportEverything did not widen the band on this platform, so the "
                      + "seeded MEDIUM/LOW findings were filtered out and there is nothing "
                      + "to reveal. Check the shell applies LaunchOptions.reportEverything.")
        // The band actually widened: a MEDIUM or LOW row is present. Asserting Reveal alone
        // would also pass if only a HIGH finding survived the filter.
        let widened = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'Medium' OR label CONTAINS[c] 'Low'"))
            .firstMatch
        XCTAssertTrue(widened.waitForExistence(timeout: 20),
                      "no MEDIUM/LOW finding is reported, so the band was not widened even "
                      + "though results exist")
    }

    /// RULE (the other half): revealing exposes the AI control, and hiding again
    /// removes it. "Only shows on reveal, disappears if we do not reveal."
    func testAIControlFollowsTheRevealState() {
        let app = launchSeededPhotos(["-aiStub"])
        XCTAssertTrue(reachPhotoResults(app), "photo results should be reachable")

        XCTAssertTrue(revealAll(in: app, expecting: "AIDoubleCheck"),
                      "revealing must expose the AI control")

        // Toggle back to hidden. NOT immediately: the AI control appears once the FIRST
        // photo is revealed, but Reveal All reveals one engine re-scan at a time, and
        // until the last lands `allRevealed` is false — so pressing the toggle then
        // reveals MORE instead of hiding, and the control correctly stays. Wait for the
        // toggle to offer Hide All (engine time, so patiently). `title` covers the macOS
        // toolbar item, which reports its text there rather than as the label.
        let toggle = app.buttons["Reveal"].firstMatch
        let offersHide = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@ OR title == %@", "Hide All", "Hide All"),
            object: toggle)
        XCTAssertEqual(XCTWaiter().wait(for: [offersHide], timeout: 120), .completed,
                       "Reveal All never finished — the toggle never offered Hide All")
        toggle.activateElement()
        XCTAssertTrue(app.descendants(matching: .any)["AIDoubleCheck"].waitForNonExistence(timeout: 10),
                      "hiding values again must withdraw the AI control")
    }

    /// RULE: the source photo is a picture OF the sensitive text, so it is withheld
    /// until values are revealed — on every platform.
    func testSourcePhotoIsWithheldUntilRevealed() {
        // -openFirstPhoto is implemented on BOTH platforms, so the detail is reached
        // deterministically. Driving it by clicking the row proved flaky under
        // full-suite load (a swallowed click is indistinguishable from a broken
        // rule), and the click path is covered by the per-platform suites.
        let app = launchSeededPhotos(["-openFirstPhoto"])
        let detail = app.descendants(matching: .any)["PhotoDetail"]
        // PRECONDITION, patient: -openFirstPhoto opens the detail only from the
        // scan-complete handler, after two detached engine calls launch-idle does not
        // wait for. The privacy assertion below keeps its own budget.
        XCTAssertTrue(detail.waitForExistence(timeout: 120),
                      "the photo detail should open")
        let hidden = app.descendants(matching: .any)["PhotoHidden"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 30),
                      "the photo must be withheld while its values are masked")
    }

    // MARK: - Row behaviour

    /// RULE: expanding one finding must expand THAT finding. Positional row
    /// identity plus row-local expansion state meant any list restructuring
    /// re-attached the state to the neighbouring row, so expanding an entry
    /// visibly expanded the one below it (reported against the phone ending 0143).
    ///
    /// The discriminating signal is the NEIGHBOUR's position, not the clicked
    /// row's: expanding row 0 must push row 1 DOWN. If the expansion lands on row 1
    /// instead, row 1 stays exactly where it was (and row 2 moves) — and the
    /// clicked row is unmoved in BOTH cases, which is why asserting on it proves
    /// nothing.
    func testExpandingAFindingDoesNotExpandItsNeighbour() throws {
        let app = launchSeededPhotos()
        XCTAssertTrue(reachPhotoResults(app), "photo results should be reachable")

        // Address rows by identifier so the test does not depend on WHICH detectors
        // fired — a low-confidence filter can remove any given finding, and an
        // earlier version of this test silently SKIPPED because of exactly that.
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "PhotoFinding_"))
        XCTAssertTrue(rows.element(boundBy: 0).waitForExistence(timeout: 30),
                      "the seeded scan should list finding rows")
        XCTAssertGreaterThanOrEqual(rows.count, 2,
                                    "this test needs two adjacent finding rows to compare")

        let first = rows.element(boundBy: 0)

        // Wait for the layout to STOP MOVING before taking the baseline. The seeded
        // sections are still being inserted for a moment after the Reveal control
        // appears, and measuring mid-layout produced a baseline that later drifted
        // UPWARD — reported as "the neighbour did not move" when in fact nothing had
        // settled yet. Require two consecutive identical samples.
        func neighbourY() -> CGFloat {
            app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "PhotoFinding_")
            ).element(boundBy: 1).frame.minY
        }
        var secondYBefore = neighbourY()
        for _ in 0..<25 {
            usleep(200_000)
            let sample = neighbourY()
            if sample == secondYBefore, sample > 0 { break }
            secondYBefore = sample
        }
        XCTAssertGreaterThan(secondYBefore, 0, "the neighbour row should be laid out")

        // A DisclosureGroup toggles from its disclosure control, not from the row
        // body — clicking the row does nothing, which is why an earlier version of
        // this test proved nothing in either direction.
        #if os(macOS)
        let toggle = app.disclosureTriangles.element(boundBy: 0)
        #else
        let toggle = first
        #endif
        XCTAssertTrue(toggle.waitForExistence(timeout: 20), "no disclosure control found")
        toggle.activateElement()

        // Did anything expand at all? "Line" appears only inside expanded content.
        // Distinguishing "nothing toggled" from "the wrong row toggled" matters:
        // otherwise a click that misses the disclosure control looks identical to
        // the bug this test exists for.
        let expandedMarker = app.staticTexts["Line"].firstMatch
        let didExpand = expandedMarker.waitForExistence(timeout: 10)
        XCTAssertTrue(didExpand,
                      "clicking the disclosure control did not expand anything, so the rule "
                      + "could not be exercised. NOTE: this needs an idle machine — a human "
                      + "using the app steals focus, and clicks then do not land. "
                      + "triangles=\(app.disclosureTriangles.count) rows=\(rows.count)")

        // Wait for the layout to settle, then require the NEIGHBOUR to have moved
        // down — proof the clicked row is the one that grew.
        var secondYAfter = secondYBefore
        for _ in 0..<25 {
            secondYAfter = neighbourY()
            if secondYAfter > secondYBefore + 1 { break }
            usleep(200_000)
        }
        XCTAssertGreaterThan(secondYAfter, secondYBefore + 1,
                             """
                             Expanding the first finding must push its neighbour down.                              The neighbour did not move (before=\(secondYBefore)                              after=\(secondYAfter)), which means the expansion landed                              on the wrong row.
                             """)
    }
}
