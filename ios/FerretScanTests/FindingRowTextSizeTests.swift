// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import SwiftUI
@testable import FerretScan

/// A closed finding row at an accessibility text size.
///
/// Found by looking at All Findings on the iPhone simulator at the largest text size
/// (2026-12-10). The level badge stayed beside the row's text and left it about a third
/// of the row: "GPS Location" was drawn as "GPS Lo-catio-n", and a 67-character file
/// name took 20 lines of caption. The row's icon, in a column 24 points wide, had grown
/// until it touched the value's first dot.
///
/// How the row is drawn is the view's, and no unit test sees it: the pictures are on the
/// pull request. These pin the two choices the view reads, in the iOS bundle and the Mac
/// bundle.
@MainActor
final class FindingRowTextSizeTests: XCTestCase {

    private let standardSizes: [DynamicTypeSize] =
        [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
    private let accessibilitySizes: [DynamicTypeSize] =
        [.accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5]

    /// The two lists above are every text size there is, so a size added later fails
    /// here and is not left out of the tests below without anyone noticing.
    func testEveryTextSizeIsInOneOfTheTwoLists() {
        XCTAssertEqual(Set(standardSizes + accessibilitySizes), Set(DynamicTypeSize.allCases))
    }

    /// Under the text at the five accessibility sizes. Beside it at the seven standard
    /// ones, where the row is as it was.
    func testTheBadgesGoUnderTheTextAtAnAccessibilitySizeOnly() {
        for size in standardSizes {
            XCTAssertFalse(FindingRow.badgesGoUnderTheText(at: size), "\(size)")
        }
        for size in accessibilitySizes {
            XCTAssertTrue(FindingRow.badgesGoUnderTheText(at: size), "\(size)")
        }
    }

    /// The icon grows through every standard size, as it did, and stops before the
    /// largest size, where it touched the text.
    func testTheIconStopsGrowingAtAnAccessibilitySizeBelowTheLargest() {
        for size in standardSizes {
            XCTAssertLessThan(size, FindingRow.largestIconSize, "\(size)")
        }
        XCTAssertLessThan(FindingRow.largestIconSize, .accessibility5)
    }
}
