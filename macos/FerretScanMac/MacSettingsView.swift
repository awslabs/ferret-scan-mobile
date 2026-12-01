// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// The Settings window's tabs.
enum MacSettingsTab: Hashable {
    /// Every option the iOS Settings sheet has: the shared SettingsView, unchanged.
    case general
    /// The places Scan My Mac covers (issue #78).
    case places
}

/// Which Settings tab is showing. Shared so that "Manage places…" in the main window can
/// open Settings ON the Places tab: `openSettings()` only opens the window, and the
/// window's TabView reads its selection from here.
final class MacSettingsRouter: ObservableObject {
    static let shared = MacSettingsRouter()

    @Published var tab: MacSettingsTab = .general
}

/// The standard macOS Settings scene (⌘,), as tabs. General is the shared SettingsView,
/// which compiles into the iOS sheet too, so the Mac-only Places pane is a tab of its own
/// beside it rather than a section inside it.
struct MacSettingsView: View {
    @ObservedObject var settings: ScanSettings
    @ObservedObject var places: MacPlacesStore
    /// The folders loaded in the main window (see SettingsView.currentFolders).
    var currentFolders: [URL] = []
    @ObservedObject private var router = MacSettingsRouter.shared

    var body: some View {
        TabView(selection: $router.tab) {
            SettingsView(settings: settings, currentFolders: currentFolders)
                .frame(minWidth: 560, minHeight: 620)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(MacSettingsTab.general)
            MacPlacesPane(settings: settings, places: places, currentFolders: currentFolders)
                .frame(minWidth: 560, minHeight: 520)
                .tabItem { Label("Places", systemImage: "folder") }
                .tag(MacSettingsTab.places)
        }
    }
}
