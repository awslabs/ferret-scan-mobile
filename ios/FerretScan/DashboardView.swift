// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// MARK: - Dashboard Destination (drill-down targets)

private enum DashboardDest: Hashable {
    case findingsOfType(String)
    case allFiles
    case highRiskFiles
    case cleanFiles
    case filesWithFindings
    // The yellow File Health tier: files that were opened but not checked completely
    // and have no findings, so they would otherwise pass for clean. The tier and its
    // legend entry were the only ones that could not be opened.
    case notFullyExaminedFiles
    // A specific file's detail (level-2 drill-in from a drill-down list). Folded
    // into DashboardDest so the ENTIRE stack rides one homogeneous typed path:
    // a NavigationStack bound to [DashboardDest] silently drops a pushed String,
    // so the file rows (which used to push a raw String) were inert. Carrying the
    // path as a DashboardDest case keeps every push the same type as the binding.
    case fileDetail(String)
    // A file's detail scrolled to (and expanded on) ONE finding — used by the
    // per-type findings drill-down so tapping a finding lands on that exact
    // finding, not the top of the file (the FileFindingsView.focusFindingID
    // mechanism, previously dormant; shipped Android behavior).
    case fileDetailFocused(path: String, focus: String)
}

struct DashboardView: View {
    @ObservedObject var vm: ScanViewModel
    /// How many detectors the engine has (`ScanSettings.allChecks`), for the "Scanned
    /// with N of M detectors · low-confidence hidden" line under the gauge, which keeps
    /// a narrowed scan from reading as a full one.
    ///
    /// The line itself is not handed in. It used to be, written from the settings as
    /// they were when the dashboard opened, so after a changed setting it described a
    /// scan that had not run. The dashboard writes it from what its own results were
    /// scanned with (`ScanViewModel.coverageCaveat`).
    let detectorCount: Int
    @Environment(\.dismiss) private var dismiss
    @State private var navPath: [DashboardDest] = []
    /// Whether the type breakdown is showing every type or just the top few.
    @State private var showAllTypes = false
    @State private var exportItems: [Any]?
    @State private var showingExportChooser = false
    /// Set when the report file could not be written; drives the failure alert.
    @State private var reportWriteError: ReportWriteError?
    @State private var showResetConfirmation = false

    /// Counted, never `documents.count - filesWithHits`: that subtraction treats
    /// every unreadable or partially-read file as clean, because arithmetic cannot
    /// tell "nothing to find" from "could not look".
    private var cleanFiles: Int { vm.filesVerifiedClean }
    /// Attempted but not fully read AND with no findings — its own tier, so it stops
    /// being folded into the green one. The no-findings restriction keeps the bar's
    /// tiers mutually exclusive; see ScanViewModel.filesNotExaminedWithoutFindings.
    private var notExaminedFiles: Int { vm.filesNotExaminedWithoutFindings }
    /// Skipped at find time, PLUS files that produced no result at all. The latter
    /// used to be absorbed into the green tier by subtraction.
    private var unscannedFiles: Int { vm.skipped + vm.filesWithNoResult }

    private var threatLevel: ThreatLevel { vm.threatLevel }

