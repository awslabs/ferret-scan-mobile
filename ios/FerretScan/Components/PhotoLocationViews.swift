// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import SwiftUI
import UIKit

// The photos that store where they were taken, as pictures. What counts, the words and
// the rule for a hidden picture are decided in PhotoLocation.swift, where they are
// unit-tested; this lays them out and asks the photo library for the pictures.
//
// iOS only: the list is fed by the device scan's photo-library pass, which the Mac
// does not have.

/// The list the scan details screen opens from "N of M photos store where they were
/// taken": a grid of the photos themselves, each with the day it was taken. Tapping one
/// opens it.
///
/// It was a list of labels ("Photo 9 · 5 Dec 2026 at 14:03"), and a library photo has
/// no name: the number is its place in the scan, so the row said nothing about which
/// photo it was (found on a real iPhone). The picture is what identifies a photo.
///
/// The app holds no copy of these pictures. Each cell asks the photo library for its
/// own when it comes on screen, so a list of thousands costs what is visible. No
/// coordinate is shown; the scan does not keep them.
///
/// A photo that also has findings shows the sensitive text, so it stays hidden here as
/// on the other photo screens, until the user opens it and asks. What they asked to see
/// is forgotten when the list closes or the app leaves the foreground.
struct PhotoLocationsSheet: View {
    let photos: [LocatedPhoto]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// The photos with findings the user asked to see, by `LocatedPhoto.id`.
    @State private var revealed: Set<String> = []
    @State private var viewing: LocatedPhoto?

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 3)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(photos) { photo in
                        Button {
                            viewing = photo
                        } label: {
                            PhotoLocationCell(
                                photo: photo,
                                showsPicture: PhotoLocation.showsPicture(of: photo, revealed: revealed))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("PhotoLocationCell")
                    }
                }
                .padding(.horizontal, 3)
                .padding(.top, 8)

                Text(PhotoLocationText.listFooter)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .background(Color.ferretGroupedBackground)
            .navigationTitle(PhotoLocationText.title)
            .ferretInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fullScreenCover(item: $viewing) { photo in
                PhotoLocationViewer(photo: photo, revealed: $revealed)
            }
        }
        // Leaving the foreground re-hides what was shown, before iOS takes the picture
        // of the app for the switcher (the trigger AppLifecycle uses for revealed values).
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.willResignActiveNotification)) { _ in
            revealed = []
        }
        .photoLocationPrivacyCover(active: scenePhase == .active)
    }
}

/// One photo in the grid: its picture, or the reason there is none, and its day.
private struct PhotoLocationCell: View {
    let photo: LocatedPhoto
    let showsPicture: Bool
    @State private var thumbnail: UIImage?
    @State private var unavailable = false

    /// Asked for at three times the cell's smallest width, enough for any screen.
    private static let side: CGFloat = 312

    var body: some View {
        VStack(spacing: 4) {
            Color.secondary.opacity(0.12)
                .aspectRatio(1, contentMode: .fit)
                .overlay { picture }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Text(PhotoLocationText.day(photo.taken))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PhotoLocationText.cellLabel(for: photo, showsPicture: showsPicture))
        .accessibilityAddTraits(.isButton)
        .task(id: showsPicture) {
            // A hidden photo is not asked for at all, and one hidden again is let go.
            guard showsPicture else {
                thumbnail = nil
                return
            }
            guard thumbnail == nil else { return }
            let loaded = await PhotoLibraryAccess.thumbnail(
                forAssetWithIdentifier: photo.assetIdentifier, side: Self.side)
            thumbnail = loaded
            unavailable = loaded == nil
        }
    }

    @ViewBuilder
    private var picture: some View {
        if !showsPicture {
            Image(systemName: "eye.slash")
                .font(.title3)
                .foregroundStyle(.secondary)
        } else if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                .scaledToFill()
        } else if unavailable {
            Image(systemName: "photo")
                .font(.title3)
                .foregroundStyle(.secondary)
        } else {
            ProgressView()
        }
    }
}

/// One photo, full screen, opened from the grid.
private struct PhotoLocationViewer: View {
    let photo: LocatedPhoto
    @Binding var revealed: Set<String>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var image: UIImage?
    @State private var unavailable = false
    @State private var scale: CGFloat = 1

    /// The longer side, in pixels, the photo is asked for at: sharp on any iPhone or
    /// iPad screen, and bounded so a 48-megapixel original is not decoded whole.
    private static let maxSide: CGFloat = 2732

    private var showsPicture: Bool { PhotoLocation.showsPicture(of: photo, revealed: revealed) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if !showsPicture {
                    hidden
                } else if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .gesture(MagnificationGesture()
                            .onChanged { scale = max(1, $0) }
                            .onEnded { _ in withAnimation { scale = 1 } })
                        .accessibilityIdentifier("PhotoLocationPicture")
                    if photo.hasFindings { shownWithFindings }
                } else if unavailable {
                    Label(PhotoLocationText.unavailable, systemImage: "photo")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.ferretGroupedBackground)
            .navigationTitle(PhotoLocationText.dayAndTime(photo.taken))
            .ferretInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task(id: showsPicture) {
            guard showsPicture else {
                image = nil
                scale = 1
                return
            }
            guard image == nil else { return }
            let loaded = await PhotoLibraryAccess.picture(
                forAssetWithIdentifier: photo.assetIdentifier, maxSide: Self.maxSide)
            image = loaded
            unavailable = loaded == nil
        }
        .photoLocationPrivacyCover(active: scenePhase == .active)
    }

    /// In place of a photo that also has findings. Nothing here is drawn from the
    /// photo: a blur would still be made of the sensitive pixels.
    private var hidden: some View {
        VStack(spacing: 10) {
            Image(systemName: "eye.slash.circle")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text(PhotoLocationText.hiddenTitle)
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            Text(PhotoLocationText.hiddenReason)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button(PhotoLocationText.showButton) {
                revealed.insert(photo.id)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 6)
            .accessibilityIdentifier("PhotoLocationShow")
        }
        .accessibilityIdentifier("PhotoLocationHidden")
    }

    /// Under a shown photo that has findings: where its findings are, and a way to
    /// hide it again.
    private var shownWithFindings: some View {
        VStack(spacing: 8) {
            Text(PhotoLocationText.resultsNote(for: photo))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button(PhotoLocationText.hideButton) {
                revealed.remove(photo.id)
            }
            .accessibilityIdentifier("PhotoLocationHide")
        }
    }
}

private extension View {
    /// An opaque cover while the app is not in front, so the picture iOS takes for the
    /// app switcher shows none of the user's photos. These screens sit above the root's
    /// own cover, like the photo scan sheet, so they carry their own.
    func photoLocationPrivacyCover(active: Bool) -> some View {
        overlay {
            if !active {
                ZStack {
                    Color.ferretBackground
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                }
                .ignoresSafeArea()
            }
        }
    }
}
#endif
