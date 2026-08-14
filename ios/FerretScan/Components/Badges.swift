// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Small colored pill showing a confidence band ("High"/"Medium"/"Low").
/// The numeric score is intentionally omitted — it's engine-internal and
/// meaningless to a standard user; the band alone conveys how sure we are.
struct ConfidenceBadge: View {
    let confidence: Confidence

    var body: some View {
        Text(confidence.label)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(confidence.color.opacity(0.15), in: Capsule())
            .foregroundStyle(confidence.color)
    }
}

/// A count chip like "3 High" used in summaries.
struct CountChip: View {
    let count: Int
    let confidence: Confidence

    var body: some View {
        if count > 0 {
            HStack(spacing: 4) {
                Circle().fill(confidence.color).frame(width: 8, height: 8)
                Text("\(count) \(confidence.label)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
