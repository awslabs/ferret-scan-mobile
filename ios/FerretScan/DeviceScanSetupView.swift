// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import SwiftUI

/// "Where should Ferret Scan look?": the places screen (issue #78, part 2).
///
/// Shown ONCE by itself, on first launch (RootTabView), because a first-time user who
/// skipped it would otherwise meet a scan screen with nothing to scan. After that it opens
/// only when the user asks: Scan My Device while no place is allowed, "Manage places" on
/// the Places card, "Change what's scanned" after a scan. Settings shows the same list
/// inline. Home therefore still has one call to action in every state: the screen is a
/// way to answer it, never a second one.
///
/// It asks for each place once and says why, because each is a genuine grant and a user
/// who does not understand a permission prompt denies it. Allow opens iOS's own Files
/// screen on that place; nothing outside the app's container is readable without that one
/// confirmation (developer.apple.com/documentation/uikit/providing-access-to-directories),
/// which is the whole reason this screen exists.
struct DeviceScanSetupView: View {
    /// Set when the screen was opened to START a scan (Scan My Device with nothing
    /// allowed yet): it then offers Start Scan as soon as a place is allowed. Nil when it
    /// was opened to look at or change the places.
    private let onStart: (() -> Void)?

    @StateObject private var model: PlacesModel
    @Environment(\.dismiss) private var dismiss

    init(settings: ScanSettings, onStart: (() -> Void)? = nil) {
        self.onStart = onStart
        _model = StateObject(wrappedValue: PlacesModel(settings: settings))
    }

    var body: some View {
        List {
            Section {
                header
            }
            Section {
                PlacesListView(model: model, showsAllowEverything: false,
                               showsAutoMapped: false)
            } footer: {
                PlacesFootnote(model: model)
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .placesFlow(model)
        // Seen is seen, however it was closed (Skip for now, Done, Start Scan, a swipe
        // down): the first-launch offer has done its job, so it is not made again.
        .onDisappear { PlacesFlow.markSetupShown(defaults: .standard) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where should Ferret Scan look?")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            // The device word, never a literal "iPhone": the app ships on iPad too
            // (DeviceNeutralCopyTests).
            Text("Allow each place once. Ferret Scan remembers it and asks again only if access is lost. Nothing leaves your \(PlaceKind.deviceWord).")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
    }

    // MARK: - Bottom bar

    /// One prominent action at a time. Opened to start a scan, that is Start Scan once
    /// anything is allowed; otherwise it is Allow everything while there is something
    /// left to ask. The way out is always there, so the screen never traps anyone.
    private var bottomBar: some View {
        PlacesSetupBar {
            if let onStart = onStart, model.hasAnySource {
                Button {
                    dismiss()
                    onStart()
                } label: {
                    Text("Start Scan")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("StartDeviceScan")
                if model.canAllowMore {
                    allowEverythingButton
                        .buttonStyle(.bordered)
                }
            } else if model.canAllowMore {
                allowEverythingButton
                    .buttonStyle(.borderedProminent)
            }
            Button(dismissTitle) {
                PlacesFlow.markSetupShown(defaults: .standard)
                dismiss()
            }
            .font(.subheadline)
            .accessibilityIdentifier("PlacesSetupDismiss")
        }
    }

    private var allowEverythingButton: some View {
        Button {
            model.allowEverything()
        } label: {
            Text("Allow everything")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .accessibilityIdentifier("AllowEverything")
    }

    /// "Skip for now" while nothing is allowed; "Done" once something is, on a screen
    /// opened to look at the places. Opened to start a scan it stays "Skip for now",
    /// because its way forward is Start Scan.
    private var dismissTitle: String {
        // User-allowed only: the app's own folder is covered without an answer, and
        // "Done" on a screen where the user answered nothing would misreport a skip.
        (onStart == nil && PlacesFlow.userAllowedCount(photos: model.photos,
                                                       places: model.places) > 0)
            ? "Done" : "Skip for now"
    }
}

/// The bar at the bottom of the places screen: its buttons, one under the other, on the
/// bar's material from one edge of the screen to the other.
///
/// The width is the bar's own. It used to come from the widest button in it, and Start
/// Scan and Allow everything are as wide as the screen. With only the way out left
/// (nothing more to allow, on a screen opened to look at the places) the bar was as wide
/// as the word "Done", a pale box around that word with the screen showing on both
/// sides of it. Seen on the iPhone simulator (2026-12-11).
///
/// A view of its own, and not private, so that a test can measure it: the width is drawn
/// by the layout, and no test of the screen's text or buttons sees it
/// (PlacesSetupBarTests).
struct PlacesSetupBar<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 10) {
            content
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(.bar)
    }
}
#endif
