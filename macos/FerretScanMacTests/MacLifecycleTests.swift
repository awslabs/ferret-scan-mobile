// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import AppKit
@testable import FerretScan

/// The Mac analog of the iOS SceneActiveMemoryWarningTests: pins that the
/// AppLifecycle seam's macOS trigger set drives the same sceneActive /
/// re-mask contract (docs/macos-design.md §5.1). App **deactivation** — the
/// user clicking into another app — is the trigger the re-mask promise hangs
/// on, so these post `NSApplication.didResignActiveNotification` /
/// `didBecomeActiveNotification` exactly the way the iOS tests post the
/// UIApplication pair.
@MainActor
final class MacLifecycleTests: XCTestCase {

    func testAppDeactivateClearsSceneActive() {
        let vm = ScanViewModel()
        XCTAssertTrue(vm.sceneActive, "a fresh VM should start active")
        NotificationCenter.default.post(
            name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertFalse(vm.sceneActive,
                       "app deactivation must clear sceneActive so an in-flight reveal "
                       + "cannot persist raw values while another app is frontmost")
    }

    func testAppDeactivateRemasksRevealedValues() {
        let vm = ScanViewModel()
        let revealed = Finding(type: "SSN", validator: "SSN", confidence: .high,
                               confidenceScore: 95, line: 1, masked: "•••-••-••••",
                               matchText: "123-45-6789", rationale: "", verdict: "likely_real")
        vm.findingsByPath["/tmp/x.txt"] = FileFindings(
            path: "/tmp/x.txt", name: "x.txt", findingCount: 1,
            high: 1, medium: 0, low: 0, incomplete: false, error: "", findings: [revealed])

        NotificationCenter.default.post(
            name: NSApplication.didResignActiveNotification, object: nil)

        let after = vm.findingsByPath["/tmp/x.txt"]?.findings.first
        XCTAssertEqual(after?.matchText, "",
                       "deactivation must strip raw values from the store — the §7.2 "
                       + "invariant, re-anchored to the Mac's trigger")
        XCTAssertEqual(after?.masked, "•••-••-••••",
                       "the masked shape must survive so the row still renders")
    }

    func testDidBecomeActiveRestoresSceneActiveOnly() {
        let vm = ScanViewModel()
        NotificationCenter.default.post(
            name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertFalse(vm.sceneActive, "precondition: deactivation cleared the flag")

        NotificationCenter.default.post(
            name: NSApplication.didBecomeActiveNotification, object: nil)

        XCTAssertTrue(vm.sceneActive,
                      "re-activation must restore sceneActive or Reveal is dead for the session")
    }

    /// The photo scanner subscribes to the same seam; its raw-value caches must
    /// drop on deactivate too.
    func testPhotoScannerMasksOnDeactivate() {
        let scanner = PhotoOCRScanner()
        XCTAssertTrue(scanner.sceneActive)
        NotificationCenter.default.post(
            name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertFalse(scanner.sceneActive)
        XCTAssertTrue(scanner.revealedByPhoto.isEmpty)
        XCTAssertTrue(scanner.aiVerdicts.isEmpty)
        NotificationCenter.default.post(
            name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(scanner.sceneActive, "photo reveal must be usable again")
    }
}
