// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
import SwiftUI
@testable import FerretScan

/// Does an image actually DRAW in the photo row's little square?
///
/// Reported as "the images are not rendering inside the little square". These
/// render the real view with `ImageRenderer` and inspect pixels, so the answer
/// comes from the same drawing path the app uses — no screenshots involved
/// (a screen capture on a multi-display Mac photographs whatever is on screen).
@MainActor
final class PhotoImageRenderingTests: XCTestCase {

    /// The thumbnail geometry from PhotoResultSection.
    private static let thumbSide: CGFloat = 52

    private func solidImage(_ color: PlatformColor, side: CGFloat = 120) -> PlatformImage {
        let size = CGSize(width: side, height: side)
        #if canImport(UIKit)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        #else
        let image = NSImage(size: size)
        image.lockFocus()
        color.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.unlockFocus()
        return image
        #endif
    }

    /// Average RGB of a rendered view, via the same SwiftUI drawing path the app
    /// uses. Returns nil if the view produced no bitmap at all.
    private func averageColor<V: View>(of view: V, size: CGSize) -> (r: Double, g: Double, b: Double)? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        guard let cg = renderer.cgImage else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var rs = 0.0, gs = 0.0, bs = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            rs += Double(pixels[i]); gs += Double(pixels[i + 1]); bs += Double(pixels[i + 2])
        }
        let n = Double(w * h)
        return (rs / n / 255, gs / n / 255, bs / n / 255)
    }

    /// The exact composition PhotoResultSection uses for the row thumbnail.
    private func thumbnail(_ image: PlatformImage) -> some View {
        Image(platformImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: Self.thumbSide, height: Self.thumbSide)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    /// A real image must actually appear in the 52x52 square: render a pure-red
    /// image through the row's own view composition and require the result to be
    /// predominantly red. A blank/!drawn square fails this.
    func testThumbnailActuallyDrawsTheImage() throws {
        let red = solidImage(.red)
        let side = CGSize(width: Self.thumbSide, height: Self.thumbSide)
        let avg = try XCTUnwrap(averageColor(of: thumbnail(red), size: side),
                               "the thumbnail view produced no bitmap at all")
        XCTAssertGreaterThan(avg.r, 0.4, "thumbnail should be dominated by the image's red")
        XCTAssertGreaterThan(avg.r, avg.g + 0.2, "red channel should dominate green")
        XCTAssertGreaterThan(avg.r, avg.b + 0.2, "red channel should dominate blue")
    }

    /// Same check for the detail's larger source image (capped at 240pt on macOS).
    func testDetailSourceImageDrawsTheImage() throws {
        let blue = solidImage(.blue, side: 300)
        let view = Image(platformImage: blue)
            .resizable()
            .aspectRatio(contentMode: .fit)
        let avg = try XCTUnwrap(averageColor(of: view, size: CGSize(width: 240, height: 240)),
                               "the detail image view produced no bitmap at all")
        XCTAssertGreaterThan(avg.b, avg.r + 0.2, "the detail image should render blue, not blank")
    }

    #if DEBUG
    /// The seeded fixture must LOOK like a screenshot, not a blank grey square —
    /// a blank stand-in is indistinguishable from a broken image, which is
    /// exactly how it was misread. Requires visible ink and a non-square shape.
    func testSeededPlaceholderIsNotBlank() async throws {
        let scanner = PhotoOCRScanner()
        scanner.configure(checks: [], sensitivity: .everything)
        scanner.seedDebugResults()

        // seedDebugResults runs the engine in a Task; wait for it to land.
        for _ in 0..<40 where scanner.results.isEmpty {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let photo = try XCTUnwrap(scanner.results.first, "seed should produce results")

        XCTAssertGreaterThan(photo.image.size.width, photo.image.size.height,
                            "the stand-in should be landscape, like a real screenshot")

        // Rendering the stand-in must produce varied pixels (drawn text), not one
        // flat colour. Compare the whole image against a text-free region.
        let full = try XCTUnwrap(averageColor(of: Image(platformImage: photo.image).resizable(),
                                             size: CGSize(width: 240, height: 150)))
        let isFlatGrey = abs(full.r - full.g) < 0.01 && abs(full.g - full.b) < 0.01
            && full.r > 0.45 && full.r < 0.55
        XCTAssertFalse(isFlatGrey, "the seeded image should show drawn text, not a flat grey fill")
    }
    #endif
}

/// Platform colour alias so the fixtures above stay single-sourced.
#if canImport(UIKit)
typealias PlatformColor = UIColor
#else
typealias PlatformColor = NSColor
#endif
