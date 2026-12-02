// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import SwiftUI
import UIKit

/// What a device scan covers, and what needs fixing first (issue #78, part 2).
///
/// An amber banner for each place that needs attention ("Ferret Scan lost access to
/// Downloads", "The Downloads folder is missing", Photos refused), each with the one tap
/// that fixes it, then the Places card: "Scanning N places", their names, and Manage
/// places. Used on Home under Scan My Device and on the Scan tab where the saved-folder
/// launcher was. Laid out in the flow, never as an overlay, so a banner can never cover
/// the scan button.
///
/// The banner exists because a grant can end without the app doing anything: the user
/// revokes it in Settings > Privacy & Security > Files and Folders, deletes or moves the
/// folder, or signs out of iCloud. Apple says the app "must be ready to handle failures"
/// (developer.apple.com/documentation/uikit/providing-access-to-directories); saying so,
/// with the fix one tap away, is what ready looks like to the user.
struct PlacesOverview: View {
    @ObservedObject private var settings: ScanSettings
    @StateObject private var model: PlacesModel
    private let onManage: () -> Void
    @Environment(\.openURL) private var openURL

    init(settings: ScanSettings, onManage: @escaping () -> Void) {
        _settings = ObservedObject(wrappedValue: settings)
        _model = StateObject(wrappedValue: PlacesModel(settings: settings))
        self.onManage = onManage
    }

    var body: some View {
        VStack(spacing: 12) {
            ForEach(model.attention) { item in
                PlaceAttentionBanner(item: item) { fix(item) }
            }
            card
        }
        .placesFlow(model)
    }

    private var card: some View {
        let count = model.allowedCount
        let title = PlacesFlow.cardTitle(allowedCount: count)
        let names = PlacesFlow.allowedNames(photos: model.photos, photoLimit: photoLimit,
                                            places: model.places)
            ?? "Ferret Scan looks only where you allow it."
        // "Manage" when there is something to manage. With nothing allowed this is the
        // re-offer of the first-launch screen, so it says what it does.
        let buttonTitle = count == 0 ? "Choose places" : "Manage places"
        return VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "mappin.and.ellipse")
                .font(.headline)
                .accessibilityIdentifier("PlacesCardTitle")
            Text(names)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(buttonTitle, action: onManage)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("ManagePlaces")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color.ferretCardBackground, in: RoundedRectangle(cornerRadius: 14))
    }

    /// nil for "all photos": the bound is part of what the card claims.
    private var photoLimit: Int? {
        settings.photoScanLimit == PhotoLibraryAccess.scanAllLimit ? nil : settings.photoScanLimit
    }

    private func fix(_ item: PlaceAttention) {
        switch item.fix {
        case .allowAgain(let place):
            model.allow(place)
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }
}

/// One amber line: what happened, and the one button that fixes it.
private struct PlaceAttentionBanner: View {
    let item: PlaceAttention
    let onFix: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(item.message)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(item.buttonTitle, action: onFix)
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
                .accessibilityIdentifier("PlaceAttentionAction-\(item.id)")
        }
        .padding(12)
        .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("PlaceAttention-\(item.id)")
    }
}
#endif
