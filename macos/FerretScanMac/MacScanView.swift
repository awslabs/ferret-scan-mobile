// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The Mac Scan surface — the iOS ContentView's feature set re-expressed for
/// the desktop (docs/macos-design.md §4 §2.2–2.6): a sortable `Table` document
/// list (columns are the sort control; grouping switches to sectioned lists),
/// NSOpenPanel + drag-and-drop as folder doors, the same risk banner / scan
/// bar / delta banner / alerts, and a soft >25k-file advisory before huge scans.
///
/// Above all of it sits the Places header (issue #78): what Scan My Mac covers, the
/// button that runs it, "Manage places…", and a banner for each place that needs the
/// person. When the window is showing the places themselves (restored at launch, or
/// after Scan My Mac) the header carries the counts and the scan button is Scan My Mac;
/// a folder picked or dropped for one scan keeps its own header, as before.
struct MacScanView: View {
    @ObservedObject var settings: ScanSettings
    @ObservedObject var vm: ScanViewModel
    @ObservedObject var insightsStore: InsightsStore
    /// The places Scan My Mac covers, shared with Settings ▸ Places.
    @ObservedObject var places: MacPlacesStore
    @Binding var scanIntent: ScanIntent?
    @Binding var autoShowDashboardOnScan: Bool
    /// Set by the menu-bar / Dock "Export Report" command (possibly from another
    /// section); consumed here so the chooser shows even when this surface was
    /// just mounted by the tab switch.
    @Binding var exportRequested: Bool
    /// Set by the Dock menu's "Scan My Mac" (possibly from another section); consumed
    /// here for the same reason as `exportRequested`.
    @Binding var scanMyMacRequested: Bool
    /// Hand a photo-scan request up to the shell, which selects the Photos
    /// sidebar section. Photos is a sibling section, not a sheet, so this view
    /// never presents it (a macOS sheet renders no toolbar, which is what hid
    /// the reveal / overflow controls the file scan has).
    var onScanPhotos: () -> Void = {}

    @State private var path: [String] = []                 // navigation: doc paths
    @State private var showingSkipped = false
    @State private var deltaBanner: String?
    @State private var exportItems: [Any]?
    @State private var showingExportChooser = false
    /// Set when the report file could not be written; drives the failure alert.
    @State private var reportWriteError: ReportWriteError?
    /// A Dashboard intent arrived while the cold-launch finder was still
    /// running; chain a content scan when that finder completes.
    @State private var pendingContentScanAfterFind = false
    /// Soft advisory before scanning a huge folder (D-1 mitigation).
    @State private var showingBigFolderAdvisory = false

