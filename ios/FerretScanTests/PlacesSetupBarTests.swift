// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import SwiftUI
@testable import FerretScan

// The places screen is the iPhone's (DeviceScanSetupView.swift).
#if os(iOS)
/// The bar at the bottom of "Where should Ferret Scan look?".
///
/// Found by looking at the screen on the iPhone simulator with nothing left to allow
/// (2026-12-11): the bar held only "Done" and was as wide as that word. The bar took its
/// width from the widest button in it, and no test of the screen's text or buttons sees a
/// width, so this one measures it: the bar is laid out by itself, in the space of a
/// phone's screen, and asked how wide it is.
@MainActor
final class PlacesSetupBarTests: XCTestCase {

    /// The space the bar is offered: a phone's screen, in points.
    private let screen = CGSize(width: 390, height: 844)

    private func width<Bar: View>(of bar: Bar) -> CGFloat {
        UIHostingController(rootView: bar).sizeThatFits(in: screen).width
    }

    /// With only the way out in it, the state in which the bar was narrow.
    func testTheBarIsAsWideAsTheScreenWithOnlyTheWayOutInIt() {
        let bar = PlacesSetupBar {
            Button("Done") {}
        }
        XCTAssertEqual(width(of: bar), screen.width, accuracy: 1)
    }

    /// With a button as wide as the screen in it, as it always was.
    func testTheBarIsAsWideAsTheScreenWithAWideButtonInIt() {
        let bar = PlacesSetupBar {
            Button {} label: {
                Text("Allow everything").frame(maxWidth: .infinity)
            }
            Button("Skip for now") {}
        }
        XCTAssertEqual(width(of: bar), screen.width, accuracy: 1)
    }

    /// The measure itself: the bar as it was, with no width of its own, is as wide as
    /// the word in it. If this stops holding, the two tests above prove nothing.
    func testTheBarAsItWasIsAsWideAsTheWordInIt() {
        let asItWas = VStack(spacing: 10) {
            Button("Done") {}
        }
        .padding()
        .background(.bar)
        XCTAssertLessThan(width(of: asItWas), screen.width / 2)
    }
}
#endif
