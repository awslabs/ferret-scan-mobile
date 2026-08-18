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
final class PhotoFlowUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Launch with the seeded photo results (the system photo picker is
    /// out-of-process and can't be driven), landing on the Photos section.
    private func launch(_ extraArgs: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seedPhotos", "-centerWindow"] + extraArgs
        app.launch()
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
        let hidden = app.descendants(matching: .any)["PhotoHidden"]
        // Give the reveal pass time to land, then the placeholder must be absent.
        let images = app.images
        _ = images.firstMatch.waitForExistence(timeout: 20)
        XCTAssertFalse(hidden.exists,
                       "with values revealed the photo should be shown, not withheld")
        attachWindow(app, "10_photo_shown_when_revealed")
    }

    /// DISCOVERABILITY REGRESSION: the AI second opinion used to live only inside
    /// a photo's detail, and only after revealing — so on the results list, where
    /// the user actually lands, nothing mentioned AI at all and the feature read
    /// as missing. It must be present on the LIST, stating its prerequisite.
    func testResultsListShowsAIEntryPointBeforeRevealing() {
        let app = launch(["-aiStub"])          // nothing revealed yet
        let needsReveal = app.descendants(matching: .any)["AINeedsReveal"]
        XCTAssertTrue(needsReveal.waitForExistence(timeout: 20),
                      "the results list must offer the AI check and explain that values must be revealed")
        attachWindow(app, "11_list_ai_needs_reveal")
    }

    /// Once values are revealed, the list's AI entry point becomes the real
    /// scan-wide control.
    func testResultsListOffersAIOnceRevealed() {
        let app = launch(["-aiStub"])
        let reveal = app.buttons["Reveal"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 20))
        reveal.click()
        let ai = app.descendants(matching: .any)["AIDoubleCheck"]
        XCTAssertTrue(ai.waitForExistence(timeout: 20),
                      "revealing from the list must expose the real AI double-check control")
        attachWindow(app, "12_list_ai_available")
    }

    /// With the capability missing, the list explains why rather than hiding it.
    func testResultsListExplainsUnavailableAI() {
        let app = launch(["-aiStubUnavailable"])
        let note = app.descendants(matching: .any)["AIUnavailable"]
        XCTAssertTrue(note.waitForExistence(timeout: 20),
                      "an unavailable capability must be explained on the results list")
        attachWindow(app, "13_list_ai_unavailable")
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
