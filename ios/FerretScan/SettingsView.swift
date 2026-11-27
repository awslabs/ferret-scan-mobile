// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Settings: pick which detectors run, plus scan options. Changes persist and
/// take effect on the next scan.
struct SettingsView: View {
    @ObservedObject var settings: ScanSettings
    /// The folders currently being scanned (if any). Used to persist their bookmarks
    /// when the user turns "Remember folders" on mid-session.
    var currentFolders: [URL] = []
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @State private var showingSources = false
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(selection: $settings.theme) {
                        ForEach(AppTheme.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    } label: {
                        Label("Appearance", systemImage: "circle.lefthalf.filled")
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Appearance")
                }

                #if os(macOS)
                Section {
                    Toggle(isOn: $settings.showDockBadge) {
                        Label("Show exposure badge on Dock icon", systemImage: "app.badge")
                    }
                    .onChange(of: settings.showDockBadge) { _ in
                        // Apply immediately. Off clears the badge; on shows the
                        // count again on the next badge refresh (scan/launch).
                        NotificationManager.clearBadge()
                    }
                } header: {
                    Text("Dock")
                } footer: {
                    Text("The badge shows your current active-findings count — the same number as Home's Overall card. Display only; turning it off changes nothing else.")
                }
                #endif

                Section {
                    #if os(iOS)
                    // The SOURCES themselves, above the options that qualify them.
                    //
                    // This section already held "Photos to scan" and "Remember last folder"
                    // — two settings ABOUT sources — with no way to change which folder is
                    // scanned or to grant Photos. The only route was Home. That gap bites
                    // hardest in the failure case: a user who DENIED Photos gets the "Open
                    // Settings to allow" link from the setup sheet, and Settings is the first
                    // place they look. Not a duplicate action — the same destination, reached
                    // from where configuration lives.
                    Button {
                        showingSources = true
                    } label: {
                        HStack {
                            Label("What's scanned", systemImage: "checklist")
                            Spacer()
                            Text(sourceSummary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        // Whole row tappable — `.plain`-style rows hit-test only opaque
                        // label content, and the Spacer here is most of the width.
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("WhatsScannedRow")
                    #endif
                    Toggle(isOn: $settings.recursive) {
                        Label("Include subfolders", systemImage: "arrow.down.forward.square")
                    }
                    Toggle(isOn: $settings.includeHidden) {
                        Label("Include hidden files", systemImage: "eye.slash")
                    }
                    // A Picker, not a toggle: "hide low-confidence findings" could only
                    // express two of the three useful answers, and the one most people
                    // want — high risk only — was not among them.
                    Picker(selection: $settings.sensitivity) {
                        ForEach(FindingSensitivity.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    } label: {
                        Label("Report", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    Text(settings.sensitivity.blurb)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    #if os(iOS)
                    // How much of the photo library "Scan My Device" covers. A Picker
                    // rather than a free number: the tradeoff is time and battery, and a
                    // few named steps make that legible where "how many photos?" would
                    // not. "All photos" is offered but not the default — a full-library
                    // OCR pass is minutes of Vision work on a real phone.
                    Picker(selection: $settings.photoScanLimit) {
                        Text("100 most recent").tag(100)
                        Text("200 most recent").tag(200)
                        Text("500 most recent").tag(500)
                        Text("1,000 most recent").tag(1000)
                        Text("All photos").tag(PhotoLibraryAccess.scanAllLimit)
                    } label: {
                        Label("Photos to scan", systemImage: "photo.stack")
                    }
                    .accessibilityIdentifier("PhotoScanLimit")
                    #endif
                    Toggle(isOn: Binding(
                        get: { settings.rememberLastFolder },
                        set: { on in
                            settings.rememberLastFolder = on
                            if on {
                                // Turned ON: save a bookmark for every folder already in
                                // use (if any) so they survive this session.
                                for url in currentFolders { settings.saveBookmark(for: url) }
                            } else {
                                settings.forgetBookmark()
                            }
                        }
                    )) {
                        Label("Remember folders", systemImage: "clock.arrow.circlepath")
                    }
                } header: {
                    Text("Scan Options")
                } footer: {
                    Text(settings.rememberLastFolder
                         ? "Folders you scan are re-opened automatically on launch, and Scan My Device covers all of them."
                         : "Each launch starts fresh — no folder access is kept between sessions.")
                }

                Section {
                    Toggle(isOn: $settings.saveScanHistory) {
                        Label("Save scan history", systemImage: "clock.arrow.2.circlepath")
                    }
                } header: {
                    Text("History")
                } footer: {
                    // Be explicit that this is about ON-DEVICE history only, so it's
                    // never mistaken for a telemetry control — anonymous usage stats
                    // are independent and always on (see Privacy in About).
                    Text(settings.saveScanHistory
                         ? "Scans are saved to Insights (on-device) so you can see trends over time. This is separate from anonymous usage statistics."
                         : "Scans are not saved — Insights and history stay empty, and nothing is written to disk. Anonymous usage statistics are unaffected.")
                }

                Section {
                    if AIVerifier.isAvailable {
                        Toggle(isOn: $settings.aiSecondOpinionEnabled) {
                            Label("AI second opinion", systemImage: "sparkles")
                        }
                    } else {
                        // Feature genuinely can't run here — show why, greyed out.
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("AI second opinion").foregroundStyle(.secondary)
                                Text(AIVerifier.capability.explanation)
                                    .font(.caption).foregroundStyle(.tertiary)
                            }
                        } icon: {
                            Image(systemName: "sparkles").foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text("On-Device AI")
                } footer: {
                    if AIVerifier.isAvailable {
                        #if os(macOS)
                        Text("When reviewing a file's revealed findings, ask Apple's on-device model for a second opinion. It runs entirely on your Mac, never leaves the device, and may raise a finding's risk — the scanner's result is always kept.")
                        #else
                        Text("When reviewing a file's revealed findings, ask Apple's on-device model for a second opinion. It runs entirely on your device, never leaves it, and may raise or lower a finding's risk — the scanner's result is always kept.")
                        #endif
                    }
                }

                Section {
                    Toggle(isOn: Binding(
                        get: { settings.reminderEnabled },
                        set: { on in
                            settings.reminderEnabled = on
                            if on {
                                NotificationManager.requestPermission()
                                NotificationManager.scheduleReminderIfNeeded(
                                    lastScanDate: settings.lastScanDate,
                                    intervalDays: settings.reminderDays)
                            } else {
                                NotificationManager.cancelReminder()
                            }
                        }
                    )) {
                        Label("Scan reminder", systemImage: "bell.badge")
                    }
                    if settings.reminderEnabled {
                        Picker(selection: Binding(
                            get: { settings.reminderDays },
                            set: { days in
                                settings.reminderDays = days
                                NotificationManager.scheduleReminderIfNeeded(
                                    lastScanDate: settings.lastScanDate,
                                    intervalDays: days)
                            }
                        )) {
                            Text("7 days").tag(7)
                            Text("14 days").tag(14)
                            Text("30 days").tag(30)
                        } label: {
                            Label("Remind after", systemImage: "calendar")
                        }
                    }
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("Get a reminder when you haven\u{2019}t scanned in a while.")
                }

                Section {
                    HStack {
                        Text("\(settings.enabledCount) of \(settings.allChecks.count) enabled")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Enable all") { settings.enableAll() }
                            .font(.caption)
                            .disabled(settings.disabledChecks.isEmpty)
                        Button("Disable all") { settings.disableAll() }
                            .font(.caption)
                            .disabled(settings.disabledChecks.count == settings.allChecks.count)
                    }
                } header: {
                    Text("Detectors")
                } footer: {
                    Text("Choose what Ferret Scan looks for. Turning off detectors you don’t need makes scans faster and quieter.")
                }

                Section {
                    ForEach(settings.allChecks, id: \.self) { check in
                        Toggle(isOn: Binding(
                            get: { settings.isEnabled(check) },
                            set: { settings.setEnabled(check, $0) }
                        )) {
                            HStack(spacing: 12) {
                                Image(systemName: CheckInfo.icon(check))
                                    .foregroundStyle(.tint)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(CheckInfo.title(check))
                                    let sub = CheckInfo.subtitle(check)
                                    if !sub.isEmpty {
                                        Text(sub)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }

                // INFORMATIONAL sections last. Everything above is something to
                // choose; these two are mostly things to read — Usage Statistics has
                // no control at all — so they sat between the detector list and the
                // scan options a user actually came here to change.
                //
                // The clipboard timeout travels with Privacy on purpose: it is the one
                // setting here, and separating it from the three privacy statements it
                // belongs with would trade one ordering problem for a worse grouping.
                Section {
                    #if os(macOS)
                    PrivacyInfoRow(
                        icon: "icloud.slash",
                        title: "On-device only",
                        detail: "Scanning runs entirely on your Mac. No file contents, paths, or findings are ever sent over the network.")
                    PrivacyInfoRow(
                        icon: "clock.arrow.circlepath",
                        title: "Nothing is kept",
                        detail: "Each file is copied, scanned, and deleted one at a time. Revealed values are re-masked the moment you switch to another app, lock the screen, or close the window.")
                    PrivacyInfoRow(
                        icon: "rectangle.on.rectangle.slash",
                        title: "Screen-capture protected",
                        detail: "Windows that can show revealed values are excluded from screen recording and screen sharing by other apps.")
                    #else
                    PrivacyInfoRow(
                        icon: "icloud.slash",
                        title: "On-device only",
                        detail: "Scanning runs entirely on your device. No file contents, paths, or findings are ever sent over the network.")
                    PrivacyInfoRow(
                        icon: "clock.arrow.circlepath",
                        title: "Nothing is kept",
                        detail: "Each file is copied, scanned, and deleted one at a time. Revealed values are re-masked the moment you leave or background.")
                    PrivacyInfoRow(
                        icon: "rectangle.on.rectangle.slash",
                        title: "App-switcher protected",
                        detail: "The screen is obscured when you leave the app so findings and revealed values never appear in the app-switcher thumbnail.")
                    #endif
                    Picker(selection: $settings.clipboardClearSeconds) {
                        Text("Never").tag(0)
                        Text("30 seconds").tag(30)
                        Text("1 minute").tag(60)
                        Text("2 minutes").tag(120)
                    } label: {
                        Label("Clear clipboard after", systemImage: "doc.on.clipboard")
                    }
                } header: {
                    Text("Privacy")
                } footer: {
                    // HONEST platform difference (SPEC §5 divergence register):
                    // iOS expiry is OS-enforced and never syncs off-device;
                    // macOS expiry is app-enforced and macOS offers no
                    // per-item Universal Clipboard exclusion — say so.
                    #if os(macOS)
                    Text(settings.clipboardClearSeconds == 0
                         ? "Copied values stay on the clipboard until you copy something else or quit Ferret Scan."
                         : "Cleared by Ferret Scan after this time. Until then, macOS may sync copied values to your other devices via Universal Clipboard — avoid copying raw values near shared devices.")
                    #else
                    Text(settings.clipboardClearSeconds == 0
                         ? "Copied values stay on the clipboard until you copy something else."
                         : "When you copy a finding's value, it's automatically cleared from the clipboard after this time.")
                    #endif
                }

                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Anonymous usage statistics")
                            Text(Telemetry.isActive ? "Active" : "Not active in this build")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "chart.bar.xaxis")
                            .foregroundStyle(.tertiary)
                    }
                } header: {
                    Text("Usage Statistics")
                } footer: {
                    Text("Helps improve the app by counting feature use and errors — event names and coarse count ranges only. Never file names, folder paths, photo content, or anything a scan finds. No IP addresses are stored and no cross-app tracking (TelemetryDeck).")
                }

                // About / More footer (Terms, Privacy, Licenses, Version, Share).
                AboutSections()
            }
            .ferretFormStyle()
            .navigationTitle("Settings")
            .ferretInlineTitle()
            #if os(iOS)
            .sheet(isPresented: $showingSources) {
                DeviceScanSetupView(settings: settings,
                                    onFolderGranted: { url in settings.saveBookmark(for: url) },
                                    // Reached from Settings, so there is no scan to start —
                                    // the user came to CHANGE what is covered, not to run it.
                                    // Home and the Scan tab both still start scans.
                                    onStart: {})
            }
            #endif
            .toolbar {
                // The Mac Settings scene has no dismissal (⌘, window); Done is
                // the iOS sheet's exit only.
                #if os(iOS)
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                #endif
            }
        }
    }

#if os(iOS)
    /// One-line state of the two sources, so the row answers "what does this scan?" without
    /// being opened.
    private var sourceSummary: String {
        let photos = PhotoLibraryAccess.current.canScan
        let folders = settings.resolveBookmarks()
        let folder: String? = folders.isEmpty ? nil : ScanViewModel.folderName(for: folders)
        switch (photos, folder) {
        case (true, .some(let f)):  return "Photos + \(f)"
        case (true, .none):         return "Photos only"
        case (false, .some(let f)): return f
        case (false, .none):        return "Nothing yet"
        }
    }
#endif

}

/// An informational privacy row (non-interactive). Mirrors Android's PrivacyRow.
private struct PrivacyInfoRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(.tint)
        }
    }
}
