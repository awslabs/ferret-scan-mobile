// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftUI

struct WidgetData: Codable {
    let totalFindings: Int
    let highCount: Int
    let mediumCount: Int
    let lowCount: Int
    let filesScanned: Int
    let lastScanDate: Date?
    let folderName: String
    let threatLevel: String
    let topTypes: [TypeCount]

    struct TypeCount: Codable {
        let type: String
        let count: Int
    }

    /// Friendly display name for a raw finding-type key. Resolves through the
    /// cross-target `FindingTypeNames` map (shared with the app's
    /// `Finding.title(forType:)`), so the two can no longer drift.
    static func friendlyType(_ type: String) -> String {
        FindingTypeNames.title(type)
    }

    static let empty = WidgetData(
        totalFindings: 0, highCount: 0, mediumCount: 0, lowCount: 0,
        filesScanned: 0, lastScanDate: nil,
        folderName: "", threatLevel: "notScanned", topTypes: [])

    static let suiteName = "group.com.awslabs.ferretscan"
    private static let key = "widget_data"
    private static let fileName = "widget_data.json"

    private static var sharedFileURL: URL {
        // App Group container (works when properly signed).
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteName) {
            return url.appendingPathComponent(fileName)
        }
        // Fallback: shared caches directory (works on simulator without signing).
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = caches.deletingLastPathComponent().appendingPathComponent("SharedGroup")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(fileName)
    }

    static func write(_ data: WidgetData) {
        guard let encoded = try? JSONEncoder().encode(data) else { return }
        // Write to App Group (or fallback) file, then harden it: exclude from
        // backups and set complete-until-first-auth protection. The snapshot is
        // aggregates only (counts + "N locations", never real folder names — see
        // InsightsStore.makeWidgetData), but it still describes the user's
        // exposure, so it gets the same at-rest posture as the rest of the app.
        try? encoded.write(to: sharedFileURL, options: .atomic)
        harden(sharedFileURL)
        // Also write to the App Group UserDefaults so the widget can try both
        // paths. (No write to UserDefaults.standard: the widget extension has its
        // own standard-defaults domain, so an app-side standard write is never
        // read — it was dead data sitting in the app's backed-up prefs plist.)
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.set(encoded, forKey: key)
    }

    /// Clear the widget snapshot everywhere it is stored and show the empty
    /// state. Called when the user clears scan history so the home-screen widget
    /// does not keep displaying stale exposure counts after the data is gone.
    static func clear() {
        write(.empty)
    }

    /// Exclude the shared file from iCloud/iTunes backups and set complete-until-
    /// first-auth protection. Inlined here (rather than using the app's
    /// FileProtection helper) because this file is also compiled into the widget
    /// extension, which does not include FerretScan/Utilities. Best-effort.
    private static func harden(_ file: URL) {
        var url = file
        var res = URLResourceValues()
        res.isExcludedFromBackup = true
        try? url.setResourceValues(res)
        try? (file as NSURL).setResourceValue(
            URLFileProtection.completeUntilFirstUserAuthentication,
            forKey: .fileProtectionKey)
    }

    static func read() -> WidgetData {
        // Try file first (more reliable for cross-process).
        if let data = try? Data(contentsOf: sharedFileURL),
           let decoded = try? JSONDecoder().decode(WidgetData.self, from: data) {
            return decoded
        }
        // Fall back to UserDefaults.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let stored = defaults.data(forKey: key) ?? UserDefaults.standard.data(forKey: key)
        guard let stored,
              let decoded = try? JSONDecoder().decode(WidgetData.self, from: stored)
        else { return .empty }
        return decoded
    }
}

// (Threat-level label/icon/color now live on the shared `ThreatLevel` enum in
// Shared/ThreatLevel.swift, compiled into both the app and widget targets — the
// widget reads `ThreatLevel(rawValue: data.threatLevel)`.)
