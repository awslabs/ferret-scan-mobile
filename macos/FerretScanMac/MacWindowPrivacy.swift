// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import AppKit

/// Window capture exclusion — one of the two macOS replacements for iOS's
/// app-switcher privacy covers (docs/macos-design.md §5.2; the other is the
/// AppLifecycle re-mask on deactivate/lock/sleep).
///
/// `NSWindow.sharingType = .none` excludes the window's content from
/// other-process capture (ScreenCaptureKit / legacy window-capture APIs, screen
/// recording, screen sharing). HONEST SCOPE: user-initiated system screenshots
/// and live Mission Control thumbnails are NOT guaranteed excluded — behavior
/// is macOS-version-dependent and not an API contract; the privacy copy is
/// written from the empirical capture test, not from this comment.
private struct MacWindowPrivacy: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { view.window?.sharingType = .none }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { nsView.window?.sharingType = .none }
    }
}

extension View {
    /// Exclude this view's host window from other-process screen capture.
    /// Applied to every window that can render revealed values (main window,
    /// Dashboard, All Findings, photo viewer sheets ride their parent window).
    func macWindowPrivacy() -> some View {
        background(MacWindowPrivacy())
    }
}
