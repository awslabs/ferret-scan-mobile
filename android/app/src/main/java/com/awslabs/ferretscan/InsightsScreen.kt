// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.automirrored.filled.TrendingUp
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.text.DateFormat
import java.util.Date

/**
 * Persistent, cumulative scan history. The Android counterpart to iOS
 * `InsightsView`: summary tiles, a risk-trend chart (cumulative-unique line +
 * new-per-scan bars), an all-time-by-type breakdown, and a scan-history list that
 * drills into a per-scan detail. Rendered with Material 3 + a Compose-Canvas chart
 * (no charting dependency).
 *
 * [records] is the persisted history from the ViewModel; all stats are computed by
 * the pure [InsightsMath] so this screen is display-only.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun InsightsScreen(
    records: List<ScanRecord>,
    // The level the app reports at. History is stored unfiltered, so "Active Findings" must
    // be narrowed here or Insights contradicts Home and the Dashboard about the same scan.
    sensitivity: FindingSensitivity,
    onSelect: (ScanRecord) -> Unit,
    onReset: () -> Unit,
    onBack: () -> Unit,
) {
    var showResetConfirm by remember { mutableStateOf(false) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Insights") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    if (records.isNotEmpty()) {
                        TextButton(onClick = { showResetConfirm = true }) {
                            Icon(Icons.Default.Delete, contentDescription = null,
                                tint = MaterialTheme.colorScheme.error)
                            Spacer(Modifier.width(4.dp))
                            Text("Reset", color = MaterialTheme.colorScheme.error)
                        }
                    }
                },
            )
        },
    ) { padding ->
        if (records.isEmpty()) {
            InsightsEmpty(Modifier.padding(padding))
            return@Scaffold
        }

        LazyColumn(
            Modifier.padding(padding).fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            item { SummaryTiles(records, sensitivity) }
            item { TrendSection(records, sensitivity) }
            item { AllTimeBreakdown(records) }
            item { ScanHistory(records, sensitivity, onSelect = onSelect) }
        }
    }

    if (showResetConfirm) {
        AlertDialog(
            onDismissRequest = { showResetConfirm = false },
            title = { Text("Reset All History?") },
            text = {
                Text("This permanently deletes all scan history and resets cumulative " +
                    "stats. Your files are not affected.")
            },
            confirmButton = {
                TextButton(onClick = { onReset(); showResetConfirm = false }) {
                    Text("Clear History", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { showResetConfirm = false }) { Text("Cancel") }
            },
        )
    }
}

// MARK: - Summary tiles

@Composable
private fun SummaryTiles(records: List<ScanRecord>, sensitivity: FindingSensitivity) {
    // "Active" = findings across the latest scan of every location (matches the Home
    // Overall card + badge); "All-Time" = deduplicated across all history. The two
    // headline numbers are disambiguated by their labels/subtitles (SPEC §2.12).
    val active = InsightsMath.activeFindings(records, sensitivity)
    val allTime = InsightsMath.totalUniqueFindings(records)
    val lastNew = InsightsMath.lastScanNewFindings(records)
    // All-time, not per-scan: Home carries "cleared up in your last scan", and Insights is
    // where cumulative history belongs. The two are different numbers on purpose.
    val remediated = InsightsMath.remediation(records).allTime
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            InsightTile("$active", "Active Findings", Icons.Default.Warning,
                if (active > 0) Confidence.MEDIUM.color else BrandSuccess, Modifier.weight(1f))
            InsightTile("$allTime", "All-Time Total", Icons.Default.History,
                MaterialTheme.colorScheme.primary, Modifier.weight(1f))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            InsightTile("$lastNew", "New (Last Scan)", Icons.Default.AutoAwesome,
                if (lastNew > 0) MaterialTheme.colorScheme.primary else BrandSuccess, Modifier.weight(1f))
            // The only tile where a bigger number is better, so it is the only one that is
            // green when non-zero and neutral when not — inverted from the risk tiles above,
            // where non-zero is the warning.
            InsightTile("$remediated", "Cleared Up (All Time)", Icons.Default.CheckCircle,
                if (remediated > 0) BrandSuccess else MaterialTheme.colorScheme.onSurfaceVariant,
                Modifier.weight(1f))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            InsightTile("${InsightsMath.totalScans(records)}", "Scans Completed",
                Icons.Default.Search, MaterialTheme.colorScheme.tertiary, Modifier.weight(1f))
            InsightTile("${InsightsMath.foldersScanned(records)}", "Locations",
                Icons.Default.Folder, MaterialTheme.colorScheme.tertiary, Modifier.weight(1f))
        }
        // One line so the headline numbers never read as a bug: one is "now", one is "ever",
        // and one counts things going AWAY (iOS parity — InsightsView summaryTiles caption).
        Text(
            "“Active findings” reflects each location as of the last time you " +
                "scanned it — re-scan to refresh after changing or deleting files. " +
                "“All-Time Total” counts every distinct finding you’ve ever " +
                "found and only grows. “Cleared Up” counts findings that were gone " +
                "when you scanned the same place again — it is only counted when the " +
                "same detectors were switched on for both scans, so turning detectors " +
                "off never looks like progress.",
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp),
        )
    }
}

@Composable
private fun InsightTile(value: String, label: String, icon: ImageVector, color: androidx.compose.ui.graphics.Color, modifier: Modifier = Modifier) {
    Card(modifier = modifier) {
        Column(
            Modifier.fillMaxWidth().padding(vertical = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(28.dp))
            Text(value, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
            Text(label, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

// MARK: - Trend chart (Canvas)

@Composable
private fun TrendSection(records: List<ScanRecord>, sensitivity: FindingSensitivity) {
    val trend = remember(records) { InsightsMath.trendData(records) }
    val active = remember(records, sensitivity) { InsightsMath.activeFindings(records, sensitivity) }
    val lineColor = MaterialTheme.colorScheme.primary
    val barColor = Confidence.MEDIUM.color

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Risk Trend", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            // Live "N active" total sits in the header; the line's last point equals it.
            Text("$active active", style = MaterialTheme.typography.bodyMedium,
                color = if (active > 0) Confidence.MEDIUM.color else BrandSuccess,
                fontWeight = FontWeight.Bold)
        }
        Card {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                TrendChart(trend, lineColor, barColor, Modifier.fillMaxWidth().height(180.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    LegendItem(lineColor, Icons.AutoMirrored.Filled.TrendingUp, "Active findings")
                    LegendItem(barColor, Icons.Default.BarChart, "New per scan")
                }
            }
        }
    }
}

/**
 * Cumulative-unique line + new-per-scan bars over the scan sequence, drawn on a
 * Canvas. Both series share the same Y scale (cumulative is always ≥ new, so the
 * cumulative max is the axis max). X is the scan index (evenly spaced), which reads
 * cleanly for a small capped history and avoids date-axis clutter.
 *
 * Parity with iOS Swift Charts (audit #15/#16/#23): a "nice" Y axis with gridlines
 * + labels, a Catmull-Rom-smoothed line, hollow ring markers, and a sweep-in appear
 * animation.
 */
