// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// MARK: - Dashboard Destination (drill-down targets)

private enum DashboardDest: Hashable {
    case allFiles
    case highRiskFiles
    case cleanFiles
    case filesWithFindings
    case findingsOfType(String)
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
    /// Optional "scanned with N of M detectors · low-confidence hidden" disclosure,
    /// shown under the gauge so a narrowed scan never reads as full. nil = full scan.
    var coverageCaveat: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var navPath: [DashboardDest] = []
    @State private var exportItems: [Any]?
    @State private var showingExportChooser = false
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
        var counts: [String: Int] = [:]
        for file in vm.findingsByPath.values {
            for f in file.findings { counts[f.type, default: 0] += 1 }
        }
        return counts.sorted { $0.value > $1.value }.map { (type: $0.key, count: $0.value) }
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView {
                VStack(spacing: 24) {
                    threatGauge
                        .padding(.top, 8)
                    if vm.hasScanned { statTiles }
                    if vm.hasScanned && !findingsByType.isEmpty { breakdownSection }
                    if vm.hasScanned { fileHealthSection }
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
                exportItems = ReportGenerator.items(
                    format: format, folderName: vm.folderName,
                    documents: vm.documents, findingsByPath: vm.findingsByPath)
            }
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
        case .findingsOfType(let type):
            DrillDownTypeFindingsList(title: Finding.title(forType: type), type: type, vm: vm)
        case .fileDetail(let path):
            FileFindingsView(path: path, vm: vm)
        case .fileDetailFocused(let path, let focus):
            FileFindingsView(path: path, vm: vm, focusFindingID: focus)
        }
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
            if vm.hasScanned, let coverageCaveat {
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

    private var breakdownSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Findings by Type")
                .font(.headline)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(findingsByType.prefix(8), id: \.type) { item in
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
                    }
                    .buttonStyle(.plain)

                    if item.type != findingsByType.prefix(8).last?.type {
                        Divider().padding(.leading, 48)
                    }
                }
            }
            .background(Color.ferretCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))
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
                    legendDot(color: .yellow, label: "\(notExaminedFiles) not fully examined")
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
                            } else {
                                Text("Clean")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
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

private struct DrillDownTypeFindingsList: View {
    let title: String
    let type: String
    @ObservedObject var vm: ScanViewModel
    @State private var sort: TypeFindingSort = .confidence

    private enum TypeFindingSort: String, CaseIterable {
        case confidence = "Most sure first"
        case file = "File name"
        case line = "Line number"
    }

    private var matchingEntries: [(file: FileFindings, findings: [Finding])] {
        vm.findingsByPath.values
            .compactMap { file -> (file: FileFindings, findings: [Finding])? in
                let typed = file.findings.filter { $0.type == type }
                return typed.isEmpty ? nil : (file: file, findings: typed)
            }
            .sorted { $0.file.name.localizedStandardCompare($1.file.name) == .orderedAscending }
    }

    private var allFindings: [(id: String, finding: Finding, fileName: String, filePath: String)] {
        var result: [(id: String, finding: Finding, fileName: String, filePath: String)] = []
        for entry in matchingEntries {
            for f in entry.findings {
                result.append((id: f.qualifiedID(inFileAt: entry.file.path), finding: f,
                               fileName: entry.file.name, filePath: entry.file.path))
            }
        }
        switch sort {
        case .confidence:
            result.sort { ($0.finding.confidence.sortRank, -$0.finding.confidenceScore) < ($1.finding.confidence.sortRank, -$1.finding.confidenceScore) }
        case .file:
            result.sort { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
        case .line:
            result.sort { $0.finding.line < $1.finding.line }
        }
        return result
    }

    var body: some View {
        List {
            // Key on a FILE-QUALIFIED id: Finding.id excludes the file path, so two
            // files with the same-shape finding on the same line would collide and
            // SwiftUI would drop/mis-tap rows.
            ForEach(allFindings, id: \.id) { entry in
                NavigationLink(value: DashboardDest.fileDetailFocused(path: entry.filePath,
                                                                      focus: entry.id)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.fileName)
                                .font(.subheadline)
                            HStack(spacing: 8) {
                                Text("Line \(entry.finding.line)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if !entry.finding.masked.isEmpty {
                                    Text(entry.finding.masked)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        Spacer()
                        Text(entry.finding.confidence.label)
                            .font(.caption.bold())
                            .foregroundStyle(entry.finding.confidence.color)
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
                        ForEach(TypeFindingSort.allCases, id: \.self) { s in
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

// MARK: - Stat Tile

// (StatTile is defined in Components/StatTile.swift — shared with Insights.)
// (ThreatLevel is defined in ThreatLevel.swift — shared across Home, Scan, Dashboard.)
