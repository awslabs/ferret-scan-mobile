// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import SwiftUI
@testable import FerretScan

// The places list is the iPhone's (PlacesListView.swift); the Mac has a pane of its own.
#if os(iOS)
/// A row of the places list at an accessibility text size.
///
/// Found by looking at Settings on the iPhone simulator at the second accessibility text
/// size (2026-12-11). A row's button stayed beside the row's text, and neither had the
/// room: "iCloud Drive" was drawn as "iCloud Dr…", and "Remove" was split over two lines.
/// The row's icon, in a column 28 points wide, had grown as far as the text.
///
/// How the row is drawn is the view's, and no unit test sees it: the pictures are on the
/// pull request. These pin the three choices the view reads.
@MainActor
final class PlaceRowTextSizeTests: XCTestCase {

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
    func testTheButtonGoesUnderTheTextAtAnAccessibilitySizeOnly() {
        for size in standardSizes {
            XCTAssertFalse(PlacesListView.buttonGoesUnderTheText(at: size), "\(size)")
        }
        for size in accessibilitySizes {
            XCTAssertTrue(PlacesListView.buttonGoesUnderTheText(at: size), "\(size)")
        }
    }

    /// One line at a standard size, as it was. No limit at an accessibility size, where
    /// one line cuts the name of a folder the user chose.
    func testTheNameHasOneLineAtAStandardSizeAndNoLimitAtAnAccessibilitySize() {
        for size in standardSizes {
            XCTAssertEqual(PlacesListView.titleLineLimit(at: size), 1, "\(size)")
        }
        for size in accessibilitySizes {
            XCTAssertNil(PlacesListView.titleLineLimit(at: size), "\(size)")
        }
    }

    /// The icon grows through every standard size, as it did, and no further: at the
    /// second accessibility size it reached the row's text.
    func testTheIconGrowsThroughEveryStandardSizeAndNoFurther() {
        for size in standardSizes {
            XCTAssertLessThanOrEqual(size, PlacesListView.largestIconSize, "\(size)")
        }
        for size in accessibilitySizes {
            XCTAssertGreaterThan(size, PlacesListView.largestIconSize, "\(size)")
        }
    }
}
#endif
