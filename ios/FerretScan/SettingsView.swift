// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Settings: pick which detectors run, plus scan options. Changes persist and
/// take effect on the next scan.
struct SettingsView: View {
    @ObservedObject var settings: ScanSettings
    /// The folders currently being scanned (if any). Used to persist their bookmarks
    /// when the user turns "Keep access between launches" ("Remember folders" on the Mac)
    /// on mid-session.
    var currentFolders: [URL] = []
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    /// The places list shown inline (issue #78): the same rows, statuses and buttons as
    /// the first-launch screen.
    @StateObject private var places: PlacesModel
    #endif

    init(settings: ScanSettings, currentFolders: [URL] = []) {
        _settings = ObservedObject(wrappedValue: settings)
        self.currentFolders = currentFolders
        #if os(iOS)
        _places = StateObject(wrappedValue: PlacesModel(settings: settings))
        #endif
    }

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
                    // The "What's scanned" row that led this section on iOS is gone: the
                    // places themselves are now listed right below, in "Places Ferret Scan
                    // can scan", with the same buttons as the first-launch screen. That
                    // keeps the reason the row existed (a user who refused Photos looks
                    // here first, and finds Open Settings) without a sheet in between.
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
                    // Said as what it does for the user (issue #78). Same toggle, same
                    // default (on), same effect: off forgets every folder grant.
                    Toggle(isOn: rememberBinding) {
                        Label("Keep access between launches", systemImage: "clock.arrow.circlepath")
                    }
                    .accessibilityIdentifier("KeepAccessToggle")
                    #else
                    // The Mac's wording is its own pane's to change (#78, part 3).
                    Toggle(isOn: rememberBinding) {
                        Label("Remember folders", systemImage: "clock.arrow.circlepath")
                    }
                    #endif
                } header: {
                    Text("Scan Options")
                } footer: {
                    Text(rememberFooter)
                }

                #if os(iOS)
                // Where "Photos to scan" and the keep-access toggle live, right after them:
                // the places those two settings are about.
                Section {
                    PlacesListView(model: places)
                } header: {
                    // "Scanning N places" lives here now, not on Home: the rows below
                    // are the N, each with its status.
                    Text(PlacesFlow.cardTitle(allowedCount: places.allowedCount))
                        .accessibilityIdentifier("PlacesCardTitle")
                } footer: {
                    PlacesFootnote(model: places)
                }
                #endif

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
            // The Files screen for the places rows, and their refresh on appear and on
            // return to the foreground (a grant can be revoked in Settings meanwhile).
            .placesFlow(places)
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

    /// The keep-access toggle ("Remember folders" on the Mac). Turned on, the folders in
    /// use right now are kept so they survive this session; turned off, every folder grant
    /// is forgotten. The places lists are told either way, since every folder row changes.
    private var rememberBinding: Binding<Bool> {
        Binding(
            get: { settings.rememberLastFolder },
            set: { on in
                settings.rememberLastFolder = on
                if on {
                    for url in currentFolders { settings.saveBookmark(for: url) }
                } else {
                    settings.forgetBookmark()
                }
                NotificationCenter.default.post(name: .placesDidChange, object: nil)
            }
        )
    }

    /// What the toggle means, including what OFF means, said before anyone flips it.
    private var rememberFooter: String {
        #if os(iOS)
        // "Folder", not "place": Photos is an iOS permission this toggle never touches, so
        // "no place allowed" would be untrue while Photos stays allowed.
        return settings.rememberLastFolder
            ? "Ferret Scan keeps access to each folder you allow, so Scan My Device covers them every time. Turn this off and nothing is kept: every launch starts with no folder allowed."
            : "Nothing is kept: every launch starts with no folder allowed. Turn this on to allow folders."
        #else
        return settings.rememberLastFolder
            ? "Folders you scan are re-opened automatically on launch, and Scan My Device covers all of them."
            : "Each launch starts fresh — no folder access is kept between sessions."
        #endif
    }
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
