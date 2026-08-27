// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// The app's landing screen: at-a-glance risk posture + a launch pad for scans
/// and a jump into recent activity. Always the first thing the user sees.
struct HomeView: View {
    @ObservedObject var settings: ScanSettings
    @ObservedObject var vm: ScanViewModel
    @ObservedObject var insightsStore: InsightsStore
    @Binding var selectedTab: AppTab
    @Binding var scanIntent: ScanIntent?

    @State private var showingSettings = false
    #if os(iOS)
    /// The one-button device scan. iOS only: it depends on whole-library photo access
    /// and on persisted folder grants, neither of which is how the Mac shell works
    /// (there, Files/Photos are always-visible sidebar sections).
    @StateObject private var deviceScan = DeviceScanCoordinator()
    /// Home owns the scanner for the device scan, rather than borrowing the one inside
    /// PhotoScanView: that one is created by (and dies with) that sheet, so a scan
    /// started from Home would have no owner once the sheet closed.
    @StateObject private var photoScanner = PhotoOCRScanner()
    @State private var showingDeviceSetup = false
    /// iOS only: Home presents the photo scan as a sheet. macOS selects the Photos
    /// SECTION instead (a sheet there renders no toolbar), so this must not exist —
    /// leaving it would invite the modal route back in.
    @State private var showingPhotoScan = false
    #endif

    private var hasHistory: Bool { !insightsStore.records.isEmpty }

    // "Overall / active findings" = raw findings summed across the latest scan of
    // each location (matches the scan screen + the per-scan rows). Taps to Insights.
    private var current: InsightsStore.Breakdown { insightsStore.currentExposure }
    private var currentThreat: ThreatLevel {
        .from(hasScanned: hasHistory, high: current.high, medium: current.medium, low: current.low)
    }

    // Latest scan — raw counts straight from the record. Taps to its detail.
    private var latest: ScanRecord? { insightsStore.records.last }
    private var latestThreat: ThreatLevel {
        guard let l = latest else { return .notScanned }
        return .from(hasScanned: true, high: l.highCount, medium: l.mediumCount, low: l.lowCount)
    }

    /// Distinct recent scan locations (most recent first), for one-tap re-scan.
    private var recentLocations: [ScanRecord] {
        var seen = Set<String>()
        var out: [ScanRecord] = []
        for r in insightsStore.records.reversed() where !seen.contains(r.folderPath) {
            seen.insert(r.folderPath)
            out.append(r)
            if out.count == 3 { break }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    #if os(iOS)
                    // FIRST, above the dials: this is the answer to "what do I do?".
                    // The dials report on a scan that already happened; a user who has
                    // not scanned yet needs the verb, not the history.
                    deviceScanCard
                    #endif
                    riskCards
                    if !recentLocations.isEmpty { recentSection }
                    // Last: the manual routes. On macOS this is still onboarding and
                    // stays where it was (there is no device-scan button there).
                    if showLaunchPad { launchPad }
                }
                .padding()
            }
            .background(Color.ferretGroupedBackground)
            .navigationTitle("Ferret Scan")
            .ferretInlineTitle()
            .navigationDestination(for: UUID.self) { id in
                if let record = insightsStore.findingsForRecord(id) {
                    ScanRecordDetailView(record: record, showsDone: false)
                }
            }
            .toolbar {
                ToolbarItem(placement: .ferretTrailing) {
                    FerretSettingsButton(showingSettings: $showingSettings)
                        .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showingSettings, onDismiss: {
                // A detector/scan-option change should refresh the current scan so
                // results reflect the new settings (mirrors the Scan tab behavior).
                if vm.hasScanned {
                    vm.applySettings(recursive: settings.recursive,
                                     includeHidden: settings.includeHidden,
                                     checks: settings.enabledChecks,
                                     sensitivity: settings.sensitivity,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
                    vm.scan(thenScanContents: true)
                }
            }) {
                SettingsView(settings: settings, currentFolder: vm.folder)
            }
            #if os(iOS)
            .sheet(isPresented: $showingPhotoScan) {
                PhotoScanView(settings: settings, insightsStore: insightsStore, resultsVM: vm)
            }
            #endif
        }
    }

    /// Empty-state prompt. Points at the primary action on each platform, and says
    /// nothing about position — the layout has already moved once.
    private var emptyStatePrompt: String {
        #if os(iOS)
        return "Tap Scan My Device to see what sensitive data you\u{2019}re holding."
        #else
        return "Scan a folder or your photos to see what sensitive data you\u{2019}re holding."
        #endif
    }

