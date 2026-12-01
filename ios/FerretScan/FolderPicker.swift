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
    /// picker cannot honor just leaves it at its default location. The places list
    /// passes `ScanPlace.reaskURL` (the folder itself, or `PlaceKind.startingURL`), and
    /// says where to look (`PlaceKind.hint`) for when the hint is not honored.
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
