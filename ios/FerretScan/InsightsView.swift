// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import Charts
import WidgetKit

/// How the scan-history list is bucketed. Grouping keeps a long history (up to
/// 1000 records) navigable — and collapsed periods don't render their rows.
enum HistoryGrouping: String, CaseIterable, Identifiable {
    case none = "Flat"
    case week = "Week"
    case month = "Month"
    var id: String { rawValue }
    var menuLabel: String { self == .none ? "Flat list" : "By \(rawValue.lowercased())" }
}

struct InsightsView: View {
    @ObservedObject var store: InsightsStore
    /// When true, this is a tab root (no dismiss/Done — the tab bar is the exit).
    /// When false (legacy sheet presentation), it shows a Done button.
    var embedInNavigationStack: Bool = false
    @Environment(\.dismiss) private var dismiss
    @State private var showingResetConfirm = false
    @State private var navPath: [UUID] = []
    @State private var historyGrouping: HistoryGrouping = .month
    /// How the "All-Time" breakdown is grouped (Type / Risk / Location).
    @State private var breakdownDimension: InsightsStore.BreakdownDimension = .type
    /// Which period sections are open. Seeded to the most recent period so the
    /// list opens showing recent activity, older periods collapsed.
    @State private var expandedPeriods: Set<String> = []
    @State private var didSeedExpansion = false

