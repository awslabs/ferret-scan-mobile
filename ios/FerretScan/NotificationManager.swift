// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import UserNotifications
#if os(macOS)
import AppKit
#endif

enum NotificationManager {
    private static let reminderID = "scan-reminder"
    private static let center = UNUserNotificationCenter.current()

    // MARK: - Permission

    static func requestPermission() {
        center.requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    // MARK: - Badge

    /// App-icon badge = current active-findings exposure (same number as Home's
    /// Overall card and the widget; cumulative until resolved — never cleared on
    /// open). On macOS this is the Dock tile via `NSDockTile.badgeLabel`, which
    /// needs NO notification authorization — using `setBadgeCount` there would
    /// gate the default-on badge behind a permission prompt. A persistent numeric
    /// Dock badge is louder than an iOS badge, so macOS adds a display-only
    /// opt-out ("Show exposure badge on Dock icon") — the number and its
    /// semantics are untouched (SPEC §5 divergence register).
    static func setBadge(_ count: Int) {
        #if os(macOS)
        DispatchQueue.main.async {
            let show = UserDefaults.standard.object(forKey: ScanSettings.Keys.showDockBadge) as? Bool ?? true
            NSApp.dockTile.badgeLabel = (show && count > 0) ? "\(count)" : nil
        }
        #else
        center.setBadgeCount(count)
        #endif
    }

    static func clearBadge() {
        #if os(macOS)
        DispatchQueue.main.async { NSApp.dockTile.badgeLabel = nil }
        #else
        center.setBadgeCount(0)
        #endif
    }

    // MARK: - Scan Reminder

    static func scheduleReminder(daysSinceLastScan: Int, intervalDays: Int) {
        let remainingDays = max(intervalDays - daysSinceLastScan, 1)
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: TimeInterval(remainingDays * 86400), repeats: false)

        let content = UNMutableNotificationContent()
        content.title = "Time to scan!"
        content.body = "It\u{2019}s been \(daysSinceLastScan) days since your last Ferret Scan. Run a scan to check for new sensitive data."
        content.sound = .default

        let request = UNNotificationRequest(identifier: reminderID, content: content, trigger: trigger)
        center.removePendingNotificationRequests(withIdentifiers: [reminderID])
        center.add(request)
    }

    static func scheduleReminderIfNeeded(lastScanDate: Date?, intervalDays: Int) {
        guard let last = lastScanDate else {
            scheduleReminder(daysSinceLastScan: intervalDays, intervalDays: intervalDays)
            return
        }
        let daysSince = Calendar.current.dateComponents([.day], from: last, to: Date()).day ?? 0
        if daysSince >= intervalDays {
            scheduleReminder(daysSinceLastScan: daysSince, intervalDays: intervalDays)
        } else {
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: TimeInterval((intervalDays - daysSince) * 86400), repeats: false)
            let content = UNMutableNotificationContent()
            content.title = "Time to scan!"
            content.body = "It\u{2019}s been a while since your last Ferret Scan. Run a scan to check for new sensitive data."
            content.sound = .default
            let request = UNNotificationRequest(identifier: reminderID, content: content, trigger: trigger)
            center.removePendingNotificationRequests(withIdentifiers: [reminderID])
            center.add(request)
        }
    }

    static func cancelReminder() {
        center.removePendingNotificationRequests(withIdentifiers: [reminderID])
    }
}