@Composable
private fun TrendChart(
    trend: List<TrendPoint>,
    lineColor: androidx.compose.ui.graphics.Color,
    barColor: androidx.compose.ui.graphics.Color,
    modifier: Modifier = Modifier,
) {
    if (trend.isEmpty()) {
        Box(modifier, Alignment.Center) { Text("No data yet") }
        return
    }
    // Round the axis top up to a "nice" number so gridline labels are whole and
    // evenly spaced (e.g. 7 → 8, 13 → 15) — mirrors Swift Charts' automatic axis.
    val ticks = remember(trend) { InsightsMath.axisTicks(trend.maxOf { it.active }) }
    val maxY = ticks.last()
    val gridColor = MaterialTheme.colorScheme.outlineVariant
    val axisLabelColor = MaterialTheme.colorScheme.onSurfaceVariant
    // Hollow markers show the card surface through the ring, like iOS's
    // strokeBorder circle symbol.
    val markerFill = MaterialTheme.colorScheme.surface
    val labelStyle = MaterialTheme.typography.labelSmall
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()

    // Sweep the line + markers in on first composition (and when the data changes).
    val appear = remember(trend) { Animatable(0f) }
    LaunchedEffect(trend) {
        appear.snapTo(0f)
        appear.animateTo(1f, animationSpec = tween(700, easing = FastOutSlowInEasing))
    }

    // Chart description for screen readers (WCAG 1.1.1): the trend is otherwise
    // invisible to TalkBack. Summarize direction + range.
    val first = trend.first().active
    val last = trend.last().active
    val chartDescription = "Risk trend over ${pluralize(trend.size, "scan")}: active " +
        "findings went from $first to $last; last scan added ${trend.last().newCount}."
    Canvas(modifier.semantics { contentDescription = chartDescription }) {
        val w = size.width
        val h = size.height
        val padBottom = 8.dp.toPx()
        // Reserve a gutter on the left for Y-axis labels (widest label = maxY).
        val axisText = measurer.measure(maxY.toString(), labelStyle)
        val padLeft = axisText.size.width + 6.dp.toPx()
        val usableH = h - padBottom
        val plotW = w - padLeft
        val n = trend.size
        // All stroke/marker sizes in dp so the chart renders identically across
        // densities (design guide §3; audit D8) — raw px drew hairlines on hi-dpi.
        val barMaxW = 10.dp.toPx()
        val corner = 3.dp.toPx()
        val lineStroke = 3.dp.toPx()
        val markerR = 4.dp.toPx()
        // X positions: evenly spaced across the plot; single point sits centered.
        fun xAt(i: Int): Float = padLeft + if (n == 1) plotW / 2f else plotW * i / (n - 1)
        fun yFor(v: Float): Float = usableH - (usableH * v / maxY)

        // Y gridlines + labels (behind everything).
        ticks.forEach { t ->
            val y = yFor(t.toFloat())
            drawLine(
                color = gridColor,
                start = Offset(padLeft, y),
                end = Offset(w, y),
                strokeWidth = 1.dp.toPx(),
            )
            val lbl = measurer.measure(t.toString(), labelStyle.copy(color = axisLabelColor))
            drawText(lbl, topLeft = Offset(
                padLeft - lbl.size.width - 4.dp.toPx(),
                (y - lbl.size.height / 2f).coerceIn(0f, usableH - lbl.size.height),
            ))
        }

        // New-per-scan bars (behind the line). Height eased in with the sweep.
        val barW = (plotW / (n * 2f)).coerceAtMost(barMaxW)
        trend.forEachIndexed { i, p ->
            if (p.newCount > 0) {
                val x = xAt(i)
                val top = yFor(p.newCount * appear.value)
                drawRoundRect(
                    color = barColor.copy(alpha = 0.55f),
                    topLeft = Offset(x - barW / 2f, top),
                    size = androidx.compose.ui.geometry.Size(barW, usableH - top),
                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(corner, corner),
                )
            }
        }

        // Active-findings line: a Catmull-Rom-smoothed curve through the points,
        // revealed left-to-right by clipping to the swept fraction of the width.
        val pts = trend.mapIndexed { i, p -> Offset(xAt(i), yFor(p.active.toFloat())) }
        val path = catmullRomPath(pts)
        clipRect(right = padLeft + plotW * appear.value) {
            drawPath(path, color = lineColor, style = Stroke(width = lineStroke, cap = StrokeCap.Round))
        }
        // Hollow ring markers, faded/scaled in as the sweep passes each point.
        pts.forEachIndexed { i, c ->
            val reveal = ((appear.value * plotW - (c.x - padLeft)) / (2f * markerR)).coerceIn(0f, 1f)
            if (reveal > 0f) {
                drawCircle(color = markerFill, radius = markerR * reveal, center = c)
                drawCircle(color = lineColor, radius = markerR * reveal, center = c,
                    style = Stroke(width = 2.dp.toPx()))
            }
        }
    }
}