    var body: some View {
        NavigationStack(path: $navPath) {
            Group {
                if store.records.isEmpty {
                    emptyState
                } else {
                    content
                }
            }
            .background(Color.ferretGroupedBackground)
            .navigationTitle("Insights")
            .ferretInlineTitle()
            .navigationDestination(for: UUID.self) { id in
                if let record = store.findingsForRecord(id) {
                    ScanRecordDetailView(record: record, showsDone: false)
                }
            }
            .toolbar {
                if !embedInNavigationStack {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                if !store.records.isEmpty {
                    ToolbarItem(placement: .ferretBottomBar) {
                        Button(role: .destructive) { showingResetConfirm = true } label: {
                            Label("Clear History", systemImage: "trash")
                        }
                    }
                }
            }
            .confirmationDialog("Clear scan history?", isPresented: $showingResetConfirm) {
                Button("Clear History", role: .destructive) {
                    store.reset()
                    NotificationManager.clearBadge()   // no findings remain
                    // Reset the home-screen widget too, so it doesn't keep
                    // showing the pre-clear exposure counts.
                    WidgetData.clear()
                    WidgetCenter.shared.reloadAllTimelines()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes your scan history and resets your all-time totals. Your files are not affected.")
            }
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("No scan history yet")
                .font(.headline)
            Text("Scan a folder and your results will appear here over time, showing trends and new discoveries.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Content

    private var content: some View {
        ScrollView {
            VStack(spacing: 24) {
                summaryTiles
                trendChart
                findingsByTypeSection
                recentScansSection
            }
            .padding()
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Summary Tiles

    private var summaryTiles: some View {
        let exposure = store.currentExposure.total
        return VStack(spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                // "Active findings" is the SAME number as Home's "Overall" card —
                // raw findings across the latest scan of each location. It drops as
                // you clean things up and re-scan.
                StatTile(value: "\(exposure)", label: "Active Findings",
                         icon: "exclamationmark.shield.fill", color: exposure > 0 ? .orange : .green)
                // "All-time total" is the running, de-duplicated count across every
                // scan ever — deliberately a different (usually larger) number.
                StatTile(value: "\(store.totalUniqueFindings)", label: "All-Time Total",
                         icon: "clock.arrow.circlepath", color: store.totalUniqueFindings > 0 ? .orange : .green)
                StatTile(value: "\(store.lastScanNewFindings)", label: "New (Last Scan)",
                         icon: "sparkles", color: store.lastScanNewFindings > 0 ? .blue : .green)
                StatTile(value: "\(store.totalScans)", label: "Scans Completed",
                         icon: "magnifyingglass", color: .blue)
            }
            // One line so the two headline numbers never look like a bug: one is
            // "now", the other is "ever".
            Text("“Active findings” reflects each location as of the last time you scanned it — re-scan to refresh after changing or deleting files. “All-time total” counts every distinct finding you’ve ever found and only grows.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.top, 2)
        }
    }

    // MARK: - Trend Chart

    private var trendChart: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header: title + the live "active findings" total, so the chart's
            // per-scan line always has the current headline number beside it.
            HStack(alignment: .firstTextBaseline) {
                Text("Risk Trend")
                    .font(.headline)
                Spacer()
                Text("\(store.currentExposure.total) active")
                    .font(.subheadline.bold())
                    .foregroundStyle(store.currentExposure.total > 0 ? .orange : .green)
            }
            .padding(.horizontal, 4)

            let data = store.trendData()

            Chart {
                ForEach(data) { point in
                    // ACTIVE findings across all locations as of each scan — the
                    // running "Overall" total. Rises when a new/worse location is
                    // scanned; falls when a location is re-scanned and comes back
                    // cleaner. The last point equals the "active" number above.
                    LineMark(
                        x: .value("Date", point.date),
                        y: .value("Active", point.activeExposure)
                    )
                    .foregroundStyle(.blue)
                    .interpolationMethod(.catmullRom)
                    .symbol(Circle().strokeBorder(lineWidth: 2))

                    // New (not-seen-before) findings surfaced by that scan.
                    BarMark(
                        x: .value("Date", point.date),
                        y: .value("New", point.newCount),
                        width: .fixed(8)
                    )
                    .foregroundStyle(.orange.opacity(0.6))
                    .cornerRadius(4)
                }
            }
            .chartYAxisLabel("Findings")
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    AxisGridLine()
                }
            }
            .frame(height: 200)
            .padding(12)
            .background(Color.ferretCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            HStack(spacing: 16) {
                legendItem(color: .blue, shape: "line.diagonal", label: "Active findings")
                legendItem(color: .orange, shape: "chart.bar.fill", label: "New per scan")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func legendItem(color: Color, shape: String, label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: shape)
                .foregroundStyle(color)
                .font(.caption2)
            Text(label)
        }
    }

    // MARK: - Findings by Type (cumulative)

    private var findingsByTypeSection: some View {
        let rows = store.uniqueFindings(by: breakdownDimension)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("All-Time Breakdown")
                    .font(.headline)
                Spacer()
                // Group the breakdown by type, risk, or location.
                Picker("Group by", selection: $breakdownDimension) {
                    ForEach(InsightsStore.BreakdownDimension.allCases) { d in
                        Text(d.rawValue).tag(d)
                    }
                }
                .pickerStyle(.menu)
                .font(.subheadline)
            }
            .padding(.horizontal, 4)

            if rows.isEmpty {
                Text("No findings recorded yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    let shown = Array(rows.prefix(10))
                    ForEach(shown) { row in
                        HStack(spacing: 12) {
                            Image(systemName: breakdownIcon(row.key))
                                .foregroundStyle(breakdownTint(row.key))
                                .frame(width: 24)
                            Text(breakdownLabel(row.key))
                                .font(.subheadline)
                            Spacer()
                            Text("\(row.count)")
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        if row.id != shown.last?.id {
                            Divider().padding(.leading, 48)
                        }
                    }
                }
                .background(Color.ferretCardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    /// Row presentation for the current breakdown dimension.
    private func breakdownLabel(_ key: String) -> String {
        switch breakdownDimension {
        case .type: return Finding.title(forType: key)
        case .risk: return Confidence(rawValue: key)?.label ?? key.capitalized
        case .location: return key.isEmpty ? "This device" : key
        }
    }
    private func breakdownIcon(_ key: String) -> String {
        switch breakdownDimension {
        case .type: return Finding.icon(forType: key)
        case .risk: return "gauge.with.dots.needle.33percent"
        case .location: return key == "Photos" ? "photo" : "folder"
        }
    }
    private func breakdownTint(_ key: String) -> Color {
        if breakdownDimension == .risk { return Confidence(rawValue: key)?.color ?? .secondary }
        return .accentColor
    }

    // MARK: - Recent Scans

    /// A period bucket of scan records (already newest-first), keyed by a stable
    /// string (used for expand/collapse) with a human title + total findings.
    private struct HistoryBucket: Identifiable {
        let id: String
        let title: String
        let records: [ScanRecord]
        var totalFindings: Int { records.reduce(0) { $0 + $1.totalFindings } }
    }

    /// Newest-first records bucketed by the current grouping. `.none` returns a
    /// single bucket so the rendering path is uniform.
    private var historyBuckets: [HistoryBucket] {
        let recs = store.records.reversed()   // newest first
        guard historyGrouping != .none else {
            return [HistoryBucket(id: "all", title: "All scans", records: Array(recs))]
        }
        let cal = Calendar.current
        var order: [String] = []
        var groups: [String: [ScanRecord]] = [:]
        var titles: [String: String] = [:]
        for r in recs {
            let key: String
            let title: String
            switch historyGrouping {
            case .week:
                let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: r.date)
                key = "W\(comps.yearForWeekOfYear ?? 0)-\(comps.weekOfYear ?? 0)"
                title = Self.weekTitle(for: r.date, calendar: cal)
            case .month:
                let comps = cal.dateComponents([.year, .month], from: r.date)
                key = "M\(comps.year ?? 0)-\(comps.month ?? 0)"
                title = r.date.formatted(.dateTime.month(.wide).year())
            case .none:
                key = "all"; title = "All scans"
            }
            if groups[key] == nil { order.append(key); titles[key] = title }
            groups[key, default: []].append(r)
        }
        return order.map { HistoryBucket(id: $0, title: titles[$0] ?? $0, records: groups[$0] ?? []) }
    }

    private static func weekTitle(for date: Date, calendar: Calendar) -> String {
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: date) else {
            return date.formatted(.dateTime.month().day())
        }
        let start = interval.start
        let end = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let s = start.formatted(.dateTime.month(.abbreviated).day())
        let e = end.formatted(.dateTime.month(.abbreviated).day())
        return "Week of \(s) – \(e)"
    }

    private var recentScansSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Scan History")
                    .font(.headline)
                Spacer()
                // Group-by control: keeps a long history navigable.
                Menu {
                    Picker("Group by", selection: $historyGrouping) {
                        ForEach(HistoryGrouping.allCases) { g in
                            Text(g.menuLabel).tag(g)
                        }
                    }
                } label: {
                    Label(historyGrouping.menuLabel, systemImage: "calendar")
                        .font(.caption)
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if historyGrouping == .none {
                    // Flat list — cap the render at the most recent 50 rows.
                    let recs = Array(historyBuckets.first?.records.prefix(50) ?? [])
                    ForEach(recs) { record in
                        historyRow(record)
                        if record.id != recs.last?.id { Divider().padding(.leading, 12) }
                    }
                } else {
                    ForEach(historyBuckets) { bucket in
                        periodSection(bucket)
                        if bucket.id != historyBuckets.last?.id { Divider() }
                    }
                }
            }
            .background(Color.ferretCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            if historyGrouping == .none && store.records.count > 50 {
                Text("Showing the 50 most recent of \(store.records.count) scans. Group by week or month to browse older activity.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .onAppear {
            // Open the most recent period on first appearance, so the list lands on
            // recent activity with older periods collapsed.
            guard !didSeedExpansion, let first = historyBuckets.first else { return }
            expandedPeriods = [first.id]
            didSeedExpansion = true
        }
        .onChange(of: historyGrouping) { _ in
            // Bucket IDs are grouping-specific (month vs week keys), so re-seed the
            // open period when the user switches grouping — otherwise every section
            // would render collapsed (the old keys match nothing).
            expandedPeriods = historyBuckets.first.map { [$0.id] } ?? []
        }
    }

    /// A collapsible period header + its rows (rows render only when expanded).
    @ViewBuilder
    private func periodSection(_ bucket: HistoryBucket) -> some View {
        let isOpen = expandedPeriods.contains(bucket.id)
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                if isOpen { expandedPeriods.remove(bucket.id) }
                else { expandedPeriods.insert(bucket.id) }
            }
        } label: {
            HStack {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(bucket.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(pluralized(bucket.records.count, "scan")) · \(pluralized(bucket.totalFindings, "finding"))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if isOpen {
            ForEach(bucket.records) { record in
                Divider().padding(.leading, 12)
                historyRow(record)
            }
        }
    }

    /// One tappable scan row (drills into that scan's detail).
    private func historyRow(_ record: ScanRecord) -> some View {
        Button { navPath.append(record.id) } label: {
            HStack {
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
                VStack(alignment: .trailing, spacing: 2) {
                    Text(pluralized(record.totalFindings, "finding"))
                        .font(.caption)
                        .foregroundStyle(.primary)
                    if record.newFindingsCount > 0 {
                        Text("+\(record.newFindingsCount) new")
                            .font(.caption2.bold())
                            .foregroundStyle(.blue)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            // Whole row tappable: `.plain` hit-tests only opaque label content, so the
            // Spacer between the scan name and its counts was a dead zone.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Scan Record Detail

struct ScanRecordDetailView: View {
    let record: ScanRecord
    /// When true, show a Done button (presented as a sheet). As a pushed view
    /// (from Home / Insights history) the back button is the exit.
    var showsDone: Bool = true
    @Environment(\.dismiss) private var dismiss

    private var threat: ThreatLevel {
        .from(hasScanned: true, high: record.highCount,
              medium: record.mediumCount, low: record.lowCount)
    }

    /// Stable ordinal for each photo-identity path in this record, so multiple
    /// photos render as "Photo 1", "Photo 2"… instead of all collapsing to
    /// "Photo" (the human "Photo N" label lives in FileFindings.name, which the
    /// persisted signature doesn't carry — so we number by sorted content hash).
    private var photoOrdinals: [String: Int] {
        let photoPaths = Set(record.findings.map(\.filePath))
            .filter { $0.hasPrefix("photo:") }.sorted()
        return Dictionary(uniqueKeysWithValues:
            photoPaths.enumerated().map { ($1, $0 + 1) })
    }

    /// Friendly name for a finding's location. Photo scans use a content-hash
    /// identity (`photo:<hash>`); show a numbered "Photo N" rather than the hash.
    private func displayName(_ path: String) -> String {
        if path.hasPrefix("photo:") {
            if let n = photoOrdinals[path], photoOrdinals.count > 1 { return "Photo \(n)" }
            return "Photo"
        }
        return path.displaySafeFileName
    }

    var body: some View {
        List {
                Section {
                    HStack(spacing: 16) {
                        Image(systemName: threat.icon)
                            .font(.system(size: 34))
                            .foregroundStyle(threat.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(threat.label)
                                .font(.title3.bold())
                                .foregroundStyle(threat.color)
                            Text("\(pluralized(record.totalFindings, "finding")) in \(record.folderName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }
                Section("Overview") {
                    LabeledContent("Location", value: record.folderName)
                    LabeledContent("Date", value: record.date.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Files Scanned", value: "\(record.totalFiles)")
                    LabeledContent("Total Findings", value: "\(record.totalFindings)")
                    LabeledContent("New Findings", value: "\(record.newFindingsCount)")
                }
                Section("How Sure We Are") {
                    HStack {
                        ConfidencePill(label: "High", count: record.highCount, color: .red)
                        ConfidencePill(label: "Medium", count: record.mediumCount, color: .orange)
                        ConfidencePill(label: "Low", count: record.lowCount, color: .secondary)
                    }
                }
                Section {
                    let grouped = Dictionary(grouping: record.findings, by: \.filePath)
                    ForEach(grouped.keys.sorted(), id: \.self) { path in
                        let sigs = grouped[path] ?? []
                        DisclosureGroup("\(displayName(path)) (\(sigs.count))") {
                            ForEach(Array(sigs.enumerated()), id: \.offset) { _, sig in
                                HStack {
                                    Text(Finding.title(forType: sig.type))
                                        .font(.caption)
                                    Spacer()
                                    Text("Line \(sig.line)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Findings by File")
                } footer: {
                    // Since FindingSignature gained `occurrence`, distinct values that
                    // merely share a masked shape no longer merge — so a remaining
                    // difference really is an identical repeat, which is what this copy
                    // always claimed. Before the fix it also (wrongly) covered different
                    // values collapsing together.
                    if record.totalFindings != record.findings.count {
                        Text("Identical repeats are grouped here — the same value on the same line shows once — so \(record.totalFindings) findings appear as \(pluralized(record.findings.count, "row")).")
                    }
                }
        }
        .navigationTitle("Scan Detail")
        .ferretInlineTitle()
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct ConfidencePill: View {
    let label: String
    let count: Int
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text("\(count)")
                .font(.title3.bold())
                .foregroundStyle(count > 0 ? color : .secondary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(count > 0 ? 0.1 : 0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Insight Tile

// (StatTile is defined in Components/StatTile.swift — shared with the Dashboard;
// Insights uses it read-only, i.e. without `drillable`.)
