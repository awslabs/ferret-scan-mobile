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
                    riskCards
                    if showLaunchPad { launchPad }
                    if !recentLocations.isEmpty { recentSection }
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
                                     hideLowConfidence: settings.hideLowConfidence,
                                     allDetectorsDisabled: settings.allDetectorsDisabled)
                    vm.scan(thenScanContents: true)
                }
            }) {
                SettingsView(settings: settings, currentFolder: vm.folder)
            }
            #if os(iOS)
            .sheet(isPresented: $showingPhotoScan) {
                PhotoScanView(settings: settings, insightsStore: insightsStore)
            }
            #endif
        }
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
                Text("Scan a folder or your photos below to see what sensitive data you’re holding.")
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

    // MARK: - Launch pad

    /// Whether to offer the "Scan Something" tiles.
    ///
    /// On macOS they are ONBOARDING, not navigation: the sidebar (Files / Photos,
    /// ⌘2 / ⌘3) is always on screen and is where a desktop user expects to switch
    /// surfaces, so once there is history the tiles are a third duplicate route to
    /// somewhere already one click away. They stay for a first run, when Home is
    /// otherwise an empty set of dials and the user needs a way in.
    ///
    /// On iOS they are the PRIMARY affordance — there is no persistent sidebar, so
    /// they always show.
    private var showLaunchPad: Bool {
        #if os(macOS)
        #if DEBUG
        if LaunchOptions.forceLaunchPad { return true }
        #endif
        return !hasHistory
        #else
        return true
        #endif
    }

    private var launchPad: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scan Something")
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
