// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import UserNotifications

enum NotificationManager {
    private static let reminderID = "scan-reminder"
    private static let center = UNUserNotificationCenter.current()

    // MARK: - Permission

    static func requestPermission() {
        center.requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    // MARK: - Badge

    static func setBadge(_ count: Int) {
        center.setBadgeCount(count)
    }

    static func clearBadge() {
        center.setBadgeCount(0)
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
