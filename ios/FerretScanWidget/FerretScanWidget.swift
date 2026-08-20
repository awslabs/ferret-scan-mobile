// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import WidgetKit
import SwiftUI

// Lock Screen redaction: the finding COUNT and the PII-type names are marked
// .privacySensitive(), so iOS blanks them while the device is locked and renders
// them normally once unlocked. The 2026-08-19 audit REJECTED this as a
// vulnerability and that reading is right — the app-icon badge already publishes
// the same count to the Home Screen by design (ContentView sets it from
// currentExposure.total), the widget is opt-in, and lock-screen visibility is the
// user's own iOS setting. It is taken as the cheap hardening it is: the snapshot
// never holds raw values (threat-model I-3), and now the aggregates do not sit on a
// locked screen either.

@main
struct FerretScanWidgetBundle: WidgetBundle {
    var body: some Widget {
        FerretScanWidget()
    }
}

struct FerretScanWidget: Widget {
    let kind = "FerretScanWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            FerretScanWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Ferret Scan")
        .description("See your sensitive data scan status at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Timeline

struct ScanEntry: TimelineEntry {
    let date: Date
    let data: WidgetData
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> ScanEntry {
        ScanEntry(date: .now, data: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (ScanEntry) -> Void) {
        completion(ScanEntry(date: .now, data: WidgetData.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScanEntry>) -> Void) {
        let entry = ScanEntry(date: .now, data: WidgetData.read())
        let timeline = Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(900)))
        completion(timeline)
    }
}

// MARK: - Entry View

struct FerretScanWidgetEntryView: View {
    @Environment(\.widgetFamily) var family
    let entry: ScanEntry

    private var threat: ThreatLevel {
        ThreatLevel(rawValue: entry.data.threatLevel) ?? .notScanned
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall: smallView
            case .systemMedium: mediumView
            default: largeView
            }
        }
        .widgetBackground(threat: threat)
    }

    // MARK: Small (2x2) — Glanceable status

    private var smallView: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(threat.color.opacity(0.15))
                    .frame(width: 56, height: 56)
                Image(systemName: threat.icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(threat.color)
            }
            Text(entry.data.totalFindings > 0 ? "\(entry.data.totalFindings)" : threat.label)
                .privacySensitive()
                .font(entry.data.totalFindings > 0 ? .title2.bold().monospacedDigit() : .caption.bold())
                .foregroundStyle(threat.color)
            if let date = entry.data.lastScanDate {
                Text(date, style: .relative)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Medium (4x2) — Status + context

    private var mediumView: some View {
        HStack(spacing: 0) {
            // Left: threat status
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(threat.color.opacity(0.15))
                        .frame(width: 48, height: 48)
                    Image(systemName: threat.icon)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(threat.color)
                }
                Text(threat.label)
                    .font(.caption.bold())
                    .foregroundStyle(threat.color)
                if entry.data.totalFindings > 0 {
                    Text("\(entry.data.totalFindings) active")
                        .privacySensitive()
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)

            // Divider
            RoundedRectangle(cornerRadius: 1)
                .fill(.quaternary)
                .frame(width: 1, height: 60)

            // Right: details
            VStack(alignment: .leading, spacing: 6) {
                if let date = entry.data.lastScanDate {
                    Label(date, style: .relative)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .labelStyle(WidgetLabelStyle())
                }
                if !entry.data.folderName.isEmpty {
                    Label(entry.data.folderName, systemImage: "folder.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                ForEach(entry.data.topTypes.prefix(3), id: \.type) { item in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(threat.color)
                            .frame(width: 3, height: 12)
                        Text(WidgetData.friendlyType(item.type))
                            .privacySensitive()
                            .font(.system(size: 10))
                            .lineLimit(1)
                        Spacer()
                        Text("\(item.count)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(threat.color)
                    }
                }
            }
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
    }

    // MARK: Large (4x4) — Mini dashboard

    private var largeView: some View {
        VStack(spacing: 12) {
            // Header with gauge
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(threat.color.opacity(0.15))
                        .frame(width: 50, height: 50)
                    Image(systemName: threat.icon)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(threat.color)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(threat.label)
                        .font(.headline)
                        .foregroundStyle(threat.color)
                    if let date = entry.data.lastScanDate {
                        Text(date, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(entry.data.totalFindings)")
                        .privacySensitive()
                        .font(.system(size: 34, weight: .bold).monospacedDigit())
                        .foregroundStyle(threat.color)
                    Text("active")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            // Stats row — reflects the data we actually have: how many places are
            // scanned, and the High/Medium breakdown of active findings. (There's
            // no per-file clean count at this level, so we don't fake a "Clean 0".)
            HStack(spacing: 8) {
                MiniStat(value: entry.data.filesScanned,
                         label: entry.data.filesScanned == 1 ? "Location" : "Locations", color: .blue)
                MiniStat(value: entry.data.highCount, label: "High", color: .red)
                MiniStat(value: entry.data.mediumCount, label: "Medium", color: .orange)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
            .background(Color(.systemGray6).opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            // Type breakdown
            VStack(spacing: 6) {
                ForEach(entry.data.topTypes.prefix(5), id: \.type) { item in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(threat.color.opacity(0.7))
                            .frame(width: 3, height: 14)
                        Text(WidgetData.friendlyType(item.type))
                            .privacySensitive()
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text("\(item.count)")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(.secondary)
                        // Proportional bar
                        let maxCount = entry.data.topTypes.first?.count ?? 1
                        RoundedRectangle(cornerRadius: 3)
                            .fill(threat.color.opacity(0.4))
                            .frame(width: CGFloat(item.count) / CGFloat(max(maxCount, 1)) * 50, height: 6)
                    }
                }
            }
            Spacer(minLength: 0)
            if !entry.data.folderName.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 9))
                    Text(entry.data.folderName)
                        .font(.system(size: 9))
                        .lineLimit(1)
                }
                .foregroundStyle(.tertiary)
            }
        }
        .padding(16)
    }
}

// MARK: - Mini Stat Tile

private struct MiniStat: View {
    let value: Int
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(value > 0 ? color : .secondary)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Widget Label Style

private struct WidgetLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "clock")
                .font(.system(size: 9))
            configuration.title
        }
    }
}

// MARK: - Label convenience for Date

private extension Label where Title == Text, Icon == Image {
    init(_ date: Date, style: Text.DateStyle) {
        self.init {
            Text(date, style: style)
        } icon: {
            Image(systemName: "clock")
        }
    }
}

// MARK: - Widget Background

extension View {
    func widgetBackground(threat: ThreatLevel) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            return AnyView(
                self.containerBackground(for: .widget) {
                    ZStack {
                        Color(.systemBackground)
                        LinearGradient(
                            colors: [threat.color.opacity(0.05), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                }
            )
        } else {
            return AnyView(
                self.background(
                    ZStack {
                        Color(.systemBackground)
                        LinearGradient(
                            colors: [threat.color.opacity(0.05), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                )
            )
        }
    }
}
