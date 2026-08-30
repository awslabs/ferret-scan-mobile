// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Base class for PARITY UI tests: one source file, compiled into BOTH the iOS
/// and macOS UI-test targets, so a behavioural invariant is asserted against both
/// apps from a single definition.
///
/// Why this exists: the SwiftUI views are shared, but the two shells are not, so
/// the app kept diverging in ways only manual testing caught — a control that
/// silently disappears on macOS (a sheet renders no toolbar), a rule that holds on
/// iOS but was never written down anywhere executable. Per-platform UI suites
/// don't help, because the divergence is exactly what nobody remembered to write
/// twice. An invariant added here fails on whichever platform breaks it.
///
/// Only PLATFORM-NEUTRAL behaviour belongs in a subclass of this. Deliberate
/// divergences (iOS auto-presents the photo Dashboard; macOS does not, because
/// stacked windows were the complaint) are absorbed by the hooks below rather
/// than asserted, so a justified difference doesn't masquerade as a failure.
///
/// A parity test must reach its state through the REAL user path, never a
/// platform-specific debug hook. The first run of this suite failed on iOS purely
/// because `-openFirstPhoto` was implemented in the macOS branch alone — which
/// said nothing about the invariant under test. `-seedPhotos` is the one allowed
/// exception: it exists on both platforms and stands in for the out-of-process
/// system photo picker, which XCUITest cannot drive.
class FerretParityUITestCase: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Launch with the seeded photo results.
    ///
    /// `-reportEverything` decouples these tests from the CONTAINER'S HISTORY. The
    /// sensitivity default is not a constant: `ScanSettings.init` resolves it from
    /// stored state, and a container that has ever completed a scan (it has a
    /// `lastScanDate`) migrates to `.everything`, while a genuinely fresh one gets
    /// `.highOnly`. The seeded photo findings are mostly MEDIUM/LOW and the seed path
    /// really does filter them (`scanner.configure(…, sensitivity:)`), so without this
    /// flag the suite reports findings on a developer's lived-in container and NOTHING
    /// on a fresh one — green here, red on a clean checkout, for reasons no failure
    /// message would explain.
    ///
    /// Deliberately NOT passing `-centerWindow`: it repositions the window shortly
    /// after launch, which destabilises the automation session under full-suite
    /// load (tests that pass individually then fail in the suite). It exists for
    /// manual screenshot work, not for the test path.
    func launchSeededPhotos(_ extraArgs: [String] = []) -> XCUIApplication {
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-seedPhotos", "-reportEverything"] + extraArgs
        app.launch()
        // The app MUST be frontmost: `ensureRevealed` deliberately discards a reveal
        // that resolves while the scene is inactive (so a backgrounded app never
        // caches raw values), and clicks on a non-active window may be ignored.
        // Without this, reveal-dependent tests fail intermittently in a full suite
        // purely because focus moved — a test artefact, not a product fault.
        app.activate()
        return app
    }

    /// Reach the photo RESULTS list, absorbing the one justified divergence: iOS
    /// auto-presents the photo Dashboard when a scan completes, macOS deliberately
    /// does not (it lands on the results, like the file scan does).
    /// The waits are long and it RE-ACTIVATES before giving up, because a flat 30s was
    /// not enough on a CI runner: the first launch there also pays a cold seeded scan,
    /// and `testAIControlFollowsTheRevealState` failed on GitHub's macOS runner at
    /// exactly this line while 17 sibling tests — several calling this same helper —
    /// passed in the same run. A timeout that depends on machine speed is a flaky gate,
    /// and the failure message ("photo results should be reachable") reads like a broken
    /// photo flow, so it is worth being generous here rather than debugging it again.
    @discardableResult
    func reachPhotoResults(_ app: XCUIApplication) -> Bool {
        #if os(iOS)
        let dashboard = app.navigationBars["Dashboard"]
        if dashboard.waitForExistence(timeout: 30) {
            app.buttons["Done"].firstMatch.tap()
        }
        #endif
        if app.buttons["Reveal"].waitForExistence(timeout: 45) { return true }
        // One retry, re-activating first: the same lost-focus no-op `revealAll` guards
        // against also hides the control this waits for.
        app.activate()
        return app.buttons["Reveal"].waitForExistence(timeout: 30)
    }
}

// On XCTestCase, NOT on FerretParityUITestCase: the macOS-only suite is a plain
// XCTestCase, so scoping this to the parity base class put the retry discipline out of
// its reach and it open-coded a single unguarded `reveal.click()` instead. That is
// exactly the no-op described below, and it duly failed a full-suite run
// (testResultsListOffersAIOnceRevealed) while its parity sibling asserting the SAME rule
// passed in the same run. One implementation, reachable from both.
extension XCTestCase {
    /// Click/tap Reveal All and wait for it to actually take effect.
    ///
    /// Retries because the product deliberately DISCARDS a reveal that resolves
    /// while the app is inactive (so a backgrounded app never caches raw values).
    /// Focus moves during a suite run, so a single attempt can silently no-op —
    /// which would look identical to the rule being broken.
    @discardableResult
    func revealAll(in app: XCUIApplication, expecting marker: String) -> Bool {
        for _ in 0..<3 {
            app.activate()
            let reveal = app.buttons["Reveal"].firstMatch
            guard reveal.waitForExistence(timeout: 20) else { continue }
            reveal.activateElement()
            if app.descendants(matching: .any)[marker].waitForExistence(timeout: 20) { return true }
        }
        return false
    }
}

extension XCUIElement {
    /// Pointer-neutral activation: click on a Mac, tap on a phone.
    func activateElement() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }
}
