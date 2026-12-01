// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import AppKit

/// NSOpenPanel in folder mode: the Mac's door into folder access
/// (docs/macos-design.md §4 §2.1). Under the App Sandbox the panel is the powerbox: the
/// person's confirmation grants access to exactly that folder, with no permission prompt
/// of its own. The grant lives for this process; when "Remember folders" is on (the
/// default) ScanSettings keeps it across launches as a `.withSecurityScope` bookmark, and
/// it becomes one of the person's Places (issue #78).
///
/// Two uses of one panel:
/// - `pick` is "Scan a Folder" (button "Scan"): the folder is scanned now.
/// - `allow` is a Places row (button "Allow"): the panel opens AT the place, so allowing
///   Desktop or Documents is one click on the folder already shown.
///
/// Downloads is the exception and does not come through here when it is allowed from its
/// row: the App Sandbox has an entitlement for it (com.apple.security.files.downloads.read-only),
/// so macOS asks its own Files and Folders question on the first read, and the answer is
/// standing read-only access the person can turn off in System Settings > Privacy &
/// Security > Files and Folders (MacPlacesStore). Desktop and Documents have no such
/// entitlement under the sandbox and stay panel-granted
/// (developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox).
enum MacFolderPicker {
    static func pick(completion: @escaping (URL?) -> Void) {
        let panel = folderPanel()
        panel.prompt = "Scan"
        panel.message = "Choose a folder to scan for sensitive data. It is read on this Mac only."
        panel.begin { response in
            completion(response == .OK ? panel.url : nil)
        }
    }

    /// The panel for a Places row, opened at `directoryURL` with a single Allow button.
    ///
    /// `directoryURL` is a HINT: when that folder does not exist (iCloud Drive turned off,
    /// a deleted folder) the panel opens where it last was, and whatever the person then
    /// allows is recorded as what it really is (PlaceKind.infer), never as the row's place.
    /// Clicking Allow with nothing selected returns the folder shown, which is what makes
    /// "Allow" one click. No new folders: the panel grants, it does not create.
    static func allow(directoryURL: URL?, message: String, completion: @escaping (URL?) -> Void) {
        let panel = folderPanel()
        panel.canCreateDirectories = false
        if let directoryURL { panel.directoryURL = directoryURL }
        panel.prompt = "Allow"
        panel.message = message
        panel.begin { response in
            completion(response == .OK ? panel.url : nil)
        }
    }

    /// One folder: directories only, no files, a single selection.
    private static func folderPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        return panel
    }
}
