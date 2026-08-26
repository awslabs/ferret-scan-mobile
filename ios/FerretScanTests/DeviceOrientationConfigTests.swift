// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// The app ships on iPad, so it must declare all four orientations there.
///
/// Xcode warns ("All interface orientations must be supported unless the app requires
/// full screen") and App Store review flags it, because this target sets no
/// `TARGETED_DEVICE_FAMILY` and therefore defaults to iPhone + iPad.
///
/// Guarded by a test because the failure mode is a WARNING in a build log — the kind
/// that scrolls past unread for months and then blocks a submission. `Info.plist` is
/// generated from `project.yml`, so both are checked: the source of truth, and the
/// generated artifact that actually ships (they can drift if someone regenerates
/// without committing, or hand-edits the plist).
final class DeviceOrientationConfigTests: XCTestCase {

    private func repoFile(_ relativePath: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // FerretScanTests
            .deletingLastPathComponent()      // ios
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private let allFour = [
        "UIInterfaceOrientationPortrait",
        "UIInterfaceOrientationPortraitUpsideDown",
        "UIInterfaceOrientationLandscapeLeft",
        "UIInterfaceOrientationLandscapeRight",
    ]

    /// The generated plist is what the built app carries, so assert on it first.
    func testGeneratedPlistDeclaresAllFourIPadOrientations() throws {
        let plist = try repoFile("FerretScan/Info.plist")
        XCTAssertTrue(plist.contains("UISupportedInterfaceOrientations~ipad"),
                      "Info.plist must carry the iPad-specific orientation key")
        // Upside-down is the one that is actually missing when this regresses; the
        // other three are already in the shared iPhone list.
        XCTAssertTrue(plist.contains("UIInterfaceOrientationPortraitUpsideDown"),
                      "the iPad list must include portrait-upside-down")
    }

    /// And on the source it is generated FROM, or the next `xcodegen generate` undoes it.
    func testProjectSpecDeclaresAllFourIPadOrientations() throws {
        let spec = try repoFile("project.yml")
        guard let range = spec.range(of: "UISupportedInterfaceOrientations~ipad:") else {
            return XCTFail("project.yml must declare UISupportedInterfaceOrientations~ipad — "
                           + "editing Info.plist alone is undone by the next xcodegen run")
        }
        let block = String(spec[range.upperBound...].prefix(400))
        for orientation in allFour {
            XCTAssertTrue(block.contains(orientation),
                          "the iPad orientation list must include \(orientation)")
        }
    }

    /// The tempting one-line "fix" for the same warning is `UIRequiresFullScreen`,
    /// which silences it by opting out of iPad multitasking — killing Slide Over and
    /// Split View. Pinned so nobody trades a real capability for a quiet log.
    ///
    /// Asserted against the GENERATED plist, not `project.yml`. The first version of
    /// this test grepped the spec for the bare string and failed immediately — on the
    /// comment above the orientation keys that explains why we don't use it. A guard
    /// that fires on prose describing the thing it forbids is worse than no guard: it
    /// would have been "fixed" by deleting the explanation. The plist has no comments,
    /// so only a real setting can match.
    func testDoesNotSilenceTheWarningByOptingOutOfMultitasking() throws {
        XCTAssertFalse(try repoFile("FerretScan/Info.plist").contains("UIRequiresFullScreen"),
                       "declare the iPad orientations instead of requiring full screen — "
                       + "UIRequiresFullScreen disables Slide Over and Split View")
    }
}
