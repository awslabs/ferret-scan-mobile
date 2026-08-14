// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// A square stat tile: icon, big value, caption. Used on the Dashboard (where the
/// tiles drill into filtered file lists — `drillable: true` adds a corner chevron)
/// and in Insights (read-only summary tiles — no chevron). The caller wraps it in a
/// `Button` when it should navigate; this view is purely presentational.
struct StatTile: View {
    let value: String
    let label: String
    let icon: String
    let color: Color
    /// Show a corner chevron signalling the tile drills in. Off for read-only tiles.
    var drillable: Bool = false

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
            Text(value)
                .font(.title.bold())
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .topTrailing) {
            if drillable {
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(.tertiary)
                    .padding(8)
            }
        }
    }
}
