// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.ColorFilter
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.RowScope
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider

/**
 * The home-screen widget: a separate-process AppWidget (Jetpack Glance) that shows
 * the current scan exposure at a glance — the Android counterpart of iOS
 * `FerretScanWidget`. Responsive: a compact status chip at small sizes growing into
 * a mini-dashboard (counts + top finding types) at larger sizes.
 *
 * Reads the SAME app-private Insights snapshot the app writes (no App Group is
 * needed on Android — the widget process can read the app's `noBackupFilesDir`
 * file), through the pure [InsightsMath.widgetSnapshot]. It renders AGGREGATES ONLY
 * (counts, "N locations", top finding types) — never a folder name, path, or masked
 * value — so nothing sensitive is exposed on the home screen. On-device only.
 */
class ScanWidget : GlanceAppWidget() {
    // Responsive: Glance picks the layout for the current widget cell size, so one
    // definition covers the small/medium/large families iOS ships separately.
    override val sizeMode = SizeMode.Responsive(setOf(SMALL, MEDIUM, LARGE))

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        // Load the persisted history off the same file the app uses, then reduce to
        // the widget snapshot. InsightsStore(context) reads the file in its ctor;
        // this runs in provideGlance's suspend/worker context, not the main thread.
        // The level comes off disk, not from settings: this runs in the widget's own process,
        // where the app's DataStore is not readable. Absent => EVERYTHING, which over-reports
        // rather than under-reports.
        val store = InsightsStore(context)
        val snapshot = InsightsMath.widgetSnapshot(
            store.records, sensitivity = store.readDisplayLevel(),
        )
        provideContent {
            GlanceTheme {
                WidgetContent(snapshot)
            }
        }
    }

    companion object {
        val SMALL = DpSize(120.dp, 120.dp)
        val MEDIUM = DpSize(250.dp, 120.dp)
        val LARGE = DpSize(250.dp, 250.dp)
    }
}

/** The manifest-registered receiver that hosts [ScanWidget]. */
class ScanWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = ScanWidget()
}

// MARK: - Rendering

@Composable
private fun WidgetContent(data: WidgetSnapshot) {
    val level = ThreatLevel.from(data.hasScanned, data.high, data.medium, data.low)
    val accent = level.widgetColor()
    // Tapping anywhere opens the app; its start destination IS the Home landing.
    // Explicit Intent (FLAG_ACTIVITY_NEW_TASK for launching from the widget host).
    val ctx = LocalContext.current
    // Opens the latest scan's detail rather than Home: the widget shows that scan, so a tap
    // should land on it. A route token only (AppShortcuts allowlist), never a record id.
    val openApp = actionStartActivity(
        if (data.hasScanned) AppShortcuts.routeIntent(ctx, AppShortcuts.ROUTE_LATEST_SCAN)
        else android.content.Intent(ctx, MainActivity::class.java)
            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
    )

    val size = LocalSize.current
    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(GlanceTheme.colors.background)
            .cornerRadius(16.dp)
            .padding(14.dp)
            .clickable(openApp),
        verticalAlignment = Alignment.Vertical.CenterVertically,
        horizontalAlignment = Alignment.Horizontal.CenterHorizontally,
    ) {
        when {
            size.width >= ScanWidget.LARGE.width && size.height >= ScanWidget.LARGE.height ->
                LargeContent(data, level, accent)
            size.width >= ScanWidget.MEDIUM.width ->
                MediumContent(data, level, accent)
            else ->
                SmallContent(data, level, accent)
        }
    }
}

/** Compact status: gauge + count/label + relative time. */
@Composable
private fun SmallContent(data: WidgetSnapshot, level: ThreatLevel, accent: Color) {
    ThreatBadge(level, accent, 52.dp)
    Spacer(GlanceModifier.height(6.dp))
    Text(
        if (data.totalFindings > 0) "${data.totalFindings}" else level.label,
        style = TextStyle(
            color = ColorProvider(accent),
            fontSize = if (data.totalFindings > 0) 22.sp else 13.sp,
            fontWeight = FontWeight.Bold,
        ),
    )
    if (data.totalFindings > 0) {
        Text(level.label, style = caption(ColorProvider(accent)))
    }
    RelativeTimeLine(data.lastScanMillis)
}

