// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import SwiftUI

// The screen behind Home's "Scan details" row: what a finished device scan covered,
// what it could not check, the photos that store a location, and the settings it ran
// with. What each row says, and which rows there are, is decided in ScanDetails.swift,
// where it is unit-tested; this lays the rows out and opens what they lead to.
//
// iOS only, like the device scan it describes.

/// The details of the finished device scan, pushed from Home.
///
/// Every list it opens existed before and was reached from a line of small text on
/// Home: the files that were not fully examined, the photos that store a location, the
/// places screen. They open from rows here, where there is room to say what each is.
struct ScanDetailsView: View {
    let details: ScanDetails
    @ObservedObject var vm: ScanViewModel
    @ObservedObject var settings: ScanSettings
    /// The photos the location row opens, as the scan recorded them.
    let locatedPhotos: [LocatedPhoto]
    /// Scan again, offered under a setting that changed since the scan. Home closes
    /// this screen and starts the scan, because its progress and Stop are on Home.
    let onScanAgain: () -> Void

    /// The list a row opened. One at a time, so the sheets cannot fight over the screen.
    @State private var sheet: ScanDetailRow.Opens?
    /// Whether Location Services is on for this device, as last read; nil until it has
    /// been. It is about the device now and not about the scan, so the screen reads it
    /// when it appears and again when the app comes back from Settings.
    @State private var locationServicesOn: Bool?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            section(ScanDetailsText.scannedHeader, rows: details.scannedRows())
            section(ScanDetailsText.notCheckedHeader, rows: details.notCheckedRows, warning: true)
            section(ScanDetailsText.locationsHeader,
                    rows: details.locationRows(locationServicesOn: locationServicesOn),
                    footnote: details.locationFootnote(locationServicesOn: locationServicesOn))
            settingsSection
        }
        .ferretListStyle()
        .navigationTitle(ScanDetailsText.title)
        .ferretInlineTitle()
        .sheet(item: $sheet) { opened in
            switch opened {
            case .filesNotFullyExamined:
                CoverageGapsSheet(vm: vm)
            case .filesLeftOut:
                SkippedFilesView(skipped: vm.skippedFiles)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            case .places:
                DeviceScanSetupView(settings: settings)
            case .photosWithLocation:
                PhotoLocationsSheet(photos: locatedPhotos)
            }
        }
        .task { await readLocationServices() }
        .onChange(of: scenePhase) { phase in
            // Back from Settings, where the switch may just have been changed.
            if phase == .active { Task { await readLocationServices() } }
        }
    }

    /// Reads the device's Location Services switch for the line about the camera. Not
    /// asked at all when no photo stores a location: the section that would use the
    /// answer is not drawn.
    private func readLocationServices() async {
        guard details.photos?.locationLine != nil else { return }
        locationServicesOn = await LocationServicesSwitch.isOn()
    }

    // MARK: - Sections

    /// One titled group of rows, with a line under it when it has one. Draws nothing
    /// when there are no rows, so a scan that missed nothing has no "Not checked"
    /// section at all.
    @ViewBuilder
    private func section(_ title: String, rows: [ScanDetailRow], warning: Bool = false,
                         footnote: String? = nil) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    rowView(row, warning: warning)
                }
            } header: {
                Text(title)
            } footer: {
                if let footnote {
                    Text(footnote)
                        .accessibilityIdentifier("ScanDetailsFootnote")
                }
            }
        }
    }

    /// The settings the scan ran with. When they are no longer the settings, the note
    /// under them says what changed, and Scan again is right there.
    @ViewBuilder
    private var settingsSection: some View {
        let rows = details.settingsRows
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    rowView(row, warning: false)
                }
                if let note = details.settingsChangeNote {
                    Label {
                        Text(note)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("ScanDetailsSettingsChanged")

                    Button(action: onScanAgain) {
                        Text(ScanDetailsText.scanAgain)
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("ScanDetailsScanAgain")
                }
            } header: {
                Text(ScanDetailsText.settingsHeader)
            }
        }
    }

    // MARK: - Rows

    /// A row that opens a list is a button with a chevron; any other row is only read.
    @ViewBuilder
    private func rowView(_ row: ScanDetailRow, warning: Bool) -> some View {
        if let opens = row.opens {
            Button {
                sheet = opens
            } label: {
                HStack(spacing: 8) {
                    rowText(row, warning: warning)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ScanDetailsRow-\(row.id)")
        } else {
            rowText(row, warning: warning)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ScanDetailsRow-\(row.id)")
        }
    }

    /// The row's words: its title, the short answer beside it when it has one, and the
    /// line under it when it has one. A row about something the scan could not check
    /// opens with the amber sign the rest of the app uses for that.
    private func rowText(_ row: ScanDetailRow, warning: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if warning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.title)
                        .fixedSize(horizontal: false, vertical: true)
                    if let value = row.value {
                        Spacer(minLength: 0)
                        Text(value)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                }
                if let detail = row.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
