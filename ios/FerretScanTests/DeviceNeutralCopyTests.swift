// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// User-visible copy must not name a specific iOS device.
///
/// The app is universal (`TARGETED_DEVICE_FAMILY = "1,2"`), so every iOS string
/// ships on iPad too. Copy like "nothing leaves your phone" or "This iPhone
/// doesn't support Apple Intelligence" is then simply false — and the privacy
/// claims are exactly the strings that must not be. Saying "your device" is true
/// on every iOS device, so no runtime `userInterfaceIdiom` check is needed and no
/// second wording has to be maintained.
///
/// macOS is different and deliberately NOT covered: those strings are
/// `#if os(macOS)` forks that say "your Mac", which is both accurate and more
/// concrete than "your device" for a privacy promise on a desktop.
final class DeviceNeutralCopyTests: XCTestCase {

    /// Phrases that are wrong on an iPad. "iPhone" on its own is allowed in
    /// comments and identifiers; the check is for STRING LITERALS.
    private static let banned = ["your phone", "your iPhone", "This iPhone", "this iPhone"]

    private func sourceFiles() throws -> [URL] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // FerretScanTests
            .deletingLastPathComponent()      // ios
            .appendingPathComponent("FerretScan")
        let fm = FileManager.default
        let all = fm.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(all.isEmpty, "should have found the shared Swift sources")
        return all
    }

    func testNoUserVisibleStringNamesAnIPhone() throws {
        var offenders: [String] = []
        for url in try sourceFiles() {
            let source = try String(contentsOf: url, encoding: .utf8)
            for (n, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                // Only string literals count — a comment may legitimately discuss
                // iPhone behaviour, and often needs to.
                guard trimmed.contains("\""), !trimmed.hasPrefix("//"), !trimmed.hasPrefix("///") else { continue }
                for phrase in Self.banned where line.contains(phrase) {
                    offenders.append("\(url.lastPathComponent):\(n + 1): \(phrase) — \(trimmed.prefix(90))")
                }
            }
        }
        XCTAssertTrue(offenders.isEmpty,
                      "user-visible copy must say \"device\", not a specific iOS device — the app "
                      + "also ships on iPad:\n" + offenders.joined(separator: "\n"))
    }

    /// The AI capability explanation is the one most likely to regress, because the
    /// macOS branch right next to it legitimately names the hardware.
    func testAICapabilityExplanationIsDeviceNeutralOnIOS() {
        #if os(iOS)
        XCTAssertEqual(AICapability.deviceNotEligible.explanation,
                       "This device doesn’t support Apple Intelligence.")
        XCTAssertFalse(AICapability.unsupportedOS.explanation.contains("iPhone"))
        #else
        // On macOS naming the hardware is correct and intended.
        XCTAssertTrue(AICapability.deviceNotEligible.explanation.contains("Mac"))
        #endif
    }
}
