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
    /// The scan settings as they were when Settings opened, so closing it can tell a
    /// change from a look (SettingsRefresh).
    @State private var optionsWhenSettingsOpened: ScanOptions?
    #if os(iOS)
    /// The one-button device scan. iOS only: it depends on whole-library photo access
    /// and on persisted folder grants, neither of which is how the Mac shell works
    /// (there, Files/Photos are always-visible sidebar sections).
    @StateObject private var deviceScan = DeviceScanCoordinator()
    /// Home owns the scanner for the device scan, rather than borrowing the one inside
    /// PhotoScanView: that one is created by (and dies with) that sheet, so a scan
    /// started from Home would have no owner once the sheet closed.
    @StateObject private var photoScanner = PhotoOCRScanner()
    /// The places screen, and why it was opened: to start a scan (Scan My Device with
    /// nothing allowed, so it offers Start Scan) or to look at and change the places.
    @State private var placesSheet: PlacesSheet?
    private enum PlacesSheet: String, Identifiable {
        case beforeScan, manage
        var id: String { rawValue }
    }
    /// The list of files the last scan could not check completely, with each one's
    /// reason; opened from the line under Review.
    @State private var showingCoverageGaps = false
    /// The list of photos that store where they were taken; opened from its own line
    /// under Review.
    @State private var showingPhotoLocations = false
    /// iOS only: Home presents the photo scan as a sheet. macOS selects the Photos
    /// SECTION instead (a sheet there renders no toolbar), so this must not exist —
    /// leaving it would invite the modal route back in.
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
                    // Any place that needs fixing first (issue #78). BELOW the button and
                    // in the flow, so a banner can never cover it. The "Scanning N places"
                    // card moved to Settings, where the places list lives.
                    PlacesOverview(settings: settings)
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
            .onChange(of: showingSettings) { showing in
                if showing { optionsWhenSettingsOpened = settings.scanOptions }
            }
            .sheet(isPresented: $showingSettings, onDismiss: { settingsClosed() }) {
                SettingsView(settings: settings, currentFolders: vm.folders)
            }
            // NOTE: Home no longer presents a photo scan. Its only trigger was the launch
            // pad's iOS branch, which became unreachable when the tiles were removed from
            // iOS Home — so the state, the sheet and the PhotoScanView it built were all
            // dead. The Scan tab owns "Scan Photos"; on macOS it is a sidebar section.
        }
    }

    /// What closing Settings does to the results on screen.
    ///
    /// It used to list and scan every folder again each time, changed or not, with no
    /// progress row: the "N clean" count under Review climbed by itself (found on a real
    /// iPhone). Now a look changes nothing, and only a changed scan setting refreshes a
    /// folder scan's results (the Scan tab does the same).
    ///
    /// The device scan is left alone, running or finished. This refresh reads the
    /// folders and not the photos, so it would leave one result at two report levels,
    /// and it replaces the listing the photo rows were merged into. A device scan's
    /// results are replaced only by a device scan: the card says the settings changed
    /// and Scan again is one tap below (`settingsChangedLine`).
    private func settingsClosed() {
        let before = optionsWhenSettingsOpened
        optionsWhenSettingsOpened = nil
        #if os(iOS)
        guard deviceScan.phase == .idle else { return }
        #endif
        guard SettingsRefresh.shouldRescan(hasResults: vm.hasScanned, before: before,
                                           after: settings.scanOptions) else { return }
        vm.applySettings(recursive: settings.recursive,
                         includeHidden: settings.includeHidden,
                         checks: settings.enabledChecks,
                         sensitivity: settings.sensitivity,
                         allDetectorsDisabled: settings.allDetectorsDisabled)
        vm.scan(thenScanContents: true)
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
            // H/M/L counts (letter + number, color-coded — so meaning doesn't rely on
            // color alone), in whichever layout fits the card: see RiskCounts.
            RiskCounts(high: high, medium: medium, low: low)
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
            case .findingFiles(let name, let progress):
                // No bar: nobody knows the total until the listing ends. The counts
                // going up are what says the scan is alive.
                progressRow(text: ScanProgressText.findingTitle(name: name),
                            detail: ScanProgressText.findingDetail(progress))
            case .scanningFolder(let name, let done, let total):
                progressRow(text: ScanProgressText.scanningTitle(name: name),
                            detail: ScanProgressText.scanningDetail(done: done, total: total),
                            fraction: ScanProgressText.fraction(done: done, total: total))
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
                        startDeviceScan()
                    } else {
                        placesSheet = .beforeScan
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

            // What the button covers is no longer a line here: the Places card right
            // below names every place it scans (with the photo bound), and its Manage
            // places is the always-there route to change them, which is what this
            // line's tap used to be.

            if let blocked = deviceScan.blockedMessage {
                Text(blocked)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
        .background(Color.ferretCardBackground, in: RoundedRectangle(cornerRadius: 14))
        .sheet(item: $placesSheet) { sheet in
            // Every grant is kept the moment it is made (PlacesModel), so the screen needs
            // no callback for that; only "start a scan when done" differs by route.
            if sheet == .beforeScan {
                DeviceScanSetupView(settings: settings, onStart: { startDeviceScan() })
            } else {
                DeviceScanSetupView(settings: settings)
            }
        }
    }

    private func startDeviceScan() {
        Task { await deviceScan.runDeviceScan(vm: vm, photos: photoScanner,
                                              settings: settings,
                                              insightsStore: insightsStore) }
    }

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
                    .accessibilityIdentifier("DeviceScanSummary")
            }
            notFullyExaminedLine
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
                    placesSheet = .manage
                } label: {
                    Text(caveat)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
                .accessibilityIdentifier("PhotoScanCaveat")
            }
            photoLocationLine
            settingsChangedLine

            HStack(spacing: 18) {
                Button("Scan again") { startDeviceScan() }
                // The finished state previously offered Review + Scan again and NOTHING
                // else, so there was no way to add a folder or allow Photos short of
                // force-quitting the app — the setup sheet was only reachable from the
                // pre-first-scan button. Reported as "no way to click scan my device
                // unless I completely close the app", which is exactly right.
                Button("Change what's scanned") { placesSheet = .manage }
                    .accessibilityIdentifier("ChangeWhatsScanned")
            }
            .font(.subheadline)
        }
    }

    /// Files the scan opened but could not check completely, as a line that leads
    /// somewhere: tapping it lists the files, each with its reason.
    ///
    /// It was a phrase in the grey summary ("2 files not fully examined") and nothing
    /// more, so the user was told there was a gap and given no way to see which files or
    /// why. Amber and a button, like the photo caveat under it, because it is the same
    /// kind of fact: something the scan could not vouch for.
    @ViewBuilder
    private var notFullyExaminedLine: some View {
        if vm.filesNotFullyExamined > 0 {
            Button {
                showingCoverageGaps = true
            } label: {
                Text(CoverageGapText.homeLine(count: vm.filesNotFullyExamined))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            .accessibilityIdentifier("NotFullyExamined")
            // On the button rather than beside the places sheet on the card, so the two
            // sheets hang off different views.
            .sheet(isPresented: $showingCoverageGaps) {
                CoverageGapsSheet(vm: vm)
            }
        }
    }

    /// Photos that store where they were taken, as a line that opens the list of them.
    ///
    /// The photo pass read the text in a picture and nothing about the picture, so a
    /// camera roll of geotagged photos said nothing about location. It is one line and
    /// a list, not a finding per photo: a default scan covers 200 photos and most
    /// camera photos store a location, so findings would bury everything else.
    ///
    /// Not amber. Amber here means the scan could not vouch for something, and nothing
    /// was missed: this is a fact about the photos, so it takes the button's own color.
    @ViewBuilder
    private var photoLocationLine: some View {
        if let outcome = deviceScan.photoOutcome, let line = outcome.locationLine {
            Button {
                showingPhotoLocations = true
            } label: {
                Text(line)
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
            .accessibilityIdentifier("PhotoLocations")
            // On its own button, like the list above: each sheet hangs off its own view.
            .sheet(isPresented: $showingPhotoLocations) {
                PhotoLocationsSheet(labels: outcome.locationLabels)
            }
        }
    }

    /// Says the results are older than the settings, right above Scan again.
    ///
    /// Shown while the settings differ from the ones this scan ran with: a detector
    /// switched, the report level, hidden files, subfolders, or how many photos. The
    /// results stay as they are until the user scans again (`settingsClosed`). Changing
    /// the setting back removes the line.
    ///
    /// Amber, like the other lines about what these results cannot vouch for.
    @ViewBuilder
    private var settingsChangedLine: some View {
        if SettingsRefresh.changedSinceScan(scannedWith: deviceScan.scannedWith,
                                            now: settings.deviceScanOptions) {
            Text(SettingsChangeText.homeLine)
                .font(.caption)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("SettingsChangedSinceScan")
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
        // Every photo accounted for: how many were looked at, and how many of those
        // held text. "12 of 200 photos read" counted only the ones with text, which read
        // as 188 photos the app could not read (PhotoOutcome.summary).
        if let outcome = deviceScan.photoOutcome { parts += outcome.summary }
        if vm.filesWithHigh > 0 { parts.append("\(pluralized(vm.filesWithHigh, "high-risk file"))") }
        // Files that were not fully examined are no longer a phrase in this line: a
        // count with no way to see which files, or why, was a dead end. They have their
        // own line below, which opens the list (`notFullyExaminedLine`).

        // Places this scan left out (access lost, folder missing), by name: the banner
        // below has the fix. They also set `listingTruncated`, so the generic "cut short"
        // line is said only when a real listing cap is what cut it.
        let skippedPlaces = deviceScan.skippedPlaces.map { PlacesFlow.title(of: $0) }
        if !skippedPlaces.isEmpty {
            parts.append("\(PlacesFlow.joined(skippedPlaces)) not scanned")
        }
        if vm.listingTruncated && (skippedPlaces.isEmpty || vm.unlistedFiles > 0) {
            parts.append(vm.unlistedFiles > 0
                ? "\(pluralized(vm.unlistedFiles, "file")) not scanned (folder too large)"
                : "folder listing cut short")
        }
        if vm.filesVerifiedClean > 0 { parts.append("\(vm.filesVerifiedClean) clean") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Progress plus a way out. A determinate bar when the total is known (scanning the
    /// files found, and photos), a spinner when it is not (listing the folders: nobody
    /// knows how many files there are until the walk ends).
    ///
    /// `detail` is the line of counts under the text ("37 of 1240 files · 2%", or
    /// "1240 files seen so far" while listing): the number that moves is what says
    /// the scan has not stopped.
    ///
    /// The Stop button is not optional polish: a photo pass over 200 images runs long
    /// enough that a progress bar with no exit is what makes someone force-quit the app.
    /// Partial findings are kept — see DeviceScanCoordinator.cancel.
    private func progressRow(text: String, detail: String? = nil,
                             fraction: Double? = nil) -> some View {
        VStack(spacing: 10) {
            if let fraction {
                ProgressView(value: fraction) { Text(text).font(.subheadline) }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(text).font(.subheadline)
                }
            }
            if let detail {
                // Monospaced digits, so the line does not shift as the numbers change.
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("DeviceScanProgressDetail")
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

    // The coverage line that lived here ("Covers your 200 most recent photos and your
    // files.") moved to the Places card (PlacesOverview), which names each place instead
    // of saying "your files", and keeps the photo bound as part of the claim
    // (PlacesFlow.photoScope). It never names a folder by its system name either: the
    // card uses place names, so "File Provider Storage" and "com~apple~CloudDocs" stay out.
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

    /// macOS-only wording: `showLaunchPad` is false on iOS, so this string only ever renders
    /// on the desktop, beside the sidebar where the tiles read as onboarding.
    ///
    /// It used to carry an `#if os(iOS)` branch ("Scan Something Specific") from when the
    /// tiles were demoted rather than removed on iOS. That branch became unreachable the
    /// moment `showLaunchPad` started returning false there.
    private var launchPadTitle: String { "Scan Something" }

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
                // One line that shrinks before it reaches the ring: a six-digit total
                // is wider than the hole in the donut.
                Text("\(total)")
                    .font(.title3.bold().monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(total == 1 ? "finding" : "findings")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            // Keeps the text inside the ring, whose stroke is 10 points wide.
            .padding(.horizontal, 14)
        }
    }
}

/// The high / medium / low counts under a risk donut, in the first layout that fits.
///
/// The cards sit two to a row on a phone, about 150 points of room each, and the counts
/// were one row of "● H 12" chips. Three four-digit counts are wider than that, and
/// SwiftUI made them fit by breaking each chip at its space: the letter on one line and
/// the number under it, the dot floating between (seen on a real iPhone with 2,923
/// findings). On a narrow phone three three-digit counts were already enough.
///
/// `ViewThatFits` takes the first of these whose natural width fits the card, so a
/// count is never broken across lines and is abbreviated only as the last resort:
/// 1. one row, as before, for counts that fit;
/// 2. three columns, the letter over the full count, for counts in the thousands;
/// 3. the same columns with the count shortened ("123K") for anything wider.
private struct RiskCounts: View {
    let high: Int
    let medium: Int
    let low: Int

    private struct Band: Identifiable {
        let letter: String
        let count: Int
        let color: Color
        var id: String { letter }
    }

    private var bands: [Band] {
        [Band(letter: "H", count: high, color: .red),
         Band(letter: "M", count: medium, color: .orange),
         Band(letter: "L", count: low, color: Color.ferretGray)]
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            columns(compact: false)
            columns(compact: true)
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            ForEach(bands) { band in
                HStack(spacing: 3) {
                    Circle().fill(band.color).frame(width: 7, height: 7)
                    Text(verbatim: "\(band.letter) \(RiskCountText.exact(band.count))")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func columns(compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(bands) { band in
                VStack(spacing: 1) {
                    HStack(spacing: 3) {
                        Circle().fill(band.color).frame(width: 7, height: 7)
                        Text(verbatim: band.letter)
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: compact ? RiskCountText.compact(band.count)
                                           : RiskCountText.exact(band.count))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        // Only the last layout may shrink: it is what is shown when
                        // nothing fits, and a smaller number beats a cut-off one.
                        .minimumScaleFactor(compact ? 0.7 : 1)
                }
            }
        }
    }
}