/**
 * A smooth [Path] through [pts] using a Catmull-Rom spline (converted to cubic
 * Bézier segments), matching iOS `.interpolationMethod(.catmullRom)`. Falls back to
 * a straight move/line for fewer than three points.
 */
private fun catmullRomPath(pts: List<Offset>): Path {
    val path = Path()
    if (pts.isEmpty()) return path
    path.moveTo(pts[0].x, pts[0].y)
    if (pts.size < 3) {
        for (i in 1 until pts.size) path.lineTo(pts[i].x, pts[i].y)
        return path
    }
    for (i in 0 until pts.size - 1) {
        val p0 = pts[if (i == 0) 0 else i - 1]
        val p1 = pts[i]
        val p2 = pts[i + 1]
        val p3 = pts[if (i + 2 < pts.size) i + 2 else pts.size - 1]
        // Standard Catmull-Rom → Bézier control points (tension 0).
        val c1 = Offset(p1.x + (p2.x - p0.x) / 6f, p1.y + (p2.y - p0.y) / 6f)
        val c2 = Offset(p2.x - (p3.x - p1.x) / 6f, p2.y - (p3.y - p1.y) / 6f)
        path.cubicTo(c1.x, c1.y, c2.x, c2.y, p2.x, p2.y)
    }
    return path
}

