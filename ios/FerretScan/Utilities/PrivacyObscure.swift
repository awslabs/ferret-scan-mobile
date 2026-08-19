// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Screen-capture / app-switcher privacy cover. Sheets and full-screen covers are
/// hosted ABOVE ContentView's own obscuring overlay, so any screen that can show
/// revealed sensitive values needs its own cover for when the app leaves the
/// foreground (iOS snapshots for the app switcher during `.inactive`). Opaque and
/// non-animated so it is guaranteed present before the snapshot is taken.
#if os(iOS)
private struct PrivacyObscure: ViewModifier {
    let icon: String
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.overlay {
            if scenePhase != .active {
                ZStack {
                    Color(.systemBackground)
                    Image(systemName: icon)
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                }
                .ignoresSafeArea()
            }
        }
    }
}
#endif

extension View {
    /// Cover this view with an opaque screen when the app is not active, so
    /// revealed sensitive values never reach the app-switcher snapshot.
    ///
    /// macOS: deliberately a NO-OP (docs/macos-design.md §5.2). There is no
    /// app-switcher snapshot to protect, windows stay visible while inactive
    /// (blanking on every focus loss would be hostile), and the protections
    /// that replace this are re-mask-on-deactivate (AppLifecycle) plus
    /// `NSWindow.sharingType = .none` on value-bearing windows.
    @ViewBuilder
    func privacyObscure(icon: String = "shield.lefthalf.filled") -> some View {
        #if os(iOS)
        modifier(PrivacyObscure(icon: icon))
        #else
        self
        #endif
    }
}
