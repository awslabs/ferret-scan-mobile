// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Screen-capture / app-switcher privacy cover. Sheets and full-screen covers are
/// hosted ABOVE ContentView's own obscuring overlay, so any screen that can show
/// revealed sensitive values needs its own cover for when the app leaves the
/// foreground (iOS snapshots for the app switcher during `.inactive`). Opaque and
/// non-animated so it is guaranteed present before the snapshot is taken.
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

extension View {
    /// Cover this view with an opaque screen when the app is not active, so
    /// revealed sensitive values never reach the app-switcher snapshot.
    func privacyObscure(icon: String = "shield.lefthalf.filled") -> some View {
        modifier(PrivacyObscure(icon: icon))
    }
}
