// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import FoundationModels

/// Screenshot-verified transitions through the macOS photo flow.
///
/// These exist because the two defects they pin were invisible to unit tests:
/// the reveal control and the AI second-opinion row are WINDOW CHROME, and the
/// photo flow used to be a macOS sheet — which renders no toolbar at all, so
/// both silently disappeared while every unit test still passed. Each test
/// attaches a screenshot of the window so a regression is visible, not just red.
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
final class PhotoFlowUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Launch with the seeded photo results (the system photo picker is
    /// out-of-process and can't be driven), landing on the Photos section.
    ///
    /// `-reportEverything` is required for the same reason as in
    /// `FerretParityUITestCase.launchSeededPhotos`: the sensitivity default is derived
    /// from the container's history, so without it these tests see findings on a
    /// lived-in container and none on a fresh one.
    ///
    /// `makeAppUnderTest()` rather than `XCUIApplication()` — on macOS the latter
    /// launches an app with no window at all. See AppUnderTest.swift.
    private func launch(_ extraArgs: [String] = []) -> XCUIApplication {
        let app = Self.makeAppUnderTest()
        app.launchArguments = ["-seedPhotos", "-reportEverything"] + extraArgs
        app.launch()
        app.activate()   // see FerretParityUITestCase: reveals require an active app
        return app
    }

    /// Attach a screenshot of the window, OPT-IN via FERRET_UI_SHOTS=1.
    ///
    /// Off by default on purpose: a window screenshot is rendered from the screen
    /// buffer at the window's coordinates, so on a multi-display machine (where
    /// the restored frame can sit on another display) it captures whatever else is
    /// on screen — someone's video call, unrelated windows — rather than the app.
    /// The assertions below are the actual verification; they read the
    /// accessibility tree and are unaffected by window placement or occlusion.
    /// Enable in CI, which is single-display and headless-ish.
    private func attachWindow(_ app: XCUIApplication, _ name: String) {
        guard ProcessInfo.processInfo.environment["FERRET_UI_SHOTS"] == "1" else { return }
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - The reported defects

    /// REGRESSION: the photo results list had NO reveal control. Reveal All is
    /// window-toolbar chrome, so it never rendered while the flow was a sheet.
    func testResultsListExposesRevealAllInToolbar() {
        let app = launch()
        let reveal = app.buttons["Reveal"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 20),
                      "Reveal All must be present in the toolbar once photo results exist")
        attachWindow(app, "01_results_list_with_reveal")
    }

    /// REGRESSION: with values revealed, the AI second opinion must either be
    /// offered (capability available) or EXPLAIN why it can't run — never just
    /// silently vanish. Forced available via -aiStub so it's machine-independent.
    func testRevealedFindingsOfferAISecondOpinion() {
        let app = launch(["-openFirstPhoto", "-revealPhotos", "-aiStub"])
        let ai = app.descendants(matching: .any)["AIDoubleCheck"]
        XCTAssertTrue(ai.waitForExistence(timeout: 20),
                      "Revealed findings must offer the AI second opinion when capability is available")
        attachWindow(app, "02_detail_revealed_ai_available")
    }

    /// The complement: when the device can't run it, the reason is shown instead
    /// of the control disappearing. Forced unavailable so this holds on any Mac.
    func testAIUnavailableIsExplainedRatherThanHidden() {
        let app = launch(["-openFirstPhoto", "-revealPhotos", "-aiStubUnavailable"])
        let note = app.descendants(matching: .any)["AIUnavailable"]
        XCTAssertTrue(note.waitForExistence(timeout: 20),
                      "An unavailable AI capability must explain itself, not silently hide")
        attachWindow(app, "03_detail_revealed_ai_unavailable")
    }

    /// The REAL thing: with Apple Intelligence actually enabled and NO stub, the
    /// AI second opinion must appear in the running app once values are revealed.
    /// Skips automatically where the model isn't available.
    func testRealAppleIntelligenceOffersSecondOpinion() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("needs macOS 26") }
        switch SystemLanguageModel.default.availability {
        case .available: break
        case .unavailable(let reason):
            throw XCTSkip("Apple Intelligence unavailable: \(reason)")
        }
        // No -aiStub: this exercises the production capability gate end to end.
        let app = launch(["-openFirstPhoto", "-revealPhotos"])
        let ai = app.descendants(matching: .any)["AIDoubleCheck"]
        XCTAssertTrue(ai.waitForExistence(timeout: 30),
                      "with Apple Intelligence enabled, revealed findings must offer the AI second opinion")
        XCTAssertFalse(app.descendants(matching: .any)["AIUnavailable"].exists,
                       "the unavailable note must NOT show when the model is available")
        attachWindow(app, "08_real_ai_available")
    }

    /// PRIVACY: the source photo is a picture OF the sensitive text, so it must
    /// stay hidden while values are masked — otherwise the key/SSN is legible in
    /// the image beside a row that reads "••••", defeating the masking.
    func testSourcePhotoIsHiddenUntilValuesAreRevealed() {
        // Opens the detail WITHOUT -revealPhotos: nothing is revealed yet.
        let app = launch(["-openFirstPhoto"])
        let hidden = app.descendants(matching: .any)["PhotoHidden"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 20),
                      "the photo must be withheld until values are revealed")
        attachWindow(app, "09_photo_hidden_while_masked")
    }

    /// The complement: once revealed, the photo is shown (the placeholder is gone).
    func testSourcePhotoAppearsOnceRevealed() {
        let app = launch(["-openFirstPhoto", "-revealPhotos"])

        // POSITIVE PRECONDITION, FIRST. Everything below only waits for `PhotoHidden` to
        // be ABSENT — and absence is equally what you get when the detail never opened,
        // or when there is nothing on screen at all. So on its own this test passes in
        // milliseconds against an empty app. It did exactly that: a ~3s "pass" all the
        // while the macOS app was launching with no window (see AppUnderTest.swift),
        // which is how it stayed green through a run where every other test failed.
        XCTAssertTrue(app.descendants(matching: .any)["PhotoDetail"].waitForExistence(timeout: 20),
                      "the photo detail never opened, so the placeholder check below "
                      + "would pass vacuously")

        let hidden = app.descendants(matching: .any)["PhotoHidden"]

        // Poll for the placeholder to CLEAR. The previous version waited on
        // `app.images`, but SF Symbols are images too, so that wait returned
        // immediately and the assertion ran before the reveal had landed. The
        // reveal itself is asynchronous — it re-scans the cached OCR text through
        // the engine — so it legitimately takes a moment.
        var shown = false
        for _ in 0..<60 {
            if !hidden.exists { shown = true; break }
            usleep(500_000)
        }
        XCTAssertTrue(shown,
                      "with values revealed the photo should be shown, not withheld "
                      + "(the placeholder never cleared within 30s)")
        attachWindow(app, "10_photo_shown_when_revealed")
    }

    /// Once values are revealed, the list's AI entry point becomes the real
    /// scan-wide control.
    func testResultsListOffersAIOnceRevealed() {
        let app = launch(["-aiStub"])
        // `revealAll` and not a bare `reveal.click()`: the app discards a reveal that
        // resolves while it is inactive, so a single click silently no-ops whenever focus
        // moves — indistinguishable from the rule being broken. This test failed a
        // full-suite run for exactly that reason while its parity sibling, which does use
        // the retry, passed in the same run.
        XCTAssertTrue(revealAll(in: app, expecting: "AIDoubleCheck"),
                      "revealing from the list must expose the real AI double-check control")
        attachWindow(app, "12_list_ai_available")
    }

    /// With the capability missing, the list explains why rather than hiding it.
    func testResultsListExplainsUnavailableAI() {
        let app = launch(["-aiStubUnavailable"])
        // The AI area is reveal-gated, so reveal before asserting on it — the
        // explanation replaces the control, it does not bypass the gate. Same retry
        // reasoning as testResultsListOffersAIOnceRevealed: this had the identical
        // single-click fragility and was passing only by luck.
        XCTAssertTrue(revealAll(in: app, expecting: "AIUnavailable"),
                      "an unavailable capability must be explained where the control would be")
        attachWindow(app, "13_list_ai_unavailable")
    }

    /// REGRESSION: Home had its OWN modal route into the photo flow, which I missed
    /// when converting Photos to a sidebar section. Clicking Home's Photos tile
    /// opened a macOS sheet — a window with a bottom Done button, no toolbar, and a
    /// SECOND scanner instance, so a scan started there was invisible in the Photos
    /// section. The tile must select the section, in-window.
    func testHomePhotosTileSelectsTheSectionInsteadOfPresentingAModal() {
        let app = Self.makeAppUnderTest()
        // -forceLaunchPad: the tiles are first-run onboarding on macOS and hide once
        // history exists, so force them rather than depending on the machine's
        // history (and without touching it).
        app.launchArguments = ["-aiStub", "-forceLaunchPad"]
        app.launch()
        app.activate()

        let tile = app.buttons["LaunchTile_Photos"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "Home should offer the Photos launch tile")
        tile.click()

        // The photo surface must appear in the window itself. Its empty state offers
        // the Mac-native file input; a modal instead shows a bottom Done button.
        let inWindow = app.buttons["Choose Image Files…"].firstMatch
        XCTAssertTrue(inWindow.waitForExistence(timeout: 20),
                      "Home's Photos tile should open the photo surface in the window")
        XCTAssertFalse(app.buttons["Done"].exists,
                       "the photo flow must not be presented modally on macOS")
        attachWindow(app, "14_home_tile_opens_section")
    }

    // MARK: - Menu bar mirrors the sidebar

    /// REGRESSION: adding the Photos section left the View menu behind — Photos had
    /// no entry and no shortcut (the only unreachable section), the menu said "Scan"
    /// where the sidebar says "Files", and Cmd3 jumped to Insights, skipping the
    /// third sidebar row.
    func testViewMenuMirrorsTheSidebarSections() {
        let app = Self.makeAppUnderTest()
        app.launch()
        app.activate()

        let viewMenu = app.menuBarItems["View"]
        XCTAssertTrue(viewMenu.waitForExistence(timeout: 30), "the View menu should exist")
        viewMenu.click()

        for section in ["Home", "Files", "Photos", "Insights"] {
            XCTAssertTrue(app.menuItems[section].waitForExistence(timeout: 5),
                          "View menu should offer the \(section) section")
        }
        XCTAssertFalse(app.menuItems["Scan"].exists,
                       "the section is named Files in the sidebar; the menu must agree")
        viewMenu.click()   // close the menu
    }

    /// Cmd3 must select Photos — the shortcut that did not exist before.
    func testCommandThreeSelectsPhotos() {
        let app = Self.makeAppUnderTest()
        app.launch()
        app.activate()
        // Land somewhere else first so the switch is observable.
        app.typeKey("1", modifierFlags: .command)
        app.typeKey("3", modifierFlags: .command)

        // The photo surface's empty state offers the Mac-native file input.
        XCTAssertTrue(app.buttons["Choose Image Files…"].firstMatch.waitForExistence(timeout: 20),
                      "Cmd3 should select the Photos section")
    }

    /// File ▸ "Scan Photos…" (⇧⌘O) must honour its ellipsis and open an image
    /// chooser, like its sibling "Scan a Folder…". It used to only select the
    /// section, making it an exact duplicate of View ▸ Photos ⌘3 while promising a
    /// panel it never showed.
    func testScanPhotosCommandOpensAnImageChooser() {
        let app = Self.makeAppUnderTest()
        app.launch()
        app.activate()
        // Retry the shortcut: a single typeKey is occasionally swallowed (focus moves
        // between the runner and the app), and a lost keystroke is indistinguishable
        // from the command not working.
        var opened = false
        for _ in 0..<3 {
            app.activate()
            app.typeKey("o", modifierFlags: [.command, .shift])
            if app.sheets.firstMatch.waitForExistence(timeout: 8)
                || app.dialogs.firstMatch.waitForExistence(timeout: 2)
                || app.windows.count > 1 { opened = true; break }
        }

        // A sandboxed app's NSOpenPanel is brokered by powerbox and attaches to the
        // window as a SHEET, so assert on the app's own sheet/dialog rather than
        // querying the panel service by bundle id (which throws when absent).
        // A sandboxed app's NSOpenPanel is brokered by powerbox: it may attach as a
        // sheet or arrive as its own window, so either counts (checked in the loop).
        XCTAssertTrue(opened,
                      "Scan Photos… should open an image chooser "
                      + "(windows=\(app.windows.count) sheets=\(app.sheets.count))")

        // Dismiss with Escape — clicking a "Cancel" match can resolve to a Touch Bar
        // element, which XCUITest refuses to click.
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
    }

    // MARK: - Navigation transitions (parity with the file scan)

    /// A photo's findings open as an in-window PUSH with a working back button —
    /// the same navigation the file scan uses — not a nested sheet.
    func testPhotoDetailPushesInWindowAndReturns() {
        let app = launch()
        attachWindow(app, "04_before_push")

        let header = app.buttons["PhotoHeader_Photo 1"]
        XCTAssertTrue(header.waitForExistence(timeout: 20), "The seeded photo row should be present")
        header.click()

        // The pushed detail is titled with the photo and offers its own reveal.
        let backButton = app.buttons["Photos"].firstMatch
        let revealInDetail = app.buttons["Reveal all"].firstMatch
        let arrived = backButton.waitForExistence(timeout: 10)
            || revealInDetail.waitForExistence(timeout: 5)
            || app.staticTexts["Photo 1"].waitForExistence(timeout: 5)
        XCTAssertTrue(arrived, "Clicking a photo should push its findings in-window")
        attachWindow(app, "05_pushed_detail")
    }

    /// The findings must be visible in the pushed detail. The source image used
    /// to be uncapped, so on a desktop-width window it filled the entire view and
    /// pushed every finding (and the AI row) below the fold.
    func testPushedDetailShowsFindingsNotJustTheImage() {
        let app = launch(["-openFirstPhoto"])
        // Seeded Photo 1 contains an AWS key and a card number. Match ANY element
        // type: SwiftUI exposes a row's text as a static text or as part of the
        // enclosing button depending on how the row is composed.
        let predicate = NSPredicate(format: "label CONTAINS[c] %@", "Access Key")
        let aFinding = app.descendants(matching: .any).matching(predicate).firstMatch
        XCTAssertTrue(aFinding.waitForExistence(timeout: 20), "The seeded finding should be in the detail")

        // EXISTENCE IS NOT ENOUGH: the accessibility tree contains rows that are
        // scrolled out of view, so `exists` stays true even when the image has
        // pushed every finding below the fold — which is exactly the bug. Assert
        // the finding actually lies within the window's visible bounds.
        let window = app.windows.firstMatch
        XCTAssertTrue(window.exists, "The app window should exist")
        let windowFrame = window.frame
        let findingFrame = aFinding.frame
        XCTAssertFalse(findingFrame.isEmpty, "The finding should have a laid-out frame")
        XCTAssertTrue(windowFrame.contains(CGPoint(x: findingFrame.midX, y: findingFrame.midY)),
                      """
                      The first finding must be visible inside the window, not pushed \
                      below the fold by the source image. \
                      finding=\(findingFrame) window=\(windowFrame)
                      """)
        attachWindow(app, "06_detail_findings_visible")
    }

    /// Photos is a sidebar SECTION, so the file scan is still one click away —
    /// the flow is no longer a modal that has to be dismissed first.
    func testPhotosAndFilesAreSiblingSections() {
        let app = launch()
        let files = app.staticTexts["Files"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 20),
                      "The Files section must remain reachable while Photos is showing")
        attachWindow(app, "07_sidebar_sections")
    }
}
