// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UniformTypeIdentifiers

/// A SwiftUI wrapper around UIDocumentPickerViewController in folder mode.
///
/// iOS apps cannot roam the filesystem; the user must explicitly grant access
/// to a folder. The picker returns a *security-scoped* URL — the app must call
/// `startAccessingSecurityScopedResource()` before touching its contents and
/// balance it with a `stop`. We hand the granted URL back to the caller.
struct FolderPicker: UIViewControllerRepresentable {
    /// Where the picker opens. nil means wherever the user last was. Apple documents
    /// `directoryURL` as the picker "tries to start at the specified directory", so this
    /// is a hint, never a grant: the user still confirms the folder, and a hint the
    /// picker cannot honor just leaves it at its default location.
    var startingAt: URL? = nil
    /// Called with the folder the user picked (nil if cancelled).
    var onPick: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.allowsMultipleSelection = false
        picker.directoryURL = startingAt
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL?) -> Void
        init(onPick: @escaping (URL?) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            onPick(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick(nil)
        }
    }
}

/// The places a first-run user most likely wants scanned, offered as tiles that open
/// the picker there (issue #78).
///
/// WHAT THIS IS NOT: discovery. An iOS app has no API, permission or entitlement that
/// reaches Downloads, iCloud Drive or "On My iPhone" without the user picking the folder
/// in the system picker, and the only thing a tile can do is open that picker pointed
/// at the right place. Each tile also says where to look, so when the picker cannot
/// honor the hint (Apple documents no URL for a location the app cannot read; the
/// iCloud Drive path below is the well-known one, not a documented one) the user is one
/// navigation away, not stuck.
enum SuggestedLocation: String, CaseIterable, Identifiable {
    case downloads
    case iCloudDrive
    case onMyDevice

    var id: String { rawValue }

    /// iCloud Drive's root as the Files app shows it. Not documented by Apple; used only
    /// as a `directoryURL` hint, which the picker is documented to ignore when it cannot
    /// show it. Grants nothing by itself.
    private static let cloudDocs = URL(
        fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs",
        isDirectory: true)

    /// The picker's starting hint, or nil when the location has no addressable URL
    /// (the local "On My iPhone" provider), in which case the picker opens where the
    /// user last was and `hint` does the guiding.
    var startingURL: URL? {
        switch self {
        case .downloads: return Self.cloudDocs.appendingPathComponent("Downloads", isDirectory: true)
        case .iCloudDrive: return Self.cloudDocs
        case .onMyDevice: return nil
        }
    }

    var title: String {
        switch self {
        case .downloads: return "Downloads"
        case .iCloudDrive: return "iCloud Drive"
        case .onMyDevice: return "On My \(Self.deviceWord)"
        }
    }

    var icon: String {
        switch self {
        case .downloads: return "arrow.down.circle"
        case .iCloudDrive: return "icloud"
        case .onMyDevice: return "iphone"
        }
    }

    /// Where to find it in the picker, said the way the Files app says it.
    var hint: String {
        switch self {
        case .downloads:
            return "Safari saves downloads to iCloud Drive → Downloads, or On My \(Self.deviceWord) → Downloads."
        case .iCloudDrive:
            return "Browse → iCloud Drive, then open the folder to scan."
        case .onMyDevice:
            return "Browse → On My \(Self.deviceWord), then open the folder to scan."
        }
    }

    /// "iPhone" or "iPad", matching the Files app's "On My iPhone" / "On My iPad".
    private static var deviceWord: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }
}
