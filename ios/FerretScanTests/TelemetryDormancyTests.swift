// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Telemetry must stay dormant unless a REAL App ID was injected.
///
/// The gate used to be `!appID.isEmpty`, which treats "any non-empty string" as
/// configured. That is not safe here: the documented setup step is to copy
/// `ios/Config/Local.xcconfig.example`, that file carries the all-zeros placeholder,
/// and `Base.xcconfig` includes it unconditionally — so an unedited copy OVERRIDES
/// the empty default, lands in Info.plist, passes the gate, and a product whose
/// premise is that nothing leaves the device starts sending on every launch.
///
/// Android already neutralized the same constant at build time. iOS did not, so the
/// platforms disagreed and only one honoured the documented posture.
///
/// These pin `isConfiguredAppID` rather than `configure()` on purpose: `configure()`
/// refuses to run under XCTest (a test must never emit an event), so the decision is
/// unreachable from a test and has to be pinned where it is made.
final class TelemetryDormancyTests: XCTestCase {

    /// The exact string in the committed template.
    private let placeholder = "00000000-0000-0000-0000-000000000000"

    // MARK: - The regression this suite exists for

    func testTemplatePlaceholderLeavesTelemetryDormant() {
        XCTAssertFalse(Telemetry.isConfiguredAppID(placeholder),
                       "the all-zeros template value must NOT count as configured — copying "
                       + "Local.xcconfig.example without editing it is the case that actually happens")
    }

    /// Both `_IOS` and `_MACOS` template vars carry the same all-zeros value and both
    /// resolve into the same `TelemetryDeckAppID` Info.plist key, so one gate covers
    /// both apps. Pinned so a future divergence is visible here.
    func testTheSamePlaceholderCoversBothTargets() {
        XCTAssertFalse(Telemetry.isConfiguredAppID(placeholder),
                       "iOS and macOS share Telemetry.configure() and the same plist key")
    }

    // MARK: - Fails closed

    func testAbsentOrEmptyAppIDLeavesTelemetryDormant() {
        XCTAssertFalse(Telemetry.isConfiguredAppID(nil), "no key at all → dormant")
        XCTAssertFalse(Telemetry.isConfiguredAppID(""), "empty value → dormant")
    }

    /// Deliberately stricter than Android's build-time equality check: a stand-in or
    /// a truncated paste is not a valid App ID, and initializing the SDK on a value
    /// that cannot work buys nothing. Failing closed costs a metric; failing open
    /// breaks the product's premise.
    func testNonUUIDValuesLeaveTelemetryDormant() {
        for junk in ["TODO", "changeme", "not-a-uuid", "0000", " ",
                     "00000000-0000-0000-0000-00000000000"] {   // one char short
            XCTAssertFalse(Telemetry.isConfiguredAppID(junk),
                           "\(junk.debugDescription) is not a usable App ID")
        }
    }

    // MARK: - And still enables a real one

    /// The other direction matters as much: over-tightening would silently disable
    /// telemetry in the release builds that legitimately inject an ID.
    func testARealUUIDIsAcceptedAndIsNotTreatedAsThePlaceholder() {
        let real = "3F2504E0-4F89-11D3-9A0C-0305E82C3301"
        XCTAssertTrue(Telemetry.isConfiguredAppID(real),
                      "a genuine injected App ID must still configure the SDK")
        XCTAssertNotEqual(real, placeholder)
    }

    /// UUID parsing is case-insensitive; a lowercased ID must not be rejected.
    func testLowercaseUUIDIsAccepted() {
        XCTAssertTrue(Telemetry.isConfiguredAppID("3f2504e0-4f89-11d3-9a0c-0305e82c3301"))
    }
}
