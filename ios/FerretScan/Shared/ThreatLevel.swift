// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// The app-wide security-posture rating, shared by Home, the Scan results banner,
/// the Dashboard — AND the widget. Lives in `Shared/` (compiled into both the app
/// and widget targets) so the label/icon/color mapping has ONE definition; the
/// widget previously kept a verbatim `WidgetThreatLevel` copy that had to be
/// hand-synced. `String`-backed so the raw value is the stable key persisted in
/// `WidgetData.threatLevel` and read back by the widget.
enum ThreatLevel: String, Equatable {
    case notScanned, clean, low, warning, critical

    /// Derive the level from finding counts.
    static func from(hasScanned: Bool, high: Int, medium: Int, low: Int) -> ThreatLevel {
        if !hasScanned { return .notScanned }
        if high > 0 { return .critical }
        if medium > 0 { return .warning }
        if low > 0 { return .low }
        return .clean
    }

    var label: String {
        switch self {
        case .notScanned: return "Not Scanned"
        case .clean: return "All Clear"
        case .low: return "Low Risk"
        case .warning: return "Medium Risk"
        case .critical: return "High Risk"
        }
    }

    var icon: String {
        switch self {
        case .notScanned: return "shield.slash"
        case .clean: return "checkmark.shield.fill"
        case .low: return "shield.lefthalf.filled"
        case .warning: return "exclamationmark.shield.fill"
        case .critical: return "xmark.shield.fill"
        }
    }

    var color: Color {
        switch self {
        case .notScanned: return .gray
        case .clean: return .green
        case .low: return .blue
        case .warning: return .orange
        case .critical: return .red
        }
    }

    /// Gauge fill fraction for the Dashboard's threat gauge (app-only UI).
    var gaugeValue: CGFloat {
        switch self {
        case .notScanned: return 0
        case .clean: return 0.15
        case .low: return 0.35
        case .warning: return 0.65
        case .critical: return 1.0
        }
    }

    /// Stable string key persisted in `WidgetData.threatLevel`. Now simply the raw
    /// value (kept as a named accessor for call-site clarity).
    var widgetKey: String { rawValue }
}