@Composable
private fun LegendItem(color: androidx.compose.ui.graphics.Color, icon: ImageVector, label: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(14.dp))
        Spacer(Modifier.width(4.dp))
        Text(label, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

// MARK: - All-time breakdown (selectable by Type / Risk / Location)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AllTimeBreakdown(records: List<ScanRecord>) {
    var dimension by rememberSaveable { mutableStateOf(BreakdownDimension.TYPE) }
    val rows = remember(records, dimension) { InsightsMath.uniqueFindings(records, dimension) }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("All-Time Breakdown", style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.padding(horizontal = 4.dp))
        // Dimension selector: group the deduplicated finding set by Type / Risk / Location.
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 4.dp)) {
            BreakdownDimension.entries.forEachIndexed { i, dim ->
                SegmentedButton(
                    selected = dimension == dim,
                    onClick = { dimension = dim },
                    shape = SegmentedButtonDefaults.itemShape(i, BreakdownDimension.entries.size),
                ) { Text(dim.label) }
            }
        }
        if (rows.isEmpty()) {
            Text("No findings recorded yet.", style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 4.dp))
        } else {
            Card {
                Column {
                    rows.take(10).forEachIndexed { i, (label, count) ->
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            BreakdownRowIcon(dimension, label)
                            Spacer(Modifier.width(12.dp))
                            Text(
                                if (dimension == BreakdownDimension.TYPE) ValidatorLabels.singular(label) else label,
                                modifier = Modifier.weight(1f),
                                style = MaterialTheme.typography.bodyMedium,
                                maxLines = 1, overflow = TextOverflow.Ellipsis,
                            )
                            Text("$count", style = MaterialTheme.typography.bodyMedium,
                                fontWeight = FontWeight.Bold,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        if (i < rows.take(10).size - 1) HorizontalDivider(Modifier.padding(start = 46.dp))
                    }
                }
            }
        }
    }
}

/** The leading icon for a breakdown row, per dimension. */
@Composable
private fun BreakdownRowIcon(dimension: BreakdownDimension, label: String) {
    when (dimension) {
        BreakdownDimension.TYPE -> Icon(iconFor(label), contentDescription = null,
            tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(22.dp))
        BreakdownDimension.RISK -> {
            // Colored dot for the confidence band (label is High/Medium/Low).
            val band = Confidence.entries.firstOrNull { it.label == label } ?: Confidence.LOW
            Box(Modifier.size(14.dp).clip(CircleShape).background(band.color))
        }
        BreakdownDimension.LOCATION -> Icon(Icons.Default.Folder, contentDescription = null,
            tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(22.dp))
    }
}