    // Organizing a large folder.
    @State private var searchText = ""
    @State private var groupMode: GroupMode = .none
    @State private var sortMode: SortMode = .name
    @State private var tableSortOrder = [KeyPathComparator(\MacDocRow.name)]
    @State private var tableSelection: String?

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private static let bigFolderThreshold = 25_000

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                placesHeader
                if !vm.hasFolder {
                    emptyState
                } else {
                    documentArea
                }
            }
            .navigationDestination(for: String.self) { docPath in
                if vm.findingsByPath[docPath] != nil {
                    FileFindingsView(path: docPath, vm: vm)
                } else {
                    MacNotYetScannedView(name: docPath.displaySafeFileName, vm: vm) {
                        applySettingsToVM()
                        vm.scanContents()
                    }
                }
            }
            .navigationTitle("Ferret Scan")
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .bottom) { scanBar }
            .sheet(isPresented: $showingSkipped) {
                SkippedFilesView(skipped: vm.skippedFiles)
                    .frame(minWidth: 480, minHeight: 420)
            }
            .shareSheet(items: $exportItems)
            .exportFormatChooser(isPresented: $showingExportChooser) { format in
                do {
                    exportItems = try ReportGenerator.items(
                        format: format, folderName: vm.folderName,
                        documents: vm.documents, findingsByPath: vm.findingsByPath,
                        sensitivity: vm.resultsSensitivity,
                        listingNotice: vm.listingTruncatedNotice)
                } catch {
                    // No file was written, so there is nothing to save: say so.
                    reportWriteError = ReportWriteError(error)
                }
            }
            .reportWriteFailureAlert($reportWriteError)
            .alert("Couldn’t read that folder",
                   isPresented: Binding(get: { vm.errorMessage != nil },
                                        set: { if !$0 { vm.errorMessage = nil } })) {
                Button("Choose Another Folder") { vm.errorMessage = nil; pickFolder() }
                Button("OK", role: .cancel) { vm.errorMessage = nil }
            } message: {
                Text("Something went wrong reading this folder. Try choosing it again, or pick a different one.")
            }
            .alert("No detectors enabled", isPresented: $vm.showDetectorsDisabledAlert) {
                Button("Open Settings") { vm.showDetectorsDisabledAlert = false; openSettings() }
                Button("OK", role: .cancel) { vm.showDetectorsDisabledAlert = false }
            } message: {
                Text("All detectors are turned off, so there’s nothing to scan for. Enable at least one detector in Settings.")
            }
            // Soft advisory, not a cap (docs/macos-design.md §4 §2.1): desktop
            // users will point this at enormous folders; warn, then proceed.
            .alert("That’s a big folder", isPresented: $showingBigFolderAdvisory) {
                Button("Scan Anyway") { runContentScan(force: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This folder has \(pluralized(vm.documents.count, "file")) — scanning may take a while. You can narrow it with Settings (subfolders/hidden) or pick a smaller folder.")
            }
            .overlay(alignment: .top) {
                if let banner = deltaBanner {
                    Text(banner)
                        .font(.subheadline.bold())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .padding(.top, 4)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: deltaBanner)
            .onChange(of: vm.lastDelta?.new) { _ in
                guard let delta = vm.lastDelta else { return }
                var parts: [String] = []
                if delta.new > 0 { parts.append("\(delta.new) new") }
                if delta.removed > 0 { parts.append("\(delta.removed) removed") }
                deltaBanner = parts.joined(separator: " · ")
                Task {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    deltaBanner = nil
                    vm.lastDelta = nil
                }
            }
            .onAppear {
                if LaunchOptions.openSkipped { showingSkipped = true }
                switch LaunchOptions.groupBy {
                case "type": groupMode = .type
                case "findings": groupMode = .findings
                default: break
                }
                consumeScanIntent()
                consumeExportRequest()   // a command may have arrived as this surface mounted
                consumeScanMyMacRequest()
            }
            .onChange(of: scanIntent) { _ in consumeScanIntent() }
            .onChange(of: scanMyMacRequested) { _ in consumeScanMyMacRequest() }
            .onChange(of: vm.isScanning) { scanning in
                guard !scanning else { return }
                if pendingContentScanAfterFind {
                    pendingContentScanAfterFind = false
                    if !vm.documents.isEmpty { runContentScan() }
                    else { autoShowDashboardOnScan = false }
                    return
                }
                if vm.documents.isEmpty { autoShowDashboardOnScan = false }
            }
            .onChange(of: exportRequested) { _ in consumeExportRequest() }
            // Second door into the same folder-pick flow: drop a folder anywhere
            // on the Scan surface. Dropped URLs carry their own sandbox access;
            // selectFolder's security-scope bracketing tolerates both kinds.
            .dropDestination(for: URL.self) { urls, _ in
                guard let folder = urls.first(where: isDirectory) else { return false }
                acceptPickedFolder(folder)
                return true
            }
        }
    }

    // MARK: - Places

    /// The window is showing the places themselves (restored at launch, or after Scan My
    /// Mac), not a folder picked or dropped for one scan.
    private var showsPlaces: Bool {
        vm.hasFolder && places.summary.isLoaded(vm.folders)
    }

    /// What Scan My Mac covers, the button that runs it, "Manage places…", and one banner
    /// per place that needs the person: lost access (Downloads turned off in System
    /// Settings, a revoked folder) or a folder that is gone. Shown above the empty state
    /// and the file list alike, so a place that went away is said where the scan is.
    private var placesHeader: some View {
        let summary = places.summary
        let loaded = showsPlaces
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "laptopcomputer")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.title)
                        .font(.headline)
                        .lineLimit(1)
                        .accessibilityIdentifier("PlacesSummaryTitle")
                    Text(summary.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    // The listing IS the places, so its counts belong here rather than
                    // under a second header naming the same folders.
                    if loaded { countsLine }
                }
                Spacer()
                // While the window shows the places, the scan bar's button is Scan My Mac;
                // one button per action, never two that sound alike.
                if !loaded && summary.allowedCount > 0 {
                    Button("Scan My Mac") { scanMyMac() }
                        .buttonStyle(.borderedProminent)
                        .disabled(vm.isScanning || vm.isDetecting)
                        .help("List every place again and scan them all")
                        .accessibilityIdentifier("ScanMyMac")
                }
                Button("Manage places…") { managePlaces() }
                    .accessibilityIdentifier("ManagePlaces")
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            ForEach(summary.attention) { item in
                placeAttentionBanner(item)
            }
        }
        .background(.bar)
    }

    private func placeAttentionBanner(_ item: MacPlaceAttention) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(item.message)
                .font(.subheadline)
                .lineLimit(2)
            Spacer()
            Button(item.action.title) {
                places.perform(item.action, for: item.place, settings: settings)
            }
            .accessibilityIdentifier("PlaceAttention_\(item.id)")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }

    /// The loaded places the last listing could not read, by the names the person knows.
    private var unreadablePlaceNames: [String] {
        MacPlaces.unreadableRoots(of: vm.folders, skipped: vm.skippedFiles)
            .map { MacPlaces.displayName(of: $0, among: places.places) }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("Find sensitive data")
                .font(.title2.bold())
            Text("Scan a folder of files, or your photos, and Ferret Scan shows exactly what sensitive data it finds — all on your Mac.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            VStack(spacing: 12) {
                Button { pickFolder() } label: {
                    Label("Scan a Folder", systemImage: "folder.badge.plus")
                        .font(.headline)
                        .frame(maxWidth: 280)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                Button { onScanPhotos() } label: {
                    Label("Scan Photos", systemImage: "photo.badge.magnifyingglass")
                        .font(.headline)
                        .frame(maxWidth: 280)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                Text("…or drop a folder here")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Label("Everything is scanned on your device. Your files never leave your Mac.",
                  systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .padding(.top, 4)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Document area

    private var documentArea: some View {
        VStack(spacing: 0) {
            // The places carry their counts in the Places header; a folder picked or
            // dropped for one scan keeps its own header, as before.
            if !showsPlaces { summaryHeader }
            if vm.hasScanned { riskBanner }
            if vm.isScanning {
                Spacer()
                ListingProgressView(folderName: vm.folderName, progress: vm.listingProgress)
                Spacer()
            } else if vm.documents.isEmpty {
                noDocuments
            } else if groupMode == .none {
                documentTable
                    .ferretPinnedSearchable(text: $searchText,
                                            prompt: "Search \(vm.documents.count) files")
            } else {
                groupedDocumentList
                    .ferretPinnedSearchable(text: $searchText,
                                            prompt: "Search \(vm.documents.count) files")
            }
        }
    }

    /// One row of the sortable table: the document plus its scan status, with
    /// flat comparator-friendly fields for the sortable columns.
    private struct MacDocRow: Identifiable {
        let doc: FoundDocument
        let findings: FileFindings?
        var id: String { doc.path }
        var name: String { doc.name }
        var size: Int64 { doc.size }
        var findingCount: Int { findings?.findingCount ?? -1 }   // -1 = not scanned
        var high: Int { findings?.high ?? 0 }
    }

    private var tableRows: [MacDocRow] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let docs = query.isEmpty
            ? vm.documents
            : vm.documents.filter { $0.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return docs.map { MacDocRow(doc: $0, findings: vm.findingsByPath[$0.path]) }
            .sorted(using: tableSortOrder)
    }

    /// The flagship desktop element (§2.2/§2.6): sortable columns replace the
    /// iOS sort menu; group-by (toolbar menu) switches to sectioned lists.
    /// Double-click (or the row context menu) opens the file's findings.
    private var documentTable: some View {
        Table(tableRows, selection: $tableSelection, sortOrder: $tableSortOrder) {
            TableColumn("Name", value: \.name) { row in
                HStack(spacing: 8) {
                    Image(systemName: row.doc.iconName)
                        .foregroundStyle(.tint)
                        .frame(width: 20)
                    Text(row.doc.name).lineLimit(1)
                }
            }
            TableColumn("Size", value: \.size) { row in
                Text(row.doc.sizeHuman)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 70, ideal: 90, max: 120)
            TableColumn("Findings", value: \.findingCount) { row in
                if let f = row.findings {
                    if f.isVerifiedClean {
                        Label("Clean", systemImage: "checkmark.seal")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if f.findingCount == 0 {
                        // Zero findings but the engine did not finish reading it —
                        // no verdict, so do not print a green seal.
                        Label("Not fully examined", systemImage: "clock.badge.exclamationmark")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        HStack(spacing: 8) {
                            CountChip(count: f.high, confidence: .high)
                            CountChip(count: f.medium, confidence: .medium)
                            CountChip(count: f.low, confidence: .low)
                            Text("\(f.findingCount)")
                                .font(.caption.bold())
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(f.topConfidence.color.opacity(0.15), in: Capsule())
                                .foregroundStyle(f.topConfidence.color)
                        }
                    }
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }
            .width(min: 160, ideal: 260)
        }
        .contextMenu(forSelectionType: String.self) { paths in
            if let p = paths.first {
                Button("Show Findings") { path.append(p) }
            }
        } primaryAction: { paths in
            if let p = paths.first { path.append(p) }
        }
        .overlay {
            if tableRows.isEmpty {
                ContentUnavailableCompat(
                    title: "No matches",
                    message: "No documents match “\(searchText)”.",
                    systemImage: "magnifyingglass")
            }
        }
    }

    /// Grouped presentation (File type / Findings buckets) — the same
    /// DocumentOrganizer sections as iOS, since Table has no sections.
    private var groupedDocumentList: some View {
        let sections = DocumentOrganizer.organize(vm.documents, findings: vm.findingsByPath,
                                                  group: groupMode, sort: sortMode, search: searchText)
        return List {
            if sections.isEmpty {
                ContentUnavailableCompat(
                    title: "No matches",
                    message: "No documents match “\(searchText)”.",
                    systemImage: "magnifyingglass")
            }
            ForEach(sections) { section in
                Section {
                    ForEach(section.documents) { doc in
                        NavigationLink(value: doc.path) {
                            MacDocListRow(doc: doc, findings: vm.findingsByPath[doc.path])
                        }
                    }
                } header: {
                    if let icon = section.icon {
                        Label(section.title, systemImage: icon)
                    } else {
                        Text(section.title)
                    }
                }
            }
        }
        .ferretListStyle()
    }

    private var summaryHeader: some View {
        HStack(spacing: 14) {
            Image(systemName: "folder.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.folderName)
                    .font(.headline)
                    .lineLimit(1)
                countsLine
            }
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// Files found, skipped (opens the list of what was left out and why), and when the
    /// last scan ran. Under the folder's header, or the Places header when the window is
    /// showing the places.
    private var countsLine: some View {
        HStack(spacing: 4) {
            Text("\(pluralized(vm.totalFiles, "file")) found")
                .font(.caption)
                .foregroundStyle(.secondary)
            if vm.skipped > 0 {
                Text("·").font(.caption).foregroundStyle(.secondary)
                Button { showingSkipped = true } label: {
                    HStack(spacing: 2) {
                        Text("\(vm.skipped) skipped")
                        Image(systemName: "info.circle")
                    }
                    .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
            if let date = settings.lastScanDate {
                Text("·").font(.caption).foregroundStyle(.secondary)
                Text(date, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var riskBanner: some View {
        let threat = vm.threatLevel
        return Button { openWindow(id: MacWindowID.dashboard) } label: {
            HStack(spacing: 12) {
                Image(systemName: threat.icon)
                    .font(.title3)
                    .foregroundStyle(threat.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(threat.label)
                        .font(.subheadline.bold())
                        .foregroundStyle(threat.color)
                    Text(pluralized(vm.totalFindings, "finding"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // What THESE results were scanned with, not the settings as they are
                    // now. A changed setting starts a silent re-scan here, and the line
                    // used to change before the results did. A scan refused because
                    // every detector was turned off left it wrong until the next scan.
                    if let caveat = vm.coverageCaveat(detectorCount: settings.allChecks.count) {
                        Text("Scanned with \(caveat)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if vm.filesFailedToScan > 0 {
                        Label("\(pluralized(vm.filesFailedToScan, "file")) couldn’t be read — results are partial",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                    // A place the listing could not read at all (access turned off, folder
                    // moved) contributed no files and so no findings: the scan is partial,
                    // never clean, and it says which place it missed (issue #78).
                    if !unreadablePlaceNames.isEmpty {
                        Label("Couldn’t read \(MacPlaces.joined(unreadablePlaceNames, conjunction: "and")) — results are partial",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                    if let notice = vm.listingTruncatedNotice {
                        Label(notice, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Label("Dashboard", systemImage: "chevron.right")
                    .labelStyle(TrailingChevronLabelStyle())
                    .font(.caption.bold())
                    .foregroundStyle(.tint)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(threat.color.opacity(0.12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var noDocuments: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "doc.questionmark")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text("Nothing to scan here")
                .font(.headline)
            Text("There are no files Ferret Scan can read in “\(vm.folderName)”. Try another folder.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            HStack(spacing: 12) {
                Button("Refresh file list") { applySettingsToVM(); vm.scan() }
                    .buttonStyle(.bordered)
                Button("Choose Folder") { pickFolder() }
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Scan bar

    @ViewBuilder
    private var scanBar: some View {
        if vm.hasFolder && !vm.documents.isEmpty {
            VStack(spacing: 8) {
                if vm.isDetecting {
                    HStack {
                        ContentScanProgressView(fraction: vm.detectProgress,
                                                done: vm.detectDone, total: vm.detectTotal)
                        Button {
                            vm.cancelScan()
                        } label: {
                            Text("Cancel")
                                .font(.subheadline.bold())
                        }
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.cancelAction)
                    }
                    .padding(.horizontal)
                    .transition(.opacity)
                } else if vm.hasScanned {
                    resultsSummaryBar
                        .transition(.opacity)
                } else {
                    // Showing the places: this IS Scan My Mac, so it says so (the Places
                    // pane promises that button) and lists every place again before
                    // scanning, rather than scanning a listing made at launch.
                    Button {
                        if showsPlaces { scanMyMac() } else { runContentScan() }
                    } label: {
                        Label(scanButtonTitle, systemImage: "magnifyingglass")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.horizontal)
                    .transition(.opacity)
                    .accessibilityIdentifier(showsPlaces ? "ScanMyMac" : "ScanListedFiles")
                }
            }
            .animation(.easeInOut(duration: 0.3), value: vm.isDetecting)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private var scanButtonTitle: String {
        showsPlaces ? "Scan My Mac" : "Scan \(pluralized(vm.documents.count, "file")) for sensitive data"
    }

    private var resultsSummaryBar: some View {
        HStack(spacing: 12) {
            Button { openWindow(id: MacWindowID.allFindings) } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        if vm.totalFindings == 0 && vm.filesNotFullyExamined > 0 {
                            Label("No findings — \(pluralized(vm.filesNotFullyExamined, "file")) not fully examined",
                                  systemImage: "clock.badge.exclamationmark")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        } else if vm.totalFindings == 0
                                    && (vm.listingTruncated || vm.filesFailedToScan > 0 || !unreadablePlaceNames.isEmpty) {
                            // Files that were never listed, or could not be read, also
                            // contribute zero findings — not a clean result. A place that
                            // could not be read at all is the same case, a whole folder wide.
                            Label("No findings — results are partial",
                                  systemImage: "clock.badge.exclamationmark")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        } else if vm.totalFindings == 0 {
                            // Level-dependent, matching iOS's ResultsSummaryBar. This was
                            // left on the literal string when the iOS side was migrated, so
                            // the Mac made the unqualified claim while the medium and low
                            // bands were withheld — on a shared setting that now defaults to
                            // high-risk-only.
                            Label(vm.resultsSensitivity.cleanHeadline, systemImage: "checkmark.seal.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(.green)
                            if let caveat = vm.resultsSensitivity.cleanCaveat {
                                Text(caveat)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("\(pluralized(vm.totalFindings, "finding")) in \(pluralized(vm.filesWithHits, "file"))")
                                .font(.subheadline.bold())
                                .foregroundStyle(.primary)
                            if vm.totalHigh > 0 {
                                Text("\(vm.totalHigh) high-risk — review now")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                            Label("Review findings", systemImage: "chevron.right")
                                .labelStyle(TrailingChevronLabelStyle())
                                .font(.caption.bold())
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(vm.totalFindings == 0)

            Spacer()
            Button {
                runContentScan()
            } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
            .font(.subheadline)
        }
        .padding(.horizontal)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if vm.hasFolder && !vm.documents.isEmpty {
                groupSortMenu
            }
            Menu {
                Button {
                    openWindow(id: MacWindowID.dashboard)
                } label: {
                    Label("Dashboard", systemImage: "gauge.with.dots.needle.33percent")
                }
                Divider()
                Button {
                    pickFolder()
                } label: {
                    Label("Choose Folder…", systemImage: "folder.badge.plus")
                }
                Button {
                    onScanPhotos()
                } label: {
                    Label("Scan Photos…", systemImage: "photo.badge.magnifyingglass")
                }
                if vm.hasFolder {
                    Divider()
                    Button {
                        applySettingsToVM()
                        vm.scan()
                    } label: {
                        Label("Refresh file list", systemImage: "arrow.clockwise")
                    }
                    if vm.hasScanned {
                        Button {
                            showingExportChooser = true
                        } label: {
                            Label("Export Report", systemImage: "square.and.arrow.up")
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        vm.resetScan()
                    } label: {
                        Label("Reset Scan", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("More options")
        }
    }

    private var groupSortMenu: some View {
        Menu {
            Picker("Group by", selection: $groupMode) {
                ForEach(GroupMode.allCases) { mode in
                    if mode != .findings || vm.hasScanned {
                        Label(mode.rawValue, systemImage: groupIcon(mode)).tag(mode)
                    }
                }
            }
            // In the ungrouped Table, columns are the sort control; the sort
            // picker applies to the grouped presentations (parity options).
            if groupMode != .none {
                Picker("Sort by", selection: $sortMode) {
                    ForEach(SortMode.allCases) { mode in
                        if mode != .findingsDesc || vm.hasScanned {
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: isOrganized ? "line.3.horizontal.decrease.circle.fill"
                                          : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("Sort and group")
    }

    private var isOrganized: Bool { groupMode != .none || sortMode != .name }

    private func groupIcon(_ mode: GroupMode) -> String {
        switch mode {
        case .none: return "square.stack.3d.up.slash"
        case .type: return "folder"
        case .findings: return "exclamationmark.triangle"
        }
    }

    // MARK: - Actions

    private func pickFolder() {
        MacFolderPicker.pick { url in
            guard let url else { return }
            acceptPickedFolder(url)
        }
    }

    private func acceptPickedFolder(_ url: URL) {
        applySettingsToVM()
        vm.selectFolder(url)
        if settings.rememberLastFolder {
            // Kept as one of the places (another folder, or the place it is when it is
            // one of the four), so Scan My Mac covers it from now on.
            settings.saveBookmark(for: url)
            places.refresh(settings)
        }
    }

    /// Scan My Mac: list every place again and scan them all in one pass (issue #78).
    private func scanMyMac() {
        guard !vm.isScanning, !vm.isDetecting else { return }
        // Statuses are re-read before every scan, so a place that went away since the
        // last look is named in its banner rather than only discovered by the scan.
        places.refresh(settings)
        let roots = settings.resolveBookmarks()
        guard !roots.isEmpty else {
            managePlaces()
            return
        }
        applySettingsToVM()
        vm.selectFolders(roots)
        // selectFolders only lists. The content scan follows once the listing lands, the
        // same chaining the Dashboard intent uses, so the big-folder advisory still runs.
        pendingContentScanAfterFind = true
    }

    /// Settings, opened on the Places tab.
    private func managePlaces() {
        MacSettingsRouter.shared.tab = .places
        openSettings()
    }

    private func consumeScanMyMacRequest() {
        guard scanMyMacRequested else { return }
        scanMyMacRequested = false
        scanMyMac()
    }

    private func applySettingsToVM() {
        vm.applySettings(recursive: settings.recursive,
                         includeHidden: settings.includeHidden,
                         checks: settings.enabledChecks,
                         sensitivity: settings.sensitivity,
                         allDetectorsDisabled: settings.allDetectorsDisabled)
    }

    /// User-initiated content scan: arms the Dashboard auto-open, with a soft
    /// size advisory first for huge folders.
    private func runContentScan(force: Bool = false) {
        if !force && vm.documents.count > Self.bigFolderThreshold {
            showingBigFolderAdvisory = true
            return
        }
        autoShowDashboardOnScan = true
        applySettingsToVM()
        vm.scanContents()
    }

    private func consumeExportRequest() {
        guard exportRequested else { return }
        exportRequested = false
        if vm.hasScanned { showingExportChooser = true }
    }

    private func consumeScanIntent() {
        switch scanIntent {
        case .pickFolder: pickFolder()
        case .pickPhotos: onScanPhotos()
        case .openDashboard:
            if vm.hasScanned {
                openWindow(id: MacWindowID.dashboard)
            } else if vm.hasFolder {
                autoShowDashboardOnScan = true
                if vm.isScanning {
                    pendingContentScanAfterFind = true
                } else {
                    applySettingsToVM()
                    vm.scan(thenScanContents: true)
                }
            } else {
                pickFolder()
            }
        case .rescanLastFolder:
            if vm.hasFolder { applySettingsToVM(); vm.scan() } else { pickFolder() }
        case nil: return
        }
        scanIntent = nil
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}

// MARK: - Subviews

/// Row for the grouped list presentations (the Table renders its own cells).
private struct MacDocListRow: View {
    let doc: FoundDocument
    let findings: FileFindings?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: doc.iconName)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(doc.name).lineLimit(1)
                if let f = findings {
                    if f.isVerifiedClean {
                        Label("Clean", systemImage: "checkmark.seal")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if f.findingCount == 0 {
                        // Zero findings but the engine did not finish reading it —
                        // no verdict, so do not print a green seal.
                        Label("Not fully examined", systemImage: "clock.badge.exclamationmark")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        HStack(spacing: 10) {
                            CountChip(count: f.high, confidence: .high)
                            CountChip(count: f.medium, confidence: .medium)
                            CountChip(count: f.low, confidence: .low)
                        }
                    }
                } else {
                    Text(doc.sizeHuman)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let f = findings, f.findingCount > 0 {
                Text("\(f.findingCount)")
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(f.topConfidence.color.opacity(0.15), in: Capsule())
                    .foregroundStyle(f.topConfidence.color)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Shown when the user opens a file before running the content scan — the Mac
/// twin of iOS's NotYetScannedView (§2.4): "Scan now" plus live in-place
/// progress once a scan is running.
private struct MacNotYetScannedView: View {
    let name: String
    @ObservedObject var vm: ScanViewModel
    var onScan: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if vm.isDetecting {
                ContentScanProgressView(fraction: vm.detectProgress,
                                        done: vm.detectDone, total: vm.detectTotal,
                                        titleFont: .subheadline)
                .padding(.horizontal, 40)
                Text("This file’s results will appear as soon as the scan reaches it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Image(systemName: "magnifyingglass.circle")
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                Text("“\(name)” hasn’t been scanned yet")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Run a scan to see what sensitive data this file contains.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    onScan()
                } label: {
                    Label("Scan now", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .navigationTitle(name)
    }
}
