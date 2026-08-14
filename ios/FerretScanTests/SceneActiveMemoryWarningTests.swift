// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import UIKit
@testable import FerretScan

/// Pins the recovery contract for `ScanViewModel.sceneActive`.
///
/// The VM's init observes BOTH `willResignActiveNotification` AND
/// `didReceiveMemoryWarningNotification`, and each sets `sceneActive = false`
/// (ScanViewModel.swift:182) so an in-flight reveal cannot persist raw values while
/// the app is inactive. `revealValues` enforces it with
/// `guard self.sceneActive else { return }` (ScanViewModel.swift:461).
///
/// The asymmetry: the flag is restored in exactly ONE place, ContentView's
/// `.onChange(of: scenePhase)` (ContentView.swift:273).
///
/// - A resign-active is always followed by a become-active, so scenePhase fires and
///   the flag recovers. Safe.
/// - **A memory warning is not a scene transition.** The app stays `.active`, so
///   `onChange` never runs. Nothing restores the flag, and every subsequent reveal is
///   silently discarded for the rest of the session.
@MainActor
final class SceneActiveMemoryWarningTests: XCTestCase {

    func testWillResignActiveClearsSceneActive() {
        let vm = ScanViewModel()
        XCTAssertTrue(vm.sceneActive, "a fresh VM should start active")
        NotificationCenter.default.post(
            name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertFalse(vm.sceneActive,
                       "resigning active must clear sceneActive so an in-flight reveal "
                       + "cannot persist raw values while suspended")
    }

    /// A memory warning must still CLEAR the flag — that half is a deliberate privacy
    /// measure, and the re-mask that accompanies it is the point.
    func testMemoryWarningClearsSceneActive() {
        let vm = ScanViewModel()
        XCTAssertTrue(vm.sceneActive)

        NotificationCenter.default.post(
            name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        XCTAssertFalse(vm.sceneActive,
                       "a memory warning must clear sceneActive so an in-flight reveal "
                       + "cannot persist raw values while the app is under pressure")
    }

    /// THE FIX. `didBecomeActive` restores the flag from the VM itself, so recovery does
    /// not depend on `ContentView` being the rendered tab.
    ///
    /// This was an `XCTSkip` regression marker while the bug was open: a memory warning
    /// is not a scene-phase transition, so ContentView's `.onChange(of: scenePhase)` —
    /// previously the ONLY restorer — never fired, and every later reveal was silently
    /// discarded for the rest of the session.
    func testDidBecomeActiveRestoresSceneActive() {
        let vm = ScanViewModel()
        NotificationCenter.default.post(
            name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertFalse(vm.sceneActive, "precondition: the warning cleared the flag")

        NotificationCenter.default.post(
            name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertTrue(vm.sceneActive,
                      "becoming active must restore sceneActive, otherwise a memory "
                      + "warning permanently disables Reveal for the session")
    }

    /// The full user journey: reveal works, memory warning fires, app is still active,
    /// and reveal works again. This is what the user actually experiences.
    func testRevealIsUsableAgainAfterAMemoryWarning() {
        let vm = ScanViewModel()
        XCTAssertTrue(vm.sceneActive, "usable at the start")

        // Memory pressure: flag cleared, revealed values re-masked.
        NotificationCenter.default.post(
            name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertFalse(vm.sceneActive)

        // iOS posts didBecomeActive on the next activation cycle; the app never left
        // the foreground, so this is the only signal that arrives.
        NotificationCenter.default.post(
            name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertTrue(vm.sceneActive,
                      "reveal must be usable again — before the fix the flag stayed "
                      + "false and every subsequent reveal silently no-opped")
    }
}