// MARK: - Scan history

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ScanHistory(
    records: List<ScanRecord>,
    sensitivity: FindingSensitivity,
    onSelect: (ScanRecord) -> Unit,
) {
    var grouping by rememberSaveable { mutableStateOf(HistoryGrouping.FLAT) }
    // Local UTC offset + a stable "now" for pure period bucketing. Recomputed only
    // when records/grouping change (fine for display; not a live clock).
    val groups = remember(records, grouping) {
        val tz = java.util.TimeZone.getDefault()
        InsightsMath.groupedHistory(
            records, grouping,
            zoneOffsetMillis = tz.getOffset(System.currentTimeMillis()),
            nowMillis = System.currentTimeMillis(),
        )
    }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Scan History", style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.padding(horizontal = 4.dp))
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 4.dp)) {
            HistoryGrouping.entries.forEachIndexed { i, g ->
                SegmentedButton(
                    selected = grouping == g,
                    onClick = { grouping = g },
                    shape = SegmentedButtonDefaults.itemShape(i, HistoryGrouping.entries.size),
                ) { Text(g.label) }
            }
        }
        if (grouping == HistoryGrouping.FLAT) {
            Card { HistoryRows(groups.firstOrNull()?.records.orEmpty(), sensitivity, onSelect) }
            if (records.size > InsightsMath.FLAT_HISTORY_CAP) {
                Text("Showing the ${InsightsMath.FLAT_HISTORY_CAP} most recent. " +
                    "Group by week or month to see more.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 4.dp))
            }
        } else {
            // Collapsible period sections; the most-recent period starts expanded.
            groups.forEachIndexed { idx, group ->
                HistoryPeriod(group, startExpanded = idx == 0, sensitivity = sensitivity, onSelect = onSelect)
            }
        }
    }
}

