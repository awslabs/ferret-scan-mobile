// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import AppKit

/// Settings ▸ Places: every place Scan My Mac covers, its state, and the one button that
/// fixes it (issue #78).
///
/// One row per offered place (Downloads, Desktop, Documents, iCloud Drive), then the other
/// folders the person allowed, then "Another folder…". What each row says and offers is
/// decided in MacPlaces.row(for:) so it can be unit-tested; this view only lays it out.
/// The rows are re-read when the pane appears and whenever the app becomes active, which
/// is when a person comes back from System Settings or the Finder having changed something.
struct MacPlacesPane: View {
    @ObservedObject var settings: ScanSettings
    @ObservedObject var places: MacPlacesStore
    /// The folders loaded in the main window, kept when "Turn On" below turns keeping
    /// folders back on (the same thing the General tab's toggle does).
    var currentFolders: [URL] = []

    private var offeredRows: [MacPlaceRow] {
        places.rows.filter { PlaceKind.offered.contains($0.place.kind) }
    }

    private var otherRows: [MacPlaceRow] {
        places.rows.filter { !PlaceKind.offered.contains($0.place.kind) }
    }

    var body: some View {
        Form {
            if !settings.rememberLastFolder {
                Section { keepFoldersOffNotice }
            }
            Section {
                ForEach(offeredRows) { row in rowView(row) }
            } header: {
                Text("Ferret Scan scans the places below with Scan My Mac. Everything is read on this Mac only.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textCase(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !otherRows.isEmpty {
                Section {
                    ForEach(otherRows) { row in rowView(row) }
                } header: {
                    Text("Other folders")
                }
            }
            Section {
                anotherFolderRow
            }
        }
        .formStyle(.grouped)
        .onAppear { places.refresh(settings) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            places.refresh(settings)
        }
    }

    private func rowView(_ row: MacPlaceRow) -> some View {
        MacPlaceRowView(row: row,
                        busy: row.place.kind == .downloads && places.askingDownloads,
                        enabled: settings.rememberLastFolder,
                        onAction: { action in places.perform(action, for: row.place, settings: settings) },
                        onRemove: { places.remove(row.place, settings: settings) })
    }

    /// "Another folder…": the panel, to allow any folder that is not one of the four.
    private var anotherFolderRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("Another folder…")
                Text(PlaceKind.custom.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(MacPlaceAction.chooseFolder.title) {
                places.perform(.chooseFolder, for: nil, settings: settings)
            }
            .disabled(!settings.rememberLastFolder)
            .help(PlaceKind.custom.hint)
            .accessibilityIdentifier("PlaceAction_another")
        }
        .padding(.vertical, 2)
    }

    /// Shown only to someone who turned keeping folders off: the rows below would read
    /// "Not set up" whatever they allowed, so say why and offer the one fix.
    private var keepFoldersOffNotice: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Keeping folders between launches is turned off, so Ferret Scan cannot keep places.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Turn On") {
                settings.rememberLastFolder = true
                for url in currentFolders { settings.saveBookmark(for: url) }
                places.refresh(settings)
            }
            .accessibilityIdentifier("PlacesKeepFoldersOn")
        }
        .padding(.vertical, 2)
    }
}

/// One place: what it is, its state, and the one thing to do about it.
private struct MacPlaceRowView: View {
    let row: MacPlaceRow
    /// macOS's Downloads question is on screen: show that the app is waiting for it.
    var busy = false
    /// False while keeping folders is off: an Allow would be forgotten at once.
    var enabled = true
    let onAction: (MacPlaceAction) -> Void
    let onRemove: () -> Void

    private var chipColor: Color {
        if row.needsAttention { return .orange }
        return row.place.status == .allowed ? .green : .secondary
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: row.icon)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                Text(row.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(row.chip)
                .font(.caption.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(chipColor.opacity(0.15), in: Capsule())
                .foregroundStyle(chipColor)
                .accessibilityIdentifier("PlaceStatus_\(row.id)")
            if busy {
                ProgressView()
                    .controlSize(.small)
                    .help("Waiting for your answer to macOS")
            } else if let action = row.action {
                Button(action.title) { onAction(action) }
                    .disabled(!enabled)
                    .help(row.hint)
                    .accessibilityIdentifier("PlaceAction_\(row.id)")
            }
            if row.canRemove {
                Button("Remove") { onRemove() }
                    .help(row.removeHint)
                    .accessibilityIdentifier("PlaceRemove_\(row.id)")
            }
        }
        .padding(.vertical, 2)
    }
}