/** Status + a short context column (time, locations, top types). */
@Composable
private fun MediumContent(data: WidgetSnapshot, level: ThreatLevel, accent: Color) {
    Row(
        modifier = GlanceModifier.fillMaxSize(),
        verticalAlignment = Alignment.Vertical.CenterVertically,
    ) {
        Column(horizontalAlignment = Alignment.Horizontal.CenterHorizontally) {
            ThreatBadge(level, accent, 46.dp)
            Spacer(GlanceModifier.height(4.dp))
            Text(level.label, style = caption(ColorProvider(accent), bold = true))
            if (data.totalFindings > 0) {
                Text("${data.totalFindings} active", style = caption(secondary()))
            }
        }
        Spacer(GlanceModifier.width(14.dp))
        Column(modifier = GlanceModifier.defaultWeight()) {
            RelativeTimeLine(data.lastScanMillis)
            Text(locationsLabel(data.locationCount), style = caption(secondary()))
            Spacer(GlanceModifier.height(4.dp))
            data.topTypes.take(3).forEach { tc ->
                TypeRow(tc, accent)
            }
        }
    }
}

/** Mini-dashboard: header gauge + count, H/M/locations stats, top-5 type breakdown. */
@Composable
private fun LargeContent(data: WidgetSnapshot, level: ThreatLevel, accent: Color) {
    Row(
        modifier = GlanceModifier.fillMaxWidth(),
        verticalAlignment = Alignment.Vertical.CenterVertically,
    ) {
        ThreatBadge(level, accent, 44.dp)
        Spacer(GlanceModifier.width(10.dp))
        Column(modifier = GlanceModifier.defaultWeight()) {
            Text(level.label, style = TextStyle(
                color = ColorProvider(accent), fontSize = 16.sp, fontWeight = FontWeight.Bold))
            RelativeTimeLine(data.lastScanMillis)
        }
        Text("${data.totalFindings}", style = TextStyle(
            color = ColorProvider(accent), fontSize = 30.sp, fontWeight = FontWeight.Bold))
    }
    Spacer(GlanceModifier.height(10.dp))
    Row(modifier = GlanceModifier.fillMaxWidth()) {
        // Each count opens the latest scan narrowed to that band.
        MiniStat(data.high, "High", Confidence.HIGH.widgetColor(), AppShortcuts.ROUTE_LATEST_HIGH)
        MiniStat(data.medium, "Medium", Confidence.MEDIUM.widgetColor(), AppShortcuts.ROUTE_LATEST_MEDIUM)
        MiniStat(data.locationCount, "Locations", WidgetPalette.locations)
    }
    Spacer(GlanceModifier.height(8.dp))
    data.topTypes.take(5).forEach { tc ->
        TypeRow(tc, accent)
    }
    if (data.topTypes.isEmpty() && data.hasScanned) {
        // NOT "No sensitive data found". The widget renders from a persisted snapshot that
        // carries no sensitivity level, so it cannot know whether the scan behind these
        // numbers looked at every confidence band — and a home-screen claim is seen far
        // more often than the screen that could qualify it. The iOS widget never makes this
        // claim either; it shows only the threat label. "No findings recorded" states what
        // the snapshot actually knows.
        Text("No findings recorded", style = caption(secondary()))
    }
}

// MARK: - Pieces

@Composable
private fun ThreatBadge(level: ThreatLevel, accent: Color, diameter: androidx.compose.ui.unit.Dp) {
    Column(
        modifier = GlanceModifier
            .size(diameter)
            .background(ColorProvider(accent.copy(alpha = 0.15f)))
            .cornerRadius(diameter / 2),
        verticalAlignment = Alignment.Vertical.CenterVertically,
        horizontalAlignment = Alignment.Horizontal.CenterHorizontally,
    ) {
        Image(
            provider = ImageProvider(level.widgetIconRes()),
            contentDescription = level.label,
            colorFilter = androidx.glance.ColorFilter.tint(ColorProvider(accent)),
            modifier = GlanceModifier.size(diameter * 0.5f),
        )
    }
}

