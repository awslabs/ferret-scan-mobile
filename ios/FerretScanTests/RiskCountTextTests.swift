// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// The counts on Home's risk cards, which sit two to a row on a phone.
///
/// Found on a real iPhone with 2,923 findings: "H 1,183" broke across two lines, the
/// letter above the number. The card now picks a layout that fits and shortens a count
/// only as the last resort. The layout is SwiftUI's (`ViewThatFits`, in HomeView); these
/// pin the two ways a count is written, with the region fixed so the host's does not
/// decide the result.
final class RiskCountTextTests: XCTestCase {

    private let us = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")

    func testACountIsWrittenInFullWithItsThousandsGrouped() {
        XCTAssertEqual(RiskCountText.exact(0, locale: us), "0")
        XCTAssertEqual(RiskCountText.exact(705, locale: us), "705")
        XCTAssertEqual(RiskCountText.exact(1183, locale: us), "1,183")
        XCTAssertEqual(RiskCountText.exact(1_234_567, locale: us), "1,234,567")
    }

    /// The grouping follows the region, as the total inside the donut already does.
    func testTheGroupingFollowsTheRegion() {
        XCTAssertEqual(RiskCountText.exact(1183, locale: de), "1.183")
    }

    func testTheShortFormAbbreviatesThousandsAndMillions() {
        XCTAssertEqual(RiskCountText.compact(1183, locale: us), "1.2K")
        XCTAssertEqual(RiskCountText.compact(123_456, locale: us), "123K")
        XCTAssertEqual(RiskCountText.compact(1_234_567, locale: us), "1.2M")
    }

    /// Below a thousand there is nothing to shorten, so the short form must be the
    /// number itself: "705", never "0.7K".
    func testACountBelowAThousandIsNeverAbbreviated() {
        for count in [0, 7, 99, 705, 999] {
            XCTAssertEqual(RiskCountText.compact(count, locale: us),
                           RiskCountText.exact(count, locale: us), "\(count)")
        }
    }

    /// The short form exists to take less room. Where a region has no abbreviation for
    /// thousands (German writes the number out), it must at least not take more.
    func testTheShortFormIsNeverLongerThanTheFullOne() {
        for locale in [us, de] {
            for count in [0, 705, 999, 1000, 1183, 12_345, 123_456, 1_234_567] {
                XCTAssertLessThanOrEqual(RiskCountText.compact(count, locale: locale).count,
                                         RiskCountText.exact(count, locale: locale).count,
                                         "\(count) in \(locale.identifier)")
            }
        }
    }
}
