// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import SwiftUI
import UIKit

/// What needs fixing before a device scan (issue #78, part 2).
///
/// An amber banner for each place that needs attention ("Ferret Scan lost access to
/// Downloads", "The Downloads folder is missing", Photos refused), each with the one tap
/// that fixes it. Used on Home under Scan My Device and on the Scan tab. Laid out in the
/// flow, never as an overlay, so a banner can never cover the scan button.
///
/// The "Scanning N places" card that used to follow the banners lives in Settings now
/// (the places list there says the same thing, row by row); Home only interrupts when
/// something needs fixing.
///
/// The banner exists because a grant can end without the app doing anything: the user
/// revokes it in Settings > Privacy & Security > Files and Folders, deletes or moves the
/// folder, or signs out of iCloud. Apple says the app "must be ready to handle failures"
/// (developer.apple.com/documentation/uikit/providing-access-to-directories); saying so,
/// with the fix one tap away, is what ready looks like to the user.
struct PlacesOverview: View {
    @StateObject private var model: PlacesModel
    @Environment(\.openURL) private var openURL

    init(settings: ScanSettings) {
        _model = StateObject(wrappedValue: PlacesModel(settings: settings))
    }

    var body: some View {
        VStack(spacing: 12) {
            ForEach(model.attention) { item in
                PlaceAttentionBanner(item: item) { fix(item) }
            }
        }
        .placesFlow(model)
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