@Composable
private fun RowScope.MiniStat(value: Int, label: String, color: Color, route: String? = null) {
    val ctx = LocalContext.current
    Column(
        modifier = GlanceModifier.defaultWeight().let {
            if (route != null && value > 0) it.clickable(actionStartActivity(AppShortcuts.routeIntent(ctx, route)))
            else it
        },
        horizontalAlignment = Alignment.Horizontal.CenterHorizontally,
    ) {
        Text("$value", style = TextStyle(
            color = if (value > 0) ColorProvider(color) else secondary(),
            fontSize = 15.sp, fontWeight = FontWeight.Bold))
        Text(label, style = caption(secondary()))
    }
}

@Composable
private fun TypeRow(tc: WidgetTypeCount, accent: Color) {
    Row(
        modifier = GlanceModifier.fillMaxWidth().padding(vertical = 1.dp),
        verticalAlignment = Alignment.Vertical.CenterVertically,
    ) {
        Text(
            ValidatorLabels.singular(tc.type),
            style = TextStyle(color = GlanceTheme.colors.onBackground, fontSize = 11.sp),
            maxLines = 1,
            modifier = GlanceModifier.defaultWeight(),
        )
        Text("${tc.count}", style = TextStyle(
            color = ColorProvider(accent), fontSize = 11.sp, fontWeight = FontWeight.Bold))
    }
}

@Composable
private fun RelativeTimeLine(millis: Long?) {
    if (millis == null) return
    Text(relativeTime(millis), style = caption(secondary()), maxLines = 1)
}

// MARK: - Small style helpers

/** The theme's muted text color, as a Glance ColorProvider (for secondary copy). */
@Composable
private fun secondary(): ColorProvider = GlanceTheme.colors.onSurfaceVariant

private fun caption(color: ColorProvider, bold: Boolean = false) = TextStyle(
    color = color,
    fontSize = 11.sp,
    fontWeight = if (bold) FontWeight.Bold else FontWeight.Normal,
)

private fun locationsLabel(n: Int): String = if (n == 1) "1 location" else "$n locations"

// MARK: - Widget palette + threat mapping
//
// The widget renders in a separate process without the app's Compose MaterialTheme,
// so it can't read the theme-aware status colors. These are fixed mid-tone accents
// chosen to read on BOTH the light and dark Glance backgrounds (a single value each,
// rather than a light/dark pair, since a widget cell has no reliable theme signal).

/** Fixed accent colors for the widget (no MaterialTheme available here). */
private object WidgetPalette {
    val clean = Color(0xFF2E9E5B)      // green — all clear
    val low = Color(0xFF4DB6AC)        // teal — low risk (brand accent)
    val medium = Color(0xFFE08A00)     // amber — medium risk
    val high = Color(0xFFD64545)       // red — high risk
    val neutral = Color(0xFF9E9E9E)    // gray — not scanned
    val locations = Color(0xFF4DB6AC)  // teal — the neutral "locations" stat
}

/** The widget accent for a threat level (non-composable — see [WidgetPalette]). */
private fun ThreatLevel.widgetColor(): Color = when (this) {
    ThreatLevel.NOT_SCANNED -> WidgetPalette.neutral
    ThreatLevel.CLEAN -> WidgetPalette.clean
    ThreatLevel.LOW -> WidgetPalette.low
    ThreatLevel.WARNING -> WidgetPalette.medium
    ThreatLevel.CRITICAL -> WidgetPalette.high
}

/**
 * A drawable for the threat badge. Reuses the shipped shortcut glyphs.
 *
 * The shield/scan glyph reads as "protection"; the same asset across levels, tinted by
 * widgetColor(), keeps the badge coherent (the icon set has no per-level shield
 * variants, and color already encodes severity). Kept as an extension so the call site
 * still reads `level.widgetIconRes()`, and so per-level assets can be introduced here
 * without touching callers.
 */
@Suppress("UnusedReceiverParameter")
private fun ThreatLevel.widgetIconRes(): Int = R.drawable.ic_shortcut_scan

/** The widget accent for a confidence band (High/Medium stat tiles). */
private fun Confidence.widgetColor(): Color = when (this) {
    Confidence.HIGH -> WidgetPalette.high
    Confidence.MEDIUM -> WidgetPalette.medium
    Confidence.LOW -> WidgetPalette.low
}
