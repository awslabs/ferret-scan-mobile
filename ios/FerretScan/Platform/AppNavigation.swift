// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The app's three top-level areas. iOS renders them as a tab bar
/// (RootTabView); macOS as a NavigationSplitView sidebar (MacRootView). Same
/// vocabulary, platform-idiomatic shells (SPEC §5: idiom may differ, the
/// feature surface may not).
enum AppTab: Hashable {
    case home, scan, insights
}

/// A pending action handed to the Scan area (from Home's launch tiles, an iOS
/// home-screen Quick Action, or the Mac's menu bar / Dock menu commands).
enum ScanIntent: Equatable {
    case pickFolder, pickPhotos, openDashboard, rescanLastFolder
}
