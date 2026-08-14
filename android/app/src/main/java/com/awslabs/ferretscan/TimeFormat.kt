// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import java.text.DateFormat
import java.util.Date
import java.util.concurrent.TimeUnit

/**
 * Coarse relative time ("just now", "3h ago", "2d ago") for a scan timestamp,
 * falling back to an absolute medium date past 30 days. The Android counterpart to
 * SwiftUI's `Text(date, style: .relative)` on the iOS Home landing / Insights list.
 *
 * Shared by the Home landing and the Insights history so both read the same way; it
 * takes [nowMillis] explicitly (default the wall clock) so callers under test can
 * pin "now" and assert exact strings.
 */
fun relativeTime(millis: Long, nowMillis: Long = System.currentTimeMillis()): String {
    val diff = (nowMillis - millis).coerceAtLeast(0)
    val mins = TimeUnit.MILLISECONDS.toMinutes(diff)
    val hours = TimeUnit.MILLISECONDS.toHours(diff)
    val days = TimeUnit.MILLISECONDS.toDays(diff)
    return when {
        mins < 1 -> "just now"
        mins < 60 -> "${mins}m ago"
        hours < 24 -> "${hours}h ago"
        days < 30 -> "${days}d ago"
        else -> DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(millis))
    }
}
