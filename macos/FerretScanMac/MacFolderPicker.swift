// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import AppKit

/// NSOpenPanel in folder mode — the Mac door into the same selectFolder flow
/// (docs/macos-design.md §4 §2.1). Under the App Sandbox the panel is the
/// powerbox: the user's selection grants access to exactly that folder with no
/// TCC prompt, which is the OS-enforced version of the app's no-standing-access
/// privacy model. The grant lives for this process; "Remember last folder"
/// (opt-in) persists it via a `.withSecurityScope` bookmark in ScanSettings.
enum MacFolderPicker {
    static func pick(completion: @escaping (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan"
        panel.message = "Choose a folder to scan for sensitive data. It is read on this Mac only."
        panel.begin { response in
            completion(response == .OK ? panel.url : nil)
        }
    }
}
