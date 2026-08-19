// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The app's top-level areas — three on iOS, four on macOS, which adds Photos as
/// a sibling of the file scan. iOS renders them as a tab bar
/// (RootTabView); macOS as a NavigationSplitView sidebar (MacRootView). Same
/// vocabulary, platform-idiomatic shells (SPEC §5: idiom may differ, the
/// feature surface may not).
enum AppTab: Hashable {
    case home, scan, insights
    /// macOS ONLY: the photo scan is a sidebar SECTION on the desktop, a sibling
    /// of `scan`, so it gets the main window's toolbar (reveal / overflow) and
    /// in-window push navigation — the same chrome as the file scan. iOS reaches
    /// the same flow as a sheet from the Scan tab and never selects this case.
    case photos
}

/// A pending action handed to the Scan area (from Home's launch tiles, an iOS
/// home-screen Quick Action, or the Mac's menu bar / Dock menu commands).
enum ScanIntent: Equatable {
    case pickFolder, pickPhotos, openDashboard, rescanLastFolder
}
