// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pins the pure scan-reminder scheduling math: when the reminder fires relative to
 * the last scan. Mirrors iOS `scheduleReminderIfNeeded` — a full interval when never
 * scanned, the remaining time when within the window, and a short one-day nudge when
 * already overdue (never a fire-in-the-past delay).
 */
class ScanReminderMathTest {

    private val day = 86_400_000L
    private val now = 1_000_000_000_000L // fixed "now" so delays are deterministic

    @Test
    fun neverScannedFiresAFullIntervalOut() {
        assertEquals(14 * day, ScanReminderMath.delayMillis(14, null, now))
        assertEquals(7 * day, ScanReminderMath.delayMillis(7, null, now))
        assertEquals(30 * day, ScanReminderMath.delayMillis(30, null, now))
    }

    @Test
    fun scannedJustNowFiresAFullIntervalOut() {
        assertEquals(14 * day, ScanReminderMath.delayMillis(14, now, now))
    }

    @Test
    fun withinTheWindowFiresForTheRemainingTime() {
        // Scanned 4 days ago on a 14-day interval → fire in 10 days.
        val fourDaysAgo = now - 4 * day
        assertEquals(10 * day, ScanReminderMath.delayMillis(14, fourDaysAgo, now))
    }

    @Test
    fun alreadyDueFiresOneDayOutNotInThePast() {
        // Exactly at the interval boundary and beyond → a one-day nudge, never <= 0.
        assertEquals(day, ScanReminderMath.delayMillis(14, now - 14 * day, now))
        assertEquals(day, ScanReminderMath.delayMillis(14, now - 100 * day, now))
    }

    @Test
    fun aFutureLastScanClockSkewStillGivesAFullInterval() {
        // Defensive: a lastScan in the future (clock change) must not produce a delay
        // larger than the interval — elapsed is floored at 0, so it's a full interval.
        val future = now + 5 * day
        assertEquals(14 * day, ScanReminderMath.delayMillis(14, future, now))
    }

    @Test
    fun intervalIsFlooredAtOneDay() {
        // A zero/negative interval (shouldn't happen via the picker) can't collapse to
        // an instant/negative delay: clamp to a one-day minimum interval.
        assertEquals(day, ScanReminderMath.delayMillis(0, null, now))
        assertTrue(ScanReminderMath.delayMillis(-5, now, now) >= day)
    }
}
