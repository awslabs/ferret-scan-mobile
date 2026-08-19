// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// The one file where SharedUI's iOS-vs-macOS chrome differences live
// (docs/macos-design.md §2.2). Every view that compiles into both app targets
// uses these `ferret*` mappings instead of naming an iOS-only modifier, color,
// or toolbar placement — so a shared view has exactly zero `#if os()` in it.

// MARK: - View modifiers

extension View {
    /// `.insetGrouped` list chrome on iOS; the Mac's inset style with
    /// alternating row backgrounds (the desktop grouped-list idiom).
    @ViewBuilder
    func ferretListStyle() -> some View {
        #if os(iOS)
        listStyle(.insetGrouped)
        #else
        listStyle(.inset)
        #endif
    }

    /// Inline navigation titles are an iOS concept; macOS window titles need
    /// no display mode.
    @ViewBuilder
    func ferretInlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Half-height sheet detents (iOS); macOS sheets are window-modal and
    /// size to fit.
    @ViewBuilder
    func ferretMediumDetents() -> some View {
        #if os(iOS)
        presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        #else
        self
        #endif
    }

    /// `fullScreenCover` does not exist on macOS — the same surface presents
    /// as a window-modal sheet there (docs/macos-design.md §4).
    @ViewBuilder
    func ferretFullScreenCover<C: View>(isPresented: Binding<Bool>,
                                        @ViewBuilder content: @escaping () -> C) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented, content: content)
        #endif
    }

    @ViewBuilder
    func ferretFullScreenCover<Item: Identifiable, C: View>(
        item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> C) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, content: content)
        #else
        sheet(item: item, content: content)
        #endif
    }

    /// The document list's always-visible search field (iOS pins it in the
    /// navigation bar drawer; macOS uses the standard toolbar search field).
    @ViewBuilder
    func ferretPinnedSearchable(text: Binding<String>, prompt: String) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .always),
                   prompt: prompt)
        #else
        searchable(text: text, prompt: prompt)
        #endif
    }
}

// MARK: - Settings affordance

/// The toolbar Settings entry: iOS presents the Settings sheet via the binding;
/// macOS opens the app's standard Settings scene (⌘,) — there is no dismissal
/// moment there, so the silent settings-change rescan is driven by a debounced
/// onChange in the Mac shell instead (docs/macos-design.md §4 §2.0).
struct FerretSettingsButton: View {
    @Binding var showingSettings: Bool

    var body: some View {
        #if os(macOS)
        SettingsLink { Image(systemName: "gearshape") }
        #else
        Button { showingSettings = true } label: { Image(systemName: "gearshape") }
        #endif
    }
}

extension View {
    /// Grouped form chrome on macOS (Settings scene); default elsewhere.
    @ViewBuilder
    func ferretFormStyle() -> some View {
        #if os(macOS)
        formStyle(.grouped)
        #else
        self
        #endif
    }
}

// MARK: - Toolbar placements

extension ToolbarItemPlacement {
    /// `.topBarLeading` / the Mac toolbar's navigation area.
    static var ferretLeading: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    /// `.topBarTrailing` / the Mac toolbar's primary action area.
    static var ferretTrailing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }

    /// `.bottomBar` has no macOS equivalent; those controls join the toolbar.
    static var ferretBottomBar: ToolbarItemPlacement {
        #if os(iOS)
        .bottomBar
        #else
        .automatic
        #endif
    }
}

// MARK: - Semantic colors

// UIKit's dynamic system colors have no direct AppKit twins; these mappings
// keep the shared views' visual hierarchy (window < grouped background < card)
// legible in light and dark on both platforms.
extension Color {
    /// `Color(.systemBackground)` — opaque window/screen background. Also the
    /// privacy-cover fill on iOS.
    static var ferretBackground: Color {
        #if os(iOS)
        Color(.systemBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    /// `Color(.systemGroupedBackground)` — the scroll surface behind cards.
    static var ferretGroupedBackground: Color {
        #if os(iOS)
        Color(.systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    /// `Color(.secondarySystemGroupedBackground)` — card/tile fill.
    static var ferretCardBackground: Color {
        #if os(iOS)
        Color(.secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    /// `Color(.systemGray)` — the LOW-band dot in donut/chips.
    static var ferretGray: Color {
        #if os(iOS)
        Color(.systemGray)
        #else
        Color(nsColor: .systemGray)
        #endif
    }

    /// `Color(.systemGray4)` — muted fills (skipped bar segment, placeholders).
    static var ferretGray4: Color {
        #if os(iOS)
        Color(.systemGray4)
        #else
        Color.gray.opacity(0.45)
        #endif
    }

    /// `Color(.systemGray5)` — track/ring backgrounds (gauge track, empty donut).
    static var ferretGray5: Color {
        #if os(iOS)
        Color(.systemGray5)
        #else
        Color.gray.opacity(0.3)
        #endif
    }

    /// `Color(.systemGray6)` — unselected chip fill.
    static var ferretGray6: Color {
        #if os(iOS)
        Color(.systemGray6)
        #else
        Color.gray.opacity(0.15)
        #endif
    }
}

// MARK: - Images

#if canImport(UIKit)
import UIKit
/// The platform's bitmap image type (photo thumbnails/viewer).
typealias PlatformImage = UIImage

extension Image {
    init(platformImage: PlatformImage) { self.init(uiImage: platformImage) }
}

extension PlatformImage {
    /// A CGImage for Vision OCR, uniform across platforms.
    var cgImageCompat: CGImage? { cgImage }
}
#elseif canImport(AppKit)
import AppKit
typealias PlatformImage = NSImage

extension Image {
    init(platformImage: PlatformImage) { self.init(nsImage: platformImage) }
}

extension PlatformImage {
    var cgImageCompat: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}
#endif
