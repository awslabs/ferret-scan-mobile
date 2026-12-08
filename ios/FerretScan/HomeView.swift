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
    /// iOS: the Scan tab asked for the device scan to run again (RootTabView). Home
    /// starts it and clears this (`startRequestedDeviceScan`). A constant where there is
    /// no device scan, which is the Mac.
    var deviceScanRequested: Binding<Bool> = .constant(false)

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
    /// The details of the finished device scan, pushed from the row under Review: what
    /// was scanned, what was not checked, the photos that store a location, and the
    /// settings it ran with (ScanDetailsView).
    @State private var showingScanDetails = false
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
    /// results are replaced only by a device scan: the card's details row says the
    /// settings changed, and Scan again is one tap below it (`scanDetailsRow`).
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
            // Two lines, both always reserved: "Documents and 2 more folders" is wider than
            // half the screen and was cut to "Documents and 2 more fol…" on one line.
            // Reserving the second line keeps the two cards the same height when only one
            // of them needs it.
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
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
            // Only while the results on screen are this scan's. A scan of its own on the
            // Scan tab replaces them, and the card then offered Review and a details row
            // about a device scan the results no longer came from.
            case .finished where vm.showsFinishedDeviceScan:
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
        // Pushed, not a sheet: it is the long form of this card, and it opens sheets of
        // its own (the files not fully examined, the photos that store a location).
        .navigationDestination(isPresented: $showingScanDetails) {
            ScanDetailsView(details: scanDetails, vm: vm, settings: settings,
                            locatedPhotos: deviceScan.photoOutcome?.locatedPhotos ?? [],
                            onScanAgain: {
                                // Back to Home first: the scan's progress and its Stop
                                // button are on this card.
                                showingScanDetails = false
                                startDeviceScan()
                            })
        }
        .onAppear {
            seedDeviceScanIfAsked()
            startRequestedDeviceScan()
        }
        // Both, like the Scan tab with `scanIntent`: the change when this card is
        // already there, the appearance when the tab is only now coming on screen.
        .onChange(of: deviceScanRequested.wrappedValue) { requested in
            if requested { startRequestedDeviceScan() }
        }
    }

    private func startDeviceScan() {
        Task { await deviceScan.runDeviceScan(vm: vm, photos: photoScanner,
                                              settings: settings,
                                              insightsStore: insightsStore) }
    }

    /// The Scan tab asked for the device scan to run again: its "Scan again" on a device
    /// scan's results, where a scan of its own would read the files and not the photos.
    /// It starts here, as with Scan again on the details screen, because the progress
    /// and the Stop button are on this card.
    private func startRequestedDeviceScan() {
        guard deviceScanRequested.wrappedValue else { return }
        deviceScanRequested.wrappedValue = false
        showingScanDetails = false
        startDeviceScan()
    }

    /// The `-seedDeviceScan` launch hook: show this card as a finished device scan
    /// leaves it, with made-up results, so a UI test can reach the row under Review and
    /// the details screen behind it (LaunchOptions.seedDeviceScan). Does nothing without
    /// the argument, and nothing at all in Release.
    ///
    /// The `#if` is inside the body on purpose: wrapped around the `.onAppear` above, it
    /// would sit between a view and its modifiers.
    private func seedDeviceScanIfAsked() {
        #if DEBUG
        guard LaunchOptions.seedDeviceScan else { return }
        deviceScan.seedFinishedScan(vm: vm, settings: settings)
        #endif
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
            scanDetailsRow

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

    /// The one row that stands for everything else the scan has to say, and opens it.
    ///
    /// Under Review there were up to five lines of small centred text: the photo counts,
    /// the files not fully examined, the photos that could not be read, the photos that
    /// store a location, and "Settings changed". Three were buttons that looked like
    /// text, and none had room to explain itself. They are rows on the details screen
    /// now (ScanDetailsView), each with its explanation and the list it opens.
    ///
    /// What stays on Home is the part that must not need a tap: in amber, how much the
    /// scan could not check and whether the settings changed since, because a partial
    /// scan must never read as a complete one. With nothing missed the line is grey and
    /// says what was checked. The photos that store a location are a fact about the
    /// photos and not a gap, so that line is never amber.
    private var scanDetailsRow: some View {
        let details = scanDetails
        return Button {
            showingScanDetails = true
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ScanDetailsText.homeRow)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let gaps = details.homeGapLine {
                        Text(gaps)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if let covered = details.homeCoveredLine {
                        Text(covered)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let locations = details.homeLocationLine {
                        Text(locations)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .overlay {
                RoundedRectangle(cornerRadius: 10).stroke(Color.ferretGray4, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens what was scanned, what was not checked and the settings it ran with")
        .accessibilityIdentifier("ScanDetails")
    }

    /// The finished scan as the facts the row and the details screen are built from
    /// (ScanDetails), read from the three objects that hold them.
    private var scanDetails: ScanDetails {
        let skippedPlaces = deviceScan.skippedPlaces
        return ScanDetails(
            files: vm.fileResultCount,
            places: deviceScan.scannedPlaces,
            // The skipped count holds an entry for each place the scan could not read
            // (`recordSkipped`). Those have rows of their own.
            filesLeftOut: max(0, vm.skipped - skippedPlaces.count),
            photos: deviceScan.photoOutcome,
            finished: deviceScan.finishedAt,
            filesNotFullyExamined: vm.filesNotFullyExamined,
            filesNotRead: vm.filesFailedToScan,
            filesNotListed: vm.unlistedFiles,
            // A place the scan could not read also marks the listing as cut short, so
            // that every results surface reads as partial. Here the place is named, so
            // the listing is said to be cut short only when a real cap cut it.
            listingCutShort: vm.listingTruncated && vm.unlistedFiles == 0 && skippedPlaces.isEmpty,
            placesNotScanned: skippedPlaces.map { place in
                ScanDetails.PlaceGap(name: PlacesFlow.title(of: place),
                                     reason: PlacesFlow.skipReason(for: place.status) ?? "")
            },
            stopped: deviceScan.stoppedEarly,
            scannedWith: deviceScan.scannedWith,
            settingsNow: settings.deviceScanOptions,
            detectorCount: settings.allChecks.count,
            allPhotosLimit: PhotoLibraryAccess.scanAllLimit)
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

    /// The urgency signal, stated as fact rather than as a destination: the files that
    /// need a look, and the ones the scan cleared.
    ///
    /// The photo counts, the places the scan left out and a listing that was cut short
    /// used to be phrases in this line too. They are on the details screen, and the row
    /// below this line counts what was not checked (`scanDetailsRow`).
    private var reviewSummary: String? {
        ScanDetailsText.homeCounts(highRiskFiles: vm.filesWithHigh, clean: vm.filesVerifiedClean)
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