    private var findingsByType: [(type: String, count: Int)] {
        FindingTypeCount.ordered(in: vm.findingsByPath.values).map { (type: $0.type, count: $0.count) }
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView {
                VStack(spacing: 24) {
                    if let progress = vm.dashboardProgress {
                        // A scan is still producing these results. Its progress, not
                        // numbers that climb file by file (DashboardProgress).
                        scanInProgress(progress)
                            .padding(.top, 8)
                    } else {
                        threatGauge
                            .padding(.top, 8)
                        if vm.hasScanned { statTiles }
                        if vm.hasScanned && !findingsByType.isEmpty { breakdownSection }
                        if vm.hasScanned { fileHealthSection }
                    }
                }
                .padding()
            }
            .scrollIndicators(.hidden)
            .background(Color.ferretGroupedBackground)
            .navigationTitle("Dashboard")
            .ferretInlineTitle()
            .toolbar {
                if vm.hasScanned {
                    ToolbarItem(placement: .ferretLeading) {
                        Button {
                            showingExportChooser = true
                        } label: {
                            Label("Export", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                if vm.hasScanned {
                    ToolbarItem(placement: .ferretTrailing) {
                        Button(role: .destructive) {
                            showResetConfirmation = true
                        } label: {
                            Label("Reset", systemImage: "trash")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Reset scan?", isPresented: $showResetConfirmation) {
                Button("Reset", role: .destructive) {
                    vm.resetScan()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This clears all results and returns to the folder picker.")
            }
            .navigationDestination(for: DashboardDest.self) { dest in
                drillDownView(for: dest)
            }
            // UIKit-presented, NOT a nested `.sheet`: DashboardView is presented as a
            // sheet from ContentView and as a fullScreenCover from PhotoScanView, so a
            // sibling `.sheet` here collides with that presentation and the share sheet
            // dismisses itself immediately.
            .shareSheet(items: $exportItems)
            .exportFormatChooser(isPresented: $showingExportChooser) { format in
                do {
                    exportItems = try ReportGenerator.items(
                        format: format, folderName: vm.folderName,
                        documents: vm.documents, findingsByPath: vm.findingsByPath,
                        sensitivity: vm.resultsSensitivity,
                        listingNotice: vm.listingTruncatedNotice)
                } catch {
                    // No file was written, so there is nothing to share: say so.
                    reportWriteError = ReportWriteError(error)
                }
            }
            .reportWriteFailureAlert($reportWriteError)
        }
        // This sheet is hosted above ContentView's blur and can drill into a
        // file detail that reveals raw values — cover it when inactive.
        .privacyObscure(icon: "gauge.with.dots.needle.33percent")
    }

    // MARK: - Drill-down destination resolver

    @ViewBuilder
    private func drillDownView(for dest: DashboardDest) -> some View {
        switch dest {
        case .allFiles:
            DrillDownFileList(title: "All Scanned Files", vm: vm, filter: { _ in true })
        case .highRiskFiles:
            DrillDownFileList(title: "High-Risk Files", vm: vm, filter: { $0.high > 0 })
        case .cleanFiles:
            DrillDownFileList(title: "Clean Files", vm: vm, filter: { $0.isVerifiedClean })
        case .filesWithFindings:
            // The "Total Findings" tile routes here — to the files that contain the
            // findings, the useful destination for acting on them.
            DrillDownFileList(title: "Files with Findings", vm: vm, filter: { $0.findingCount > 0 })
        case .notFullyExaminedFiles:
            // The same filter the tier counts with (filesNotExaminedWithoutFindings), so
            // the list holds exactly the number the legend names. A file that has
            // findings AND was cut short is in the red or orange tier's list, where its
            // row carries the same reason line.
            DrillDownFileList(title: CoverageGapText.title, vm: vm,
                              filter: { $0.findingCount == 0 && $0.notFullyExamined })
        case .findingsOfType(let type):
            // The REAL findings list, type-filtered — not a reveal-less list of its own.
            AllFindingsView(vm: vm, initialType: type, embedded: true)
        case .fileDetail(let path):
            FileFindingsView(path: path, vm: vm)
        case .fileDetailFocused(let path, let focus):
            FileFindingsView(path: path, vm: vm, focusFindingID: focus)
        }
    }

    // MARK: - While a scan is running

    /// In place of the gauge, the tiles and the two breakdowns while a scan is still
    /// producing them: the scan's own progress, in the words and the views the Scan tab
    /// uses for it, and a line saying when the results come back.
    private func scanInProgress(_ progress: DashboardProgress) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(ScanProgressText.dashboardTitle)
                .font(.headline)

            switch progress {
            case .findingFiles(let name, let listing):
                ListingProgressView(folderName: name, progress: listing)
            case .scanningFiles(let done, let total):
                ContentScanProgressView(fraction: ScanProgressText.fraction(done: done, total: total) ?? 0,
                                        done: done, total: total, titleFont: .subheadline)
            case .stillScanning:
                ProgressView(ScanProgressText.dashboardStillScanning)
            }

            Text(ScanProgressText.dashboardNote)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Color.ferretCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("DashboardScanInProgress")
    }

    // MARK: - Threat Gauge

    private var threatGauge: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(Color.ferretGray5, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(135))

                Circle()
                    .trim(from: 0, to: threatLevel.gaugeValue * 0.75)
                    .stroke(
                        AngularGradient(
                            colors: [threatLevel.color.opacity(0.6), threatLevel.color],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 16, lineCap: .round)
                    )
                    .rotationEffect(.degrees(135))
                    .animation(.easeInOut(duration: 0.8), value: threatLevel)

                VStack(spacing: 4) {
                    Image(systemName: threatLevel.icon)
                        .font(.system(size: 36))
                        .foregroundStyle(threatLevel.color)
                    Text(threatLevel.label)
                        .font(.headline)
                        .foregroundStyle(threatLevel.color)
                    if vm.hasScanned {
                        Text(pluralized(vm.totalFindings, "finding"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 180, height: 180)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Risk level: \(threatLevel.label). \(pluralized(vm.totalFindings, "finding")).")

            // Disclose a narrowed scan under the gauge (parity with the results
            // risk banner) so a partial scan never reads as full.
            if vm.hasScanned, let coverageCaveat = vm.coverageCaveat(detectorCount: detectorCount) {
                Text("Scanned with \(coverageCaveat)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }

            if !vm.hasScanned {
                Text("Scan a folder to see what sensitive data it holds")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    // MARK: - Stat Tiles (clickable)

    private var statTiles: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            Button { navPath.append(.allFiles) } label: {
                StatTile(value: "\(vm.documents.count)", label: "Files Scanned",
                         icon: "doc.text.magnifyingglass", color: .blue, drillable: true)
            }.buttonStyle(.plain)

            Button { navPath.append(.filesWithFindings) } label: {
                StatTile(value: "\(vm.totalFindings)", label: "Total Findings",
                         icon: "exclamationmark.triangle.fill",
                         color: vm.totalFindings > 0 ? .orange : .green, drillable: true)
            }.buttonStyle(.plain)

            Button { navPath.append(.highRiskFiles) } label: {
                StatTile(value: "\(vm.totalHigh)", label: "High Risk",
                         icon: "flame.fill", color: vm.totalHigh > 0 ? .red : .green, drillable: true)
            }.buttonStyle(.plain)

            Button { navPath.append(.cleanFiles) } label: {
                StatTile(value: "\(cleanFiles)", label: "Clean Files",
                         icon: "checkmark.shield.fill", color: .green, drillable: true)
            }.buttonStyle(.plain)
        }
    }

    // MARK: - Breakdown by Type (clickable rows)

    /// The types actually drawn. Capped until expanded — but the cap is DISCLOSED below,
    /// because a list silently truncated at 8 reads as "these are all the types found".
    private var shownTypes: [(type: String, count: Int)] {
        showAllTypes ? findingsByType : Array(findingsByType.prefix(Self.typeRowCap))
    }

    private static let typeRowCap = 8

    private var breakdownSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Findings by Type")
                .font(.headline)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(shownTypes, id: \.type) { item in
                    Button { navPath.append(.findingsOfType(item.type)) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: Finding.icon(forType: item.type))
                                .foregroundStyle(.tint)
                                .frame(width: 24)

                            Text(Finding.title(forType: item.type))
                                .font(.subheadline)
                                .foregroundStyle(.primary)

                            Spacer()

                            Text("\(item.count)")
                                .font(.subheadline.bold())
                                .foregroundStyle(.secondary)

                            barIndicator(count: item.count)

                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        // The WHOLE row is the target. With `.plain`, only the label's
                        // opaque content is hit-testable — and this row is mostly a
                        // Spacer between the type name and its count, so a tap anywhere
                        // in that gap (i.e. most of the row) did nothing at all. It
                        // looked like the breakdown simply did not drill in.
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if item.type != shownTypes.last?.type {
                        Divider().padding(.leading, 48)
                    }
                }
            }
            .background(Color.ferretCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            // Say what is not shown. Without this the list looked complete at 8 types,
            // so a finding type past the cap was invisible with nothing hinting at it.
            if findingsByType.count > Self.typeRowCap {
                Button {
                    showAllTypes.toggle()
                } label: {
                    Text(showAllTypes
                         ? "Show fewer"
                         : "Show all \(findingsByType.count) types "
                           + "(\(findingsByType.count - Self.typeRowCap) more)")
                        .font(.caption)
                }
                .padding(.horizontal, 4)
                .accessibilityIdentifier("ShowAllTypes")
            }
        }
    }

    private func barIndicator(count: Int) -> some View {
        let maxCount = findingsByType.first?.count ?? 1
        let fraction = CGFloat(count) / CGFloat(max(maxCount, 1))
        return RoundedRectangle(cornerRadius: 3)
            .fill(Color.accentColor.opacity(0.7))
            .frame(width: 40 * fraction, height: 6)
    }

    // MARK: - File Health (clickable segments)

    private var fileHealthSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("File Health")
                .font(.headline)
                .padding(.horizontal, 4)

            // Proportional stacked bar: high-risk (red) · other findings (orange) ·
            // not fully examined (yellow) · clean (green) · skipped (gray). The
            // yellow tier is carved OUT of green rather than added on top, so the
            // segments still sum to `total`. GeometryReader so it fills the card
            // width on any device (a fixed width could clip or look absent).
            GeometryReader { geo in
                let total = max(vm.documents.count + vm.skipped, 1)
                let w = geo.size.width
                HStack(spacing: 0) {
                    if vm.filesWithHigh > 0 {
                        Rectangle().fill(Color.red)
                            .frame(width: CGFloat(vm.filesWithHigh) / CGFloat(total) * w)
                            .contentShape(Rectangle())
                            .onTapGesture { navPath.append(.highRiskFiles) }
                    }
                    if vm.filesWithFindingsNoHigh > 0 {
                        Rectangle().fill(Color.orange)
                            .frame(width: CGFloat(vm.filesWithFindingsNoHigh) / CGFloat(total) * w)
                            .contentShape(Rectangle())
                            .onTapGesture { navPath.append(.filesWithFindings) }
                    }
                    if notExaminedFiles > 0 {
                        Rectangle().fill(Color.yellow)
                            .frame(width: CGFloat(notExaminedFiles) / CGFloat(total) * w)
                            .contentShape(Rectangle())
                            .onTapGesture { navPath.append(.notFullyExaminedFiles) }
                    }
                    if cleanFiles > 0 {
                        Rectangle().fill(Color.green)
                            .frame(width: CGFloat(cleanFiles) / CGFloat(total) * w)
                            .contentShape(Rectangle())
                            .onTapGesture { navPath.append(.cleanFiles) }
                    }
                    if unscannedFiles > 0 {
                        Rectangle().fill(Color.ferretGray4)
                            .frame(width: CGFloat(unscannedFiles) / CGFloat(total) * w)
                    }
                }
            }
            .frame(height: 44)
            .clipShape(Capsule())

            // Legend — only tiers that are present; high-risk shown in red.
            HStack(spacing: 16) {
                if vm.filesWithHigh > 0 {
                    Button { navPath.append(.highRiskFiles) } label: {
                        legendDot(color: .red, label: "\(vm.filesWithHigh) high-risk")
                    }.buttonStyle(.plain)
                }
                if vm.filesWithFindingsNoHigh > 0 {
                    Button { navPath.append(.filesWithFindings) } label: {
                        legendDot(color: .orange, label: "\(vm.filesWithFindingsNoHigh) with findings")
                    }.buttonStyle(.plain)
                }
                if notExaminedFiles > 0 {
                    Button { navPath.append(.notFullyExaminedFiles) } label: {
                        legendDot(color: .yellow, label: "\(notExaminedFiles) not fully examined")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("FileHealthNotFullyExamined")
                }
                Button { navPath.append(.cleanFiles) } label: {
                    legendDot(color: .green, label: "\(cleanFiles) clean")
                }.buttonStyle(.plain)
                if unscannedFiles > 0 {
                    legendDot(color: Color.ferretGray4, label: "\(unscannedFiles) not scanned")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color.ferretCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
        }
    }

}

// MARK: - Drill-down: File List (with sort + drill into FileFindingsView)

private enum FileSort: String, CaseIterable {
    case name = "Name"
    case findingsDesc = "Most findings"
    case highFirst = "High-risk first"
}

private struct DrillDownFileList: View {
    let title: String
    @ObservedObject var vm: ScanViewModel
    let filter: (FileFindings) -> Bool
    @State private var sort: FileSort = .name

    private var files: [(name: String, path: String, findings: FileFindings)] {
        let base = vm.findingsByPath.filter { filter($0.value) }
            .map { (name: $0.value.name, path: $0.key, findings: $0.value) }
        switch sort {
        case .name:
            return base.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .findingsDesc:
            return base.sorted { $0.findings.findingCount > $1.findings.findingCount }
        case .highFirst:
            return base.sorted { ($0.findings.high, $0.findings.findingCount) > ($1.findings.high, $1.findings.findingCount) }
        }
    }

    var body: some View {
        List {
            if files.isEmpty {
                ContentUnavailableCompat(
                    title: "Nothing here",
                    message: "No files fall into this category.",
                    systemImage: "checkmark.circle")
            }
            ForEach(files, id: \.path) { file in
                NavigationLink(value: DashboardDest.fileDetail(file.path)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name)
                                .font(.subheadline)
                            if file.findings.findingCount > 0 {
                                HStack(spacing: 6) {
                                    if file.findings.high > 0 {
                                        Text("\(file.findings.high) high")
                                            .foregroundStyle(.red)
                                    }
                                    if file.findings.medium > 0 {
                                        Text("\(file.findings.medium) medium")
                                            .foregroundStyle(.orange)
                                    }
                                    if file.findings.low > 0 {
                                        Text("\(file.findings.low) low")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .font(.caption)
                            } else if file.findings.isVerifiedClean {
                                Text("Clean")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                            // A file that was not fully examined says why, in every list
                            // it appears in, and is never labelled Clean: this row used
                            // to say "Clean" for any file with no findings, including one
                            // that could not be opened (visible in All Scanned Files).
                            CoverageGapReasonLine(file: file.findings)
                        }
                        Spacer()
                        if file.findings.findingCount > 0 {
                            Text("\(file.findings.findingCount)")
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if file.findings.high > 0 {
                            Image(systemName: "flame.fill")
                                .foregroundStyle(.red)
                                .font(.caption)
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .ferretInlineTitle()
        .toolbar {
            ToolbarItem(placement: .ferretTrailing) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(FileSort.allCases, id: \.self) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Sort")
            }
        }
        // No local String destination: file drill-in pushes DashboardDest.fileDetail,
        // handled by the single root destination on the Dashboard's NavigationStack.
    }
}

// MARK: - Drill-down: Findings of a specific type (with sort + drill into file)

// (StatTile is defined in Components/StatTile.swift — shared with Insights.)
// (ThreatLevel is defined in ThreatLevel.swift — shared across Home, Scan, Dashboard.)
