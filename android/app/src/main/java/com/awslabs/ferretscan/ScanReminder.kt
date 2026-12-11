// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.Manifest
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * The opt-in "scan reminder": a local notification nudging the user to re-scan when
 * they haven't in a while. The Android counterpart to iOS `NotificationManager`'s
 * reminder — but scheduled with **WorkManager** (a persisted, reboot-surviving,
 * inexact one-shot) rather than iOS's `UNTimeIntervalNotificationTrigger`, and
 * gated on the Android 13+ `POST_NOTIFICATIONS` runtime grant.
 *
 * Purely local: no network, no data leaves the device. The notification copy is
 * static ("scan again" nudge) and never names a file, folder, or finding.
 *
 * The scheduling *math* lives in [ScanReminderMath] so it is unit-testable without
 * Android; this object is the thin platform glue (WorkManager + notification).
 */
object ScanReminder {
    const val WORK_NAME = "scan-reminder"
    const val CHANNEL_ID = "scan-reminder"
    private const val NOTIFICATION_ID = 1001

    /** The interval options offered in Settings (days). Mirrors iOS 7/14/30. */
    val INTERVAL_OPTIONS = listOf(7, 14, 30)
    const val DEFAULT_INTERVAL_DAYS = 14

    /**
     * (Re)schedule the reminder to fire the correct number of days out given the
     * last scan, replacing any pending one. A no-op that instead *cancels* when the
     * reminder is disabled — so callers can route both the on and off cases here.
     *
     * [lastScanMillis] is the timestamp of the most recent scan (null if never
     * scanned); [nowMillis] is injected so the delay is deterministic in tests.
     */
    fun schedule(
        context: Context,
        enabled: Boolean,
        intervalDays: Int,
        lastScanMillis: Long?,
        nowMillis: Long = System.currentTimeMillis(),
    ) {
        val wm = WorkManager.getInstance(context.applicationContext)
        if (!enabled) {
            wm.cancelUniqueWork(WORK_NAME)
            return
        }
        val delayMs = ScanReminderMath.delayMillis(intervalDays, lastScanMillis, nowMillis)
        val request = OneTimeWorkRequestBuilder<ScanReminderWorker>()
            .setInitialDelay(delayMs, TimeUnit.MILLISECONDS)
            .addTag(WORK_NAME)
            .build()
        // REPLACE: each schedule() call (toggle, interval change, scan completion,
        // launch) supersedes the previous pending reminder rather than stacking.
        wm.enqueueUniqueWork(WORK_NAME, ExistingWorkPolicy.REPLACE, request)
    }

    /** Cancel any pending reminder (reminder turned off). */
    fun cancel(context: Context) {
        WorkManager.getInstance(context.applicationContext).cancelUniqueWork(WORK_NAME)
    }

    /** Whether we may actually post a notification (Android 13+ runtime grant). */
    fun canPostNotifications(context: Context): Boolean =
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            // Pre-13 has no runtime notification permission, but a user can still
            // disable the app's notifications in system settings.
            NotificationManagerCompat.from(context).areNotificationsEnabled()
        }

    /** Create the reminder notification channel (idempotent; safe to call repeatedly). */
    fun ensureChannel(context: Context) {
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Scan reminders",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "Occasional nudge to re-scan for new sensitive data."
        }
        val mgr = context.getSystemService(NotificationManager::class.java)
        mgr?.createNotificationChannel(channel)
    }

    /**
     * Post the reminder now (called from the worker). Silently does nothing if the
     * user has since revoked notification permission — WorkManager may still run the
     * job even after a revoke.
     */
    // MissingPermission: the check is canPostNotifications() on the first line, which lint
    // cannot see through, and a revoke racing the post is caught by runCatching below.
    @SuppressLint("MissingPermission")
    fun postNotification(context: Context) {
        if (!canPostNotifications(context)) return
        ensureChannel(context)
        val builder = androidx.core.app.NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_shortcut_scan)
            .setContentTitle(ScanReminderMath.TITLE)
            .setContentText(ScanReminderMath.BODY)
            .setStyle(androidx.core.app.NotificationCompat.BigTextStyle().bigText(ScanReminderMath.BODY))
            .setAutoCancel(true)
            .setContentIntent(launchIntent(context))
        // A revoke that races the post can throw SecurityException on some OEMs; the
        // permission check above covers the common case, this is belt-and-braces.
        runCatching { NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, builder.build()) }
    }

    /** A PendingIntent that opens the app when the reminder is tapped. */
    private fun launchIntent(context: Context): android.app.PendingIntent {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)
        return android.app.PendingIntent.getActivity(
            context, 0, intent,
            android.app.PendingIntent.FLAG_IMMUTABLE or android.app.PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }
}

/**
 * The pure, testable scan-reminder math + copy — no Android dependency, so the
 * "when does it fire" logic is unit-tested exactly like [InsightsMath].
 */
object ScanReminderMath {
    const val TITLE = "Time to scan!"
    const val BODY =
        "It’s been a while since your last Ferret Scan. Run a scan to check for new sensitive data."

    private const val DAY_MS = 86_400_000L

    /**
     * Milliseconds until the reminder should fire: `intervalDays` after the last
     * scan, clamped so an already-overdue (or never-scanned-recently) reminder fires
     * soon (one day out) rather than in the past. Mirrors iOS
     * `scheduleReminderIfNeeded`: full interval when never scanned, remaining time
     * when within the window, a short nudge when already overdue.
     */
    fun delayMillis(intervalDays: Int, lastScanMillis: Long?, nowMillis: Long): Long {
        val interval = intervalDays.coerceAtLeast(1)
        val intervalMs = interval * DAY_MS
        if (lastScanMillis == null) return intervalMs
        val elapsed = (nowMillis - lastScanMillis).coerceAtLeast(0L)
        val remaining = intervalMs - elapsed
        // Already due (or overdue): fire one day out so it's a nudge, not instant.
        return if (remaining <= 0L) DAY_MS else remaining
    }
}

/**
 * The WorkManager job that posts the reminder when it comes due. It only fires the
 * notification — the reschedule for the *next* reminder happens when the user next
 * scans or opens the app (mirrors iOS, which reschedules on scan-complete + launch),
 * so a user who keeps scanning never sees it.
 */
class ScanReminderWorker(
    context: Context,
    params: WorkerParameters,
) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        ScanReminder.postNotification(applicationContext)
        return Result.success()
    }
}
