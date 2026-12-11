// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.net.Uri
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavType
import androidx.navigation.navArgument

/**
 * Navigation routes for the single-activity NavHost.
 *
 * All navigation goes through one real back stack (navigation-compose) so the
 * system back gesture always pops in-app hierarchy — never exits the app from a
 * nested screen — and every destination keeps its own saved state (filters,
 * search, scroll) while others are on top. See docs/android-design-guide.md §1.
 *
 * The All Results filter and the file-detail path travel as route arguments, so
 * they survive rotation and process death with the back stack, and Back
 * provenance (e.g. Dashboard → All Results → back to Dashboard) is simply the
 * stack — no ad-hoc "came from" flags.
 */
object Routes {
    // LANDING is the start destination (the at-a-glance Home overview + launch pad);
    // FILES is the folder/document list reached from it. LANDING is the base of the
    // back stack — every top-level destination pops back to it, so system back always
    // bottoms out on the overview rather than exiting mid-hierarchy.
    const val LANDING = "landing"
    const val FILES = "files"
    const val SETTINGS = "settings"
    const val SKIPPED = "skipped"
    const val DASHBOARD = "dashboard"
    const val INSIGHTS = "insights"
    const val PHOTOS = "photos"

    // Patterns (registered with the NavHost).
    const val INSIGHTS_DETAIL_PATTERN = "insights/{recordId}?band={band}&session={session}"
    const val RESULTS_PATTERN = "results?mode={mode}&type={type}&conf={conf}&verdict={verdict}&health={health}"
    const val FILE_PATTERN = "file?path={path}&focus={focus}"

    /**
     * Route to the Insights detail for [recordId]. With [session], the detail shows every
     * record of that record's scan session (the Home "Latest scan" card and the widget,
     * which show the session's totals); without, just that one location.
     */
    fun insightsDetail(recordId: String, band: Confidence? = null, session: Boolean = false): String {
        val args = listOfNotNull(band?.let { "band=${it.name}" }, if (session) "session=true" else null)
        return "insights/${Uri.encode(recordId)}" + if (args.isEmpty()) "" else "?" + args.joinToString("&")
    }

    /** Route to All Results opened with [filter] pre-applied (Dashboard deep-links). */
    fun results(filter: ResultsFilter = ResultsFilter.none): String {
        val args = buildList {
            add("mode=${filter.mode.name}")
            filter.type?.let { add("type=${Uri.encode(it)}") }
            filter.confidence?.let { add("conf=${it.name}") }
            filter.verdict?.let { add("verdict=${Uri.encode(it)}") }
            add("health=${filter.health.name}")
        }
        return "results?${args.joinToString("&")}"
    }

    /**
     * Route to the file-detail screen for a document's (cache) [path]. When
     * [focusFindingId] is given (a `Finding.id`), the detail screen scrolls that
     * finding into view and opens it — so tapping a finding in All Results lands on
     * that exact finding rather than the top of the file (iOS FindingFocus parity).
     */
    fun file(path: String, focusFindingId: String? = null): String {
        val base = "file?path=${Uri.encode(path)}"
        return if (focusFindingId != null) "$base&focus=${Uri.encode(focusFindingId)}" else base
    }

    /** The nav arguments for [RESULTS_PATTERN]. */
    val resultsArgs = listOf(
        navArgument("mode") { type = NavType.StringType; defaultValue = ResultsMode.FINDINGS.name },
        navArgument("type") { type = NavType.StringType; nullable = true; defaultValue = null },
        navArgument("conf") { type = NavType.StringType; nullable = true; defaultValue = null },
        navArgument("verdict") { type = NavType.StringType; nullable = true; defaultValue = null },
        navArgument("health") { type = NavType.StringType; defaultValue = FileHealthFilter.ALL.name },
    )

    /** The nav arguments for [FILE_PATTERN]. */
    val fileArgs = listOf(
        navArgument("path") { type = NavType.StringType },
        navArgument("focus") { type = NavType.StringType; nullable = true; defaultValue = null },
    )

    /** The nav arguments for [INSIGHTS_DETAIL_PATTERN]. */
    val insightsDetailArgs = listOf(
        navArgument("recordId") { type = NavType.StringType },
        navArgument("band") { type = NavType.StringType; nullable = true; defaultValue = null },
        navArgument("session") { type = NavType.BoolType; defaultValue = false },
    )

    /** Decode a [ResultsFilter] from a results back-stack entry's arguments. */
    fun filterFrom(entry: NavBackStackEntry): ResultsFilter {
        val args = entry.arguments
        return ResultsFilter(
            mode = args?.getString("mode")?.let { runCatching { ResultsMode.valueOf(it) }.getOrNull() }
                ?: ResultsMode.FINDINGS,
            type = args?.getString("type"),
            confidence = args?.getString("conf")?.let { runCatching { Confidence.valueOf(it) }.getOrNull() },
            verdict = args?.getString("verdict"),
            health = args?.getString("health")?.let { runCatching { FileHealthFilter.valueOf(it) }.getOrNull() }
                ?: FileHealthFilter.ALL,
        )
    }
}