    // MARK: - Risk cards (two donuts: latest scan + all-time)

    @ViewBuilder
    private var riskCards: some View {
        if !hasHistory {
            emptyRiskCard
        } else {
            HStack(spacing: 12) {
                // Latest scan — raw counts, matches the recent-scan rows. Taps to
                // that scan's detail (dashboard-style header).
                if let l = latest {
                    NavigationLink(value: l.id) {
                        donutCardBody(
                            title: "Latest scan", subtitle: l.folderName,
                            high: l.highCount, medium: l.mediumCount, low: l.lowCount,
                            total: l.totalFindings, threat: latestThreat,
                            hint: "See scan", a11yHint: "Opens this scan’s details")
                    }
                    .buttonStyle(.plain)
                }
                // Current exposure — raw findings across the latest scan of every
                // location. Taps to Insights.
                Button { selectedTab = .insights } label: {
                    donutCardBody(
                        title: "Overall", subtitle: "active findings",
                        high: current.high, medium: current.medium, low: current.low,
                        total: current.total, threat: currentThreat,
                        hint: "See insights", a11yHint: "Opens the Insights tab")
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyRiskCard: some View {
        HStack(spacing: 16) {
            RiskDonut(high: 0, medium: 0, low: 0, threat: .notScanned, total: 0)
                .frame(width: 80, height: 80)
            VStack(alignment: .leading, spacing: 4) {
                Text("Not scanned yet")
                    .font(.headline)
                // "below" was accurate when the launch tiles sat directly under this
                // card. Scan My Device is ABOVE it now, so the word pointed users the
                // wrong way — a stale direction is worse than no direction.
                Text(emptyStatePrompt)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(16)
        .background(Color.ferretCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func donutCardBody(title: String, subtitle: String, high: Int, medium: Int,
                               low: Int, total: Int, threat: ThreatLevel,
                               hint: String, a11yHint: String) -> some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.caption.bold())
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            RiskDonut(high: high, medium: medium, low: low, threat: threat, total: total)
                .frame(width: 92, height: 92)
            Text(threat.label)
                .font(.subheadline.bold())
                .foregroundStyle(threat.color)
            // Compact H/M/L chips (letter + number, color-coded — so meaning
            // doesn't rely on color alone).
            HStack(spacing: 8) {
                countChip("H", high, .red)
                countChip("M", medium, .orange)
                countChip("L", low, Color.ferretGray)
            }
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            // Explicit tappable affordance so both cards read as buttons and each
            // signals where it goes (the two lead to different places).
            HStack(spacing: 3) {
                Text(hint)
                Image(systemName: "chevron.right")
            }
            .font(.caption2.bold())
            .foregroundStyle(.tint)
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(Color.ferretCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(threat.label). \(high) high, \(medium) medium, \(low) low.")
        .accessibilityHint(a11yHint)
        .accessibilityAddTraits(.isButton)
    }

    private func countChip(_ letter: String, _ count: Int, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text("\(letter) \(count)")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(.primary)
        }
    }

#if os(iOS)
    // MARK: - Device scan (the one button)

    /// The primary action, in all four states: never scanned, ready, running, done.
    ///
    /// One control that changes its own label rather than several controls that appear
    /// and disappear — a button that vanishes mid-flow makes the screen feel broken, and
    /// the user's question ("is my device clean?") does not change between states.
    private var deviceScanCard: some View {
        VStack(spacing: 12) {
            switch deviceScan.phase {
            case .scanningFolder(let name):
                progressRow(text: "Scanning \(name)…")
            case .scanningPhotos(let done, let total):
                progressRow(text: "Scanning photos — \(done) of \(total)",
                            fraction: total > 0 ? Double(done) / Double(total) : nil)
            case .finished where vm.hasScanned:
                reviewFindingsButton
            case .idle, .finished:
                Button {
                    // Same button, two meanings, decided by whether a scan is POSSIBLE
                    // rather than by whether one has happened. Nothing to scan ⇒ set up;
                    // otherwise ⇒ scan. Home therefore never shows a dead control.
                    if DeviceScanCoordinator.hasAnySource(settings: settings) {
                        Task { await deviceScan.runDeviceScan(vm: vm, photos: photoScanner,
                                                              settings: settings,
                                                              insightsStore: insightsStore) }
                    } else {
                        showingDeviceSetup = true
                    }
                } label: {
                    Label("Scan My Device", systemImage: "shield.lefthalf.filled")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("ScanMyDevice")
            }

            // What the button will actually cover, so "Scan My Device" is not a promise
            // the platform cannot keep. iOS can never reach the whole filesystem, so
            // saying which sources are in scope is the honest version of the claim.
            //
            // ALWAYS a button, not only when a source is missing. Gating it on
            // `isMissingASource` left a second dead end: with both Photos and a folder
            // granted there was no route to setup at all until after a scan had run, so
            // changing which folder is scanned meant sitting through a full scan first.
            // The line already names what is covered; making it the way to change that is
            // the obvious affordance.
            Button { showingDeviceSetup = true } label: {
                Text(deviceScanCoverage)
                    .font(.caption)
                    .foregroundStyle(isMissingASource ? Color.accentColor : .secondary)
                    .multilineTextAlignment(.center)
            }
            .accessibilityIdentifier("DeviceScanCoverage")

            if let blocked = deviceScan.blockedMessage {
                Text(blocked)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
        .background(Color.ferretCardBackground, in: RoundedRectangle(cornerRadius: 14))
        .sheet(isPresented: $showingDeviceSetup) {
            DeviceScanSetupView(settings: settings,
                                onFolderGranted: { url in
                                    // Persist immediately: the whole point of setup is
                                    // that the user never picks this folder again.
                                    settings.saveBookmark(for: url)
                                },
                                onStart: {
                                    Task { await deviceScan.runDeviceScan(vm: vm, photos: photoScanner,
                                                                          settings: settings,
                                                                          insightsStore: insightsStore) }
                                })
        }
    }

    /// Progress plus a way out. A determinate bar when the total is known (photos),
    /// a spinner when it is not (the folder walk reports no total).
    ///
    /// The Stop button is not optional polish: a photo pass over 200 images runs long
    /// enough that a progress bar with no exit is what makes someone force-quit the app.
    /// Partial findings are kept — see DeviceScanCoordinator.cancel.
    /// The way OUT of a finished scan.
    ///
    /// This was the gap: the coordinator scanned and recorded, and Home then showed a
    /// dial with no route to the findings — so "Scan My Device" answered the question
    /// and hid the answer. `.openDashboard` is an intent the Scan tab already honours,
    /// so this reuses the same route the dials' "See scan" uses rather than inventing
    /// navigation.
    @ViewBuilder
    private var reviewFindingsButton: some View {
        VStack(spacing: 10) {
            Button {
                scanIntent = .openDashboard
                selectedTab = .scan
            } label: {
                Label(reviewLabel, systemImage: "list.bullet.rectangle")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("ReviewFindings")

            if let summary = reviewSummary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            // Photos the scan could not read. Amber, not grey: this is the difference
            // between "your photos are clean" and "we never saw your photos", and only
            // one of those is reassuring.
            if let caveat = deviceScan.photoOutcome?.caveat {
                // A BUTTON, not a Text. It used to read "Tap Scan My Device to set it up"
                // while that button was not on screen — after a scan the card shows
                // Review/Scan again, so the instruction pointed at nothing. Telling
                // someone to press a control that does not exist is worse than saying
                // nothing, because they conclude the app is broken rather than that a
                // permission is missing.
                Button {
                    showingDeviceSetup = true
                } label: {
                    Text(caveat)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
                .accessibilityIdentifier("PhotoScanCaveat")
            }

            HStack(spacing: 18) {
                Button("Scan again") {
                    Task { await deviceScan.runDeviceScan(vm: vm, photos: photoScanner,
                                                          settings: settings,
                                                          insightsStore: insightsStore) }
                }
                // The finished state previously offered Review + Scan again and NOTHING
                // else, so there was no way to add a folder or allow Photos short of
                // force-quitting the app — the setup sheet was only reachable from the
                // pre-first-scan button. Reported as "no way to click scan my device
                // unless I completely close the app", which is exactly right.
                Button("Change what's scanned") { showingDeviceSetup = true }
                    .accessibilityIdentifier("ChangeWhatsScanned")
            }
            .font(.subheadline)
        }
    }

    /// The button says what it DOES: open the results, all of them.
    ///
    /// It used to read "Review 5 high-risk files" while opening the unfiltered dashboard
    /// — a label promising a filtered view the tap did not deliver. Two ways to fix that;
    /// this is the one that does not trap the user. Opening filtered to high-risk would
    /// have matched the words, but after a device scan the thing people want is the whole
    /// picture, and landing in a filtered view without having asked for a filter is its
    /// own kind of lie (a medium finding you never saw is not reassuring).
    ///
    /// The high-risk count did not disappear — it moved to `reviewSummary` below, where
    /// it is information rather than a promise about where the button goes.
    private var reviewLabel: String {
        vm.totalFindings > 0 ? "Review \(pluralized(vm.totalFindings, "finding"))" : "Review Results"
    }

    /// The urgency signal, stated as fact rather than as a destination.
    private var reviewSummary: String? {
        var parts: [String] = []
        if let o = deviceScan.photoOutcome, o.attempted, o.requested > 0 {
            parts.append("\(o.read) of \(o.requested) photos read")
        }
        if vm.filesWithHigh > 0 { parts.append("\(pluralized(vm.filesWithHigh, "high-risk file"))") }
        if vm.filesNotFullyExamined > 0 {
            parts.append("\(pluralized(vm.filesNotFullyExamined, "file")) not fully examined")
        }
        if vm.filesVerifiedClean > 0 { parts.append("\(vm.filesVerifiedClean) clean") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func progressRow(text: String, fraction: Double? = nil) -> some View {
        VStack(spacing: 10) {
            if let fraction {
                ProgressView(value: fraction) { Text(text).font(.subheadline) }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(text).font(.subheadline)
                }
            }
            Button(role: .cancel) {
                deviceScan.cancel(vm: vm, photos: photoScanner)
            } label: {
                Text("Stop").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("StopDeviceScan")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    /// Plain-language scope. Deliberately names what is NOT covered when nothing is set
    /// up, rather than leaving the button to imply the whole device.
    /// True when at least one source is unavailable, so the coverage line should offer
    /// setup rather than merely describe the gap.
    private var isMissingASource: Bool {
        !PhotoLibraryAccess.current.canScan || settings.resolveBookmark() == nil
    }

    private var deviceScanCoverage: String {
        let photos = PhotoLibraryAccess.current.canScan
        let files = settings.resolveBookmark() != nil

        // Deliberately NOT the folder's lastPathComponent. iOS names picked containers
        // things like "File Provider Storage", so the old copy read
        // "Covers all photos · File Provider Storage" — a system implementation detail
        // shown to someone who just wanted to know if their phone was clean.
        //
        // Each half also says what is MISSING when only one is set up, because a user
        // who allowed Photos and skipped folders should not read "Covers your photos" as
        // "covers your device".
        switch (photos, files) {
        case (true, true):
            return "Covers \(photoScope) and your files."
        case (true, false):
            return "Covers \(photoScope). Add a folder to include files."
        case (false, true):
            return "Covers your files. Allow Photos to include screenshots."
        case (false, false):
            return "Nothing set up yet — tap to choose what to scan."
        }
    }

    /// "all your photos" vs "your 200 most recent photos" — the bound is part of the
    /// claim, so a bounded scan never reads as a complete one.
    private var photoScope: String {
        let limit = settings.photoScanLimit
        return limit == PhotoLibraryAccess.scanAllLimit
            ? "all your photos"
            : "your \(limit) most recent photos"
    }
#endif

    // MARK: - Launch pad

    /// Whether to offer the "Scan Something" tiles.
    ///
    /// On macOS they are ONBOARDING, not navigation: the sidebar (Files / Photos,
    /// ⌘2 / ⌘3) is always on screen and is where a desktop user expects to switch
    /// surfaces, so once there is history the tiles are a third duplicate route to
    /// somewhere already one click away. They stay for a first run, when Home is
    /// otherwise an empty set of dials and the user needs a way in.
    ///
    /// macOS ONLY. On iOS this is now always false — Home has a single automatic
    /// "Scan My Device" button and the Scan tab owns the two manual actions, so the tiles
    /// were a third and fourth control that also said "scan". The macOS window keeps them
    /// because they sit beside a persistent sidebar, where they read as first-run
    /// onboarding rather than as competing primary actions.
    private var showLaunchPad: Bool {
        #if os(macOS)
        #if DEBUG
        if LaunchOptions.forceLaunchPad { return true }
        #endif
        return !hasHistory
        #else
        // GONE from iOS Home. Demoting them was not enough: Home then had a big "Scan My
        // Device" AND two tiles that also said "scan", and the Scan tab had a third scan
        // button — three controls that sound identical to someone who does not know the
        // app's internals.
        //
        // The split is now Home = AUTOMATIC (one button), Scan tab = MANUAL (pick a
        // folder, pick photos, browse the results). Nothing was lost: the Scan tab
        // already owned both actions, and they are now visible in its toolbar rather than
        // buried in an overflow menu.
        return false
        #endif
    }

    /// On iOS "Scan Something" competed with "Scan My Device" for the same job, so it
    /// says what it is FOR instead: the case the automatic scan cannot cover. macOS has
    /// no device-scan button, so these tiles are still onboarding there and keep the
    /// original wording.
    private var launchPadTitle: String {
        #if os(iOS)
        return "Scan Something Specific"
        #else
        return "Scan Something"
        #endif
    }

    private var launchPad: some View {
        VStack(alignment: .leading, spacing: 10) {
            // A computed string, NOT a #if around the Text: the conditional would sit
            // between the view and `.padding` below and orphan the modifier
            // ("instance member 'padding' cannot be used on type 'View'"). Same trap as
            // the macOS caption chain.
            Text(launchPadTitle)
                .font(.headline)
                .padding(.horizontal, 4)
            HStack(spacing: 12) {
                launchTile(title: "Photos", subtitle: "Screenshots, IDs",
                           icon: "photo.on.rectangle.angled", color: .purple) {
                    #if os(macOS)
                    // Photos is a SIBLING SECTION on the desktop, so select it —
                    // never present it modally. A macOS sheet renders no window
                    // toolbar, so this route silently lost the reveal and overflow
                    // controls, and it built its OWN scanner: a scan started from
                    // Home was then invisible in the Photos section.
                    selectedTab = .photos
                    #else
                    // Present the photo scan right here on Home (rather than jumping
                    // to the Scan tab) so dismissing it returns to Home, where the
                    // risk cards immediately reflect the new results — no stranding
                    // on the unrelated folder view.
                    showingPhotoScan = true
                    #endif
                }
                launchTile(title: "Folder", subtitle: "Files & documents",
                           icon: "folder.badge.plus", color: .blue) {
                    scanIntent = .pickFolder
                    selectedTab = .scan
                }
            }
        }
    }

    private func launchTile(title: String, subtitle: String, icon: String,
                            color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(color)
                Text(title)
                    .font(.subheadline.bold())
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.ferretCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("LaunchTile_\(title)")
    }

    // MARK: - Recent

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent Scans")
                    .font(.headline)
                Spacer()
                Button("See All") { selectedTab = .insights }
                    .font(.subheadline)
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(recentLocations) { record in
                    NavigationLink(value: record.id) {
                        HStack(spacing: 12) {
                            Image(systemName: record.folderPath.hasPrefix("photos://") ? "photo" : "folder.fill")
                                .foregroundStyle(.tint)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.folderName)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(record.date, style: .relative)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(record.totalFindings)")
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundStyle(record.highCount > 0 ? .red : .secondary)
                                .accessibilityLabel(pluralized(record.totalFindings, "finding"))
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    if record.id != recentLocations.last?.id {
                        Divider().padding(.leading, 48)
                    }
                }
            }
            .background(Color.ferretCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}


/// A compact donut that splits into High / Medium / Low proportions so the
/// colored areas actually mean something (each band's share of findings). When
/// nothing has been scanned it shows an empty gray ring with the shield icon.
private struct RiskDonut: View {
    let high: Int
    let medium: Int
    let low: Int
    let threat: ThreatLevel
    let total: Int

    private var segments: [(fraction: Double, color: Color)] {
        let t = Double(max(high + medium + low, 1))
        return [
            (Double(high) / t, .red),
            (Double(medium) / t, .orange),
            (Double(low) / t, Color.ferretGray),
        ]
    }

    var body: some View {
        ZStack {
            if total == 0 {
                Circle()
                    .stroke(Color.ferretGray5, lineWidth: 10)
            } else {
                // Draw each band as an arc segment around the full circle.
                let frs = segments
                ForEach(0..<frs.count, id: \.self) { i in
                    let start = frs[0..<i].reduce(0.0) { $0 + $1.fraction }
                    Circle()
                        .trim(from: start, to: start + frs[i].fraction)
                        .stroke(frs[i].color, style: StrokeStyle(lineWidth: 10, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
                .animation(.easeInOut(duration: 0.5), value: total)
            }
            VStack(spacing: 0) {
                Image(systemName: threat.icon)
                    .font(.system(size: 20))
                    .foregroundStyle(threat.color)
                Text("\(total)")
                    .font(.title3.bold().monospacedDigit())
                Text(total == 1 ? "finding" : "findings")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
