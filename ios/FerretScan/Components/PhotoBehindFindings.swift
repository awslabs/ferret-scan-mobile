// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// The photo a results row is about, at the top of its findings.
//
// After a device scan a photo with findings is a row named "Photo 9 · 5 Dec 2026 at
// 14:03" in the shared results. A library photo has no name, and the number is only its
// place in the scan, so the row did not say which photo the findings were in (found on a
// real iPhone). The manual Scan Photos sheet has always shown the photo; the shared
// results screen, which is where a device scan's photos land, did not.
//
// The rule is the one that sheet uses: the photo is a picture OF the sensitive text, so
// it is drawn only while the row's values are revealed, and nothing is drawn from it
// before that (a blur would still be made of the sensitive pixels).

/// The words, here so the unit suite pins them in the iOS bundle and the Mac bundle.
enum PhotoPictureText {
    /// In place of the photo while the row's values are masked.
    static let hiddenTitle = "Photo hidden"

    /// Why, and how to see it: `verb` is what the pointer does on this platform.
    static func hiddenReason(verb: String = PhotoPictureText.revealVerb) -> String {
        "This photo shows the sensitive text itself. \(verb) Reveal to see it."
    }

    /// You click a Mac and tap a phone.
    static var revealVerb: String {
        #if os(macOS)
        return "Click"
        #else
        return "Tap"
        #endif
    }

    /// Above the pictures when the row stands for more than one photo, which happens
    /// when photos hold the same text: the row is keyed by that text.
    static func sharedRow(count: Int) -> String? {
        count > 1 ? "\(count) photos hold this same text, so they share this row." : nil
    }
}

/// The picture, or pictures, behind a photo row: shown while `revealed`, a placeholder
/// that draws nothing from the photo otherwise.
struct PhotoBehindFindings: View {
    let pictures: [PlatformImage]
    let revealed: Bool

    var body: some View {
        if revealed {
            VStack(spacing: 8) {
                if let note = PhotoPictureText.sharedRow(count: pictures.count) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                }
                ForEach(pictures.indices, id: \.self) { index in
                    ZoomablePhoto(image: pictures[index])
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("RowPhoto")
        } else {
            VStack(spacing: 10) {
                Image(systemName: "eye.slash.circle")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text(PhotoPictureText.hiddenTitle)
                    .font(.subheadline.bold())
                    .foregroundStyle(.secondary)
                Text(PhotoPictureText.hiddenReason())
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .accessibilityIdentifier("RowPhotoHidden")
        }
    }
}

/// One photo that can be pinched larger, as on the photo scan's own detail screen.
private struct ZoomablePhoto: View {
    let image: PlatformImage
    @State private var scale: CGFloat = 1

    var body: some View {
        Image(platformImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .scaleEffect(scale)
            #if os(macOS)
            // A trackpad magnify stays where it was left, so the text can be read.
            .gesture(MagnificationGesture()
                .onChanged { scale = min(max(1, $0), 6) })
            #else
            .gesture(MagnificationGesture()
                .onChanged { scale = max(1, $0) }
                .onEnded { _ in withAnimation { scale = 1 } })
            #endif
            .frame(maxWidth: .infinity)
            // A desktop window is far wider than a phone, and an uncapped picture would
            // push the findings under it out of sight.
            #if os(macOS)
            .frame(maxHeight: 240)
            .clipped()
            #endif
            .accessibilityLabel("Photo")
    }
}
