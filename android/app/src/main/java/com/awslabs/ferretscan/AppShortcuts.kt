// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import android.content.Intent
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat

/**
 * App-icon Quick Actions (long-press launcher shortcuts) — the Android counterpart
 * to iOS Home-screen Quick Actions. Dynamic shortcuts via [ShortcutManagerCompat],
 * so no manifest `<meta-data>`/`shortcuts.xml` and no new permission are needed;
 * `androidx.core` (already a dependency) supplies the compat APIs.
 *
 * Each shortcut launches [MainActivity] with [EXTRA_ROUTE] naming an in-app target.
 * MainActivity reads it (onCreate + onNewIntent, launchMode singleTop) and routes
 * once via a hoisted signal into the Compose NavHost. Nothing sensitive travels in
 * the intent — only a route token — so a shortcut can't leak scan data.
 */
object AppShortcuts {

    const val EXTRA_ROUTE = "com.awslabs.ferretscan.SHORTCUT_ROUTE"

    // Route tokens. "scan" is an action (open the folder picker), not a NavHost
    // route; the others map directly to top-level destinations.
    const val ROUTE_SCAN = "scan"
    const val ROUTE_DASHBOARD = Routes.DASHBOARD
    const val ROUTE_INSIGHTS = Routes.INSIGHTS

    // The home-screen widget's targets: the latest scan's detail, optionally narrowed to
    // one band. Tokens, not record ids: the widget never carries anything about a scan,
    // and MainActivity resolves "latest" from history when it arrives.
    const val ROUTE_LATEST_SCAN = "latest_scan"
    const val ROUTE_LATEST_HIGH = "latest_scan:HIGH"
    const val ROUTE_LATEST_MEDIUM = "latest_scan:MEDIUM"

    /** The band a latest-scan token asks for, or null for the whole scan. */
    fun bandOf(route: String): Confidence? =
        route.substringAfter("latest_scan:", "").takeIf { it.isNotEmpty() }
            ?.let { runCatching { Confidence.valueOf(it) }.getOrNull() }

    /** An Intent that opens the app at [route] (an allowlisted token). */
    fun routeIntent(context: Context, route: String): Intent =
        Intent(context, MainActivity::class.java)
            .setAction(Intent.ACTION_MAIN)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra(EXTRA_ROUTE, route)

    private const val ID_SCAN = "shortcut_scan"
    private const val ID_DASHBOARD = "shortcut_dashboard"
    private const val ID_INSIGHTS = "shortcut_insights"

    /** Build the launch intent a shortcut fires. ACTION_MAIN so it cold-starts cleanly. */
    private fun launchIntent(context: Context, route: String): Intent =
        Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            // NEW_TASK|CLEAR_TOP so the shortcut brings the app forward to a single
            // MainActivity instance (paired with launchMode=singleTop) and delivers
            // the route via onNewIntent when the app is already running.
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_ROUTE, route)
        }

    private fun shortcut(
        context: Context,
        id: String,
        shortLabel: String,
        longLabel: String,
        iconRes: Int,
        route: String,
        rank: Int,
    ): ShortcutInfoCompat =
        ShortcutInfoCompat.Builder(context, id)
            .setShortLabel(shortLabel)
            .setLongLabel(longLabel)
            .setIcon(IconCompat.createWithResource(context, iconRes))
            .setIntent(launchIntent(context, route))
            .setRank(rank)
            .build()

    /**
     * (Re)publish the dynamic shortcuts. Idempotent — safe to call on every launch;
     * pushing the same ids just refreshes them. Wrapped so a launcher that rejects
     * the set (e.g. rate limiting) can never crash startup.
     */
    fun register(context: Context) {
        runCatching {
            val shortcuts = listOf(
                shortcut(context, ID_SCAN, "Scan a folder", "Scan a folder",
                    R.drawable.ic_shortcut_scan, ROUTE_SCAN, rank = 0),
                shortcut(context, ID_DASHBOARD, "Dashboard", "Open Dashboard",
                    R.drawable.ic_shortcut_dashboard, ROUTE_DASHBOARD, rank = 1),
                shortcut(context, ID_INSIGHTS, "Insights", "Open Insights",
                    R.drawable.ic_shortcut_insights, ROUTE_INSIGHTS, rank = 2),
            )
            ShortcutManagerCompat.setDynamicShortcuts(context, shortcuts)
        }
    }

    /** The only route tokens a launch intent is allowed to carry. */
    private val KNOWN_ROUTES = setOf(
        ROUTE_SCAN, ROUTE_DASHBOARD, ROUTE_INSIGHTS,
        ROUTE_LATEST_SCAN, ROUTE_LATEST_HIGH, ROUTE_LATEST_MEDIUM,
    )

    /**
     * Allowlist an untrusted route token: return it only if it is one we publish,
     * else null. MainActivity is exported (required for the launcher), so any app or
     * `adb` can start it with an arbitrary [EXTRA_ROUTE]. An unrecognized token
     * reaching `NavController.navigate` would throw on the main thread — a crash-DoS
     * of the security tool — or force navigation to an unintended destination.
     * (BSC1, input validation.) Pure/String-typed so it is unit-testable without an
     * Android Intent.
     */
    internal fun sanitizeRoute(route: String?): String? = route?.takeIf { it in KNOWN_ROUTES }

    /** Read the (allowlisted) shortcut route from a launch intent, if any. */
    fun routeFrom(intent: Intent?): String? = sanitizeRoute(intent?.getStringExtra(EXTRA_ROUTE))
}