/** A collapsible period section (week/month) of scan history. */
@Composable
private fun HistoryPeriod(
    group: HistoryGroup,
    startExpanded: Boolean,
    sensitivity: FindingSensitivity,
    onSelect: (ScanRecord) -> Unit,
) {
    var expanded by rememberSaveable(group.title) { mutableStateOf(startExpanded) }
    // Findings across the period, so the header carries both counts like iOS
    // ("N scans · M findings" — HistoryBucket).
    // Narrowed like every other displayed count, so a period header cannot exceed the sum of
    // the rows beneath it.
    val periodFindings = remember(group, sensitivity) {
        group.records.sumOf { HomeLandingData.bandsOf(it, sensitivity).total }
    }
    Card {
        // animateContentSize gives the expand/collapse the same easeInOut feel as
        // iOS's withAnimation on the period toggle (audit #6).
        Column(Modifier.animateContentSize()) {
            Row(
                Modifier.fillMaxWidth()
                    .clickable(
                        onClickLabel = if (expanded) "Collapse ${group.title}" else "Expand ${group.title}",
                    ) { expanded = !expanded }
                    .semantics { stateDescription = if (expanded) "Expanded" else "Collapsed" }
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(if (expanded) Icons.Default.ExpandMore else Icons.AutoMirrored.Filled.KeyboardArrowRight,
                    contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
                Text(group.title, modifier = Modifier.weight(1f),
                    style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold,
                    color = MaterialTheme.colorScheme.primary)
                Text("${pluralize(group.records.size, "scan")} · ${pluralize(periodFindings, "finding")}",
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (expanded) {
                HorizontalDivider()
                HistoryRows(group.records, sensitivity, onSelect)
            }
        }
    }
}

/** The rows of a history section: one tappable row per scan record. */
@Composable
private fun HistoryRows(
    records: List<ScanRecord>,
    sensitivity: FindingSensitivity,
    onSelect: (ScanRecord) -> Unit,
) {
    Column {
        records.forEachIndexed { i, record ->
            Row(
                Modifier.fillMaxWidth().clickable(onClick = { onSelect(record) })
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f)) {
                    Text(record.folderName, style = MaterialTheme.typography.bodyMedium,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(relativeTime(record.dateMillis),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Column(horizontalAlignment = Alignment.End) {
                    Text(
                        pluralize(HomeLandingData.bandsOf(record, sensitivity).total, "finding"),
                        style = MaterialTheme.typography.bodySmall,
                    )
                    if (record.newFindingsCount > 0) {
                        Text("+${record.newFindingsCount} new",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.primary,
                            fontWeight = FontWeight.Bold)
                    }
                }
                Spacer(Modifier.width(8.dp))
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
            }
            if (i < records.size - 1) HorizontalDivider(Modifier.padding(start = 12.dp))
        }
    }
}

// (relativeTime moved to TimeFormat.kt — shared with the Home landing.)

// MARK: - Per-scan detail

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ScanRecordDetailScreen(
    // One location's record, or every record of one scan session (a device scan writes one
    // per location). Shown as one scan: totals add up, and Finding Locations is grouped by
    // location, worst first. The Home "Latest scan" card and the widget open the session,
    // because they show its totals; opening one location from them read 6 under a card
    // reading 84.
    records: List<ScanRecord>,
    // The level this detail is DISPLAYED at, not the level the scan ran at: a history row
    // reading "74" must not open a detail reading "128".
    sensitivity: FindingSensitivity,
    onBack: () -> Unit,
    // Open a location's file or photo (MainActivity resolves it: in session, rescan, or
    // why not). Null hides the open affordance.
    onOpenLocation: ((record: ScanRecord, filePath: String) -> Unit)? = null,
    // A band to start filtered to (the widget's High/Med/Low counts land here).
    initialBand: Confidence? = null,
) {
    // Tapping a count narrows "Finding Locations" to that band; tapping it again clears it.
    var band by rememberSaveable { mutableStateOf(initialBand) }
    val sections = remember(records, sensitivity, band) {
        HistoryLocations.sections(records, sensitivity, band)
    }
    val bands = remember(records, sensitivity) { HistoryLocations.totals(records, sensitivity) }
    val newest = records.maxByOrNull { it.dateMillis } ?: return
    val several = records.size > 1
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Scan Detail") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(
            Modifier.padding(padding).fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            item {
                DetailCard("Overview") {
                    if (several) {
                        DetailRow("Locations", "${records.size}")
                    } else {
                        DetailRow("Folder", newest.folderName)
                    }
                    DetailRow("Date", DateFormat.getDateTimeInstance(
                        DateFormat.MEDIUM, DateFormat.SHORT).format(Date(newest.dateMillis)))
                    DetailRow("Files Scanned", "${records.sumOf { it.totalFiles }}")
                    // Narrowed too: a history row reading "74" must not open a detail
                    // reading "128". The record keeps every band; this is the display.
                    DetailRow("Total Findings", "${bands.total}")
                    DetailRow("New Findings", "${records.sumOf { it.newFindingsCount }}")
                }
            }
            item {
                DetailCard("Confidence Breakdown") {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        for ((c, label, n) in listOf(
                            Triple(Confidence.HIGH, "High", bands.high),
                            Triple(Confidence.MEDIUM, "Med", bands.medium),
                            Triple(Confidence.LOW, "Low", bands.low),
                        )) {
                            ConfidencePill(
                                label, n, c.color, Modifier.weight(1f),
                                selected = band == c,
                                onClick = if (n > 0) ({ band = if (band == c) null else c }) else null,
                            )
                        }
                    }
                }
            }
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        band?.let { "Finding Locations · ${it.label} only" } ?: "Finding Locations",
                        style = MaterialTheme.typography.titleSmall,
                        color = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.padding(horizontal = 4.dp).weight(1f),
                    )
                    if (band != null) TextButton(onClick = { band = null }) { Text("Show all") }
                }
            }
            for (section in sections) {
                if (several) {
                    item(key = "hdr:${section.record.id}") {
                        Text(
                            "${section.record.folderName.displaySafe} · ${pluralize(section.count, "finding")}",
                            style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp),
                        )
                    }
                }
                section.files.forEach { (path, sigs) ->
                    item(key = "loc:${section.record.id}:$path") {
                        // displaySafeFileName (inside insightsNames), not a bare
                        // substringAfterLast: this name comes from a path, so it never
                        // passed through Bridge's decode.
                        FileLocationGroup(
                            section.names[path] ?: path.displaySafeFileName,
                            sigs,
                            onOpen = onOpenLocation?.let { open -> { open(section.record, path) } },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun FileLocationGroup(name: String, findings: List<SignedFinding>, onOpen: (() -> Unit)? = null) {
    var expanded by remember { mutableStateOf(false) }
    val sigs = findings.map { it.signature }
    // The worst band in this file, as a colored bar on the card's edge.
    val worst = findings.minByOrNull { it.confidence.sortRank }?.confidence
    Card {
        Column {
            Row(
                Modifier.fillMaxWidth().clickableNoRipple { expanded = !expanded }
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                worst?.let {
                    Box(Modifier.size(width = 4.dp, height = 28.dp).clip(RoundedCornerShape(2.dp))
                        .background(it.color))
                    Spacer(Modifier.width(10.dp))
                }
                Text("$name (${sigs.size})", modifier = Modifier.weight(1f),
                    style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (onOpen != null) {
                    IconButton(onClick = onOpen) {
                        Icon(Icons.AutoMirrored.Filled.OpenInNew, contentDescription = "Open $name",
                            tint = MaterialTheme.colorScheme.primary)
                    }
                }
                Icon(if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
                    contentDescription = if (expanded) "Collapse" else "Expand",
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (expanded) {
                sigs.sortedBy { it.line }.forEach { sig ->
                    Row(
                        Modifier.fillMaxWidth().padding(start = 24.dp, end = 12.dp, top = 4.dp, bottom = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(ValidatorLabels.singular(sig.type),
                            style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                        Text("Line ${sig.line}", style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                Spacer(Modifier.height(6.dp))
            }
        }
    }
}

@Composable
private fun DetailCard(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(horizontal = 4.dp))
        Card {
            Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp), content = content)
        }
    }
}

@Composable
private fun DetailRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth()) {
        Text(label, style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
        Text(value, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun ConfidencePill(
    label: String,
    count: Int,
    color: androidx.compose.ui.graphics.Color,
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    onClick: (() -> Unit)? = null,
) {
    Column(
        modifier
            .clip(RoundedCornerShape(8.dp))
            .background(color.copy(alpha = if (selected) 0.30f else if (count > 0) 0.12f else 0.05f))
            .then(if (selected) Modifier.border(2.dp, color, RoundedCornerShape(8.dp)) else Modifier)
            .then(if (onClick != null) Modifier.clickable(
                onClickLabel = if (selected) "Show all findings" else "Show only $label findings",
                onClick = onClick,
            ) else Modifier)
            .padding(vertical = 8.dp)
            .semantics { if (onClick != null) this.selected = selected },
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text("$count", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold,
            color = if (count > 0) color else MaterialTheme.colorScheme.onSurfaceVariant)
        Text(label, style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

// MARK: - Empty state

@Composable
private fun InsightsEmpty(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize(), Alignment.Center) {
        Column(Modifier.padding(40.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.AutoMirrored.Filled.TrendingUp, contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(48.dp))
            Spacer(Modifier.height(16.dp))
            Text("No scan history yet", style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(8.dp))
            Text("Scan a folder and your results will appear here over time, showing trends " +
                "and new discoveries.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center)
        }
    }
}
