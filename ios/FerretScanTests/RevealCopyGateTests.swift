// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import SwiftUI
@testable import FerretScan

/// The copy action must hand out what the row is SHOWING, never what happens to be
/// in memory.
///
/// Why this needs its own suite: reveal is per-entry in the UI but per-FILE in the
/// model. `ScanViewModel.revealValues(for:)` re-scans the whole file with
/// `showMatch: true` and assigns the result for every finding in it, so after the
/// user reveals ONE finding every sibling in that file carries plaintext while still
/// rendering the mask and the label "Hidden". The context menu used to decide from
/// `!finding.matchText.isEmpty` — mere presence — and so offered "Copy Value" on a
/// row the UI was telling the user was hidden.
///
/// The realistic loss is not exotic: someone pastes what they believe is a mask into
/// a ticket, a chat or an email.
///
/// These assert the invariant through `copyPayload`/`copyLabel` because the copy
/// itself lives in a `.contextMenu` closure that XCTest cannot invoke. That is the
/// whole reason those two properties exist rather than the ternaries being inline.
@MainActor
final class RevealCopyGateTests: XCTestCase {

    private let raw = "jordan@example.com"
    private let mask = "j••••@e••••.com"

    /// A finding whose raw value IS materialized — the state every sibling in a
    /// partially-revealed file is in.
    private func materialized() -> Finding {
        Finding(type: "EMAIL", validator: "email", confidence: .medium,
                confidenceScore: 75, line: 1, masked: mask,
                matchText: raw, rationale: "looks like an email",
                verdict: "likely_real", ordinal: 0)
    }

    /// A finding that was never materialized (plain masked scan).
    private func maskedOnly() -> Finding {
        Finding(type: "EMAIL", validator: "email", confidence: .medium,
                confidenceScore: 75, line: 1, masked: mask,
                matchText: "", rationale: "looks like an email",
                verdict: "likely_real", ordinal: 0)
    }

    // MARK: - The regression this suite exists for

    /// THE case that was broken: raw value present, row NOT revealed.
    ///
    /// This is the assertion that fails if the gate reverts to `matchText`
    /// presence — every other test here passes under the old code too.
    func testMaterializedButUnrevealedRowCopiesTheMask() {
        let row = FindingRow(finding: materialized(), reveal: false)
        XCTAssertEqual(row.copyPayload, mask,
                       "a row rendering the mask must copy the mask even though the file "
                       + "has been materialized — this is the sibling-leak regression")
        XCTAssertFalse(row.copyPayload.contains(raw), "the plaintext must not reach the pasteboard")
    }

    /// The label has to agree with the payload, or the menu offers "Copy Value" and
    /// silently hands over a mask (or the reverse, which is the leak).
    func testMaterializedButUnrevealedRowLabelsItselfAsMasked() {
        let row = FindingRow(finding: materialized(), reveal: false)
        XCTAssertEqual(row.copyLabel, "Copy Masked Value")
    }

    // MARK: - The behaviour that must NOT regress in the other direction

    /// Over-correcting to "never copy raw" would silently break the feature, so pin
    /// the revealed case too.
    func testRevealedRowCopiesTheRawValue() {
        let row = FindingRow(finding: materialized(), reveal: true)
        XCTAssertEqual(row.copyPayload, raw, "a revealed row must still copy the real value")
        XCTAssertEqual(row.copyLabel, "Copy Value")
    }

    /// `reveal: true` with nothing materialized yet (async re-scan in flight) is not
    /// "showing raw" — there is no raw to show. It must not copy an empty string.
    func testRevealRequestedButNothingMaterializedCopiesTheMask() {
        let row = FindingRow(finding: maskedOnly(), reveal: true)
        XCTAssertEqual(row.copyPayload, mask,
                       "an in-flight reveal has no raw value yet; the mask is what is on screen")
        XCTAssertEqual(row.copyLabel, "Copy Masked Value")
    }

    /// The ordinary masked row.
    func testPlainMaskedRowCopiesTheMask() {
        let row = FindingRow(finding: maskedOnly(), reveal: false)
        XCTAssertEqual(row.copyPayload, mask)
        XCTAssertEqual(row.copyLabel, "Copy Masked Value")
    }
}
