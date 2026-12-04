// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * Pure, testable derivation of everything the Home landing shows from the persisted
 * Insights history. Mirrors iOS `HomeView`'s computed properties (`current`,
 * `latestSessionSummary`, `recentLocations`) — the landing reads ONLY from history (masked shapes
 * + counts), never live scan state, so it stays consistent with Insights and the
 * "on-device, masked-only" invariant holds (no raw values ever reach this layer).
 */
object HomeLandingData {
    /** How many distinct recent locations the landing lists (matches iOS: 3). */
    const val RECENT_LIMIT = 3

    /** True once at least one scan has been recorded — drives the empty state. */
    fun hasHistory(records: List<ScanRecord>): Boolean = records.isNotEmpty()

    /**
     * The "Latest scan" card's subject: the whole of the most recent scan, which can span
     * several locations.
     *
     * A device scan writes one record per location, so the newest single record is an arbitrary
     * one of them — observed on a real scan as "Pictures · All Clear" immediately after a scan
     * that had just found 74 findings in Downloads. Aggregating the session is what makes the
     * card describe what the user actually did.
     */
    fun latestSessionSummary(
        records: List<ScanRecord>,
        sensitivity: FindingSensitivity,
    ): SessionSummary? {
        val session = InsightsMath.latestSession(records)
        if (session.isEmpty()) return null
        val bands = session.map { bandsOf(it, sensitivity) }
        return SessionSummary(
            // One location keeps its own name; several are the device scan, and naming it after
            // any one of them would understate what was read.
            name = if (session.size == 1) session.single().folderName else DEVICE_SCAN_LABEL,
            locationCount = session.size,
            bands = Bands(
                high = bands.sumOf { it.high },
                medium = bands.sumOf { it.medium },
                low = bands.sumOf { it.low },
            ),
            // The newest record of the session, for the "See scan" deep link. The one with the
            // most findings would be more useful, but tapping through must land somewhere
            // predictable, and Insights lists the rest.
            openTarget = session.first(),
        )
    }

    /** What the "Latest scan" card renders: one scan, however many locations it covered. */
    data class SessionSummary(
        val name: String,
        val locationCount: Int,
        val bands: Bands,
        val openTarget: ScanRecord,
    )

    /**
     * Active findings across the latest scan of every location — the "Overall" card.
     * Identical to the Insights "Active Findings" tile (SPEC §2.12): the surfaces must
     * always show the same number.
     */
    fun activeFindings(records: List<ScanRecord>, sensitivity: FindingSensitivity): Int =
        InsightsMath.activeFindings(records, sensitivity)

    /**
     * One record's H/M/L, narrowed to the bands [sensitivity] actually reports.
     *
     * Home reads persisted records, which store findings UNFILTERED on purpose — so widening
     * the Report level later needs no rescan. But displaying them unfiltered made Home
     * contradict the Dashboard about the very same scan: at the Balanced default a real scan
     * showed "128 findings · H 65 M 9 L 54" on Home and "74 findings" on the Dashboard, the
     * difference being exactly the 54 low-confidence findings the level withholds. Two
     * adjacent screens disagreeing about one number is the kind of thing that makes a user
     * stop trusting all of them.
     *
     * Filtering by BAND is exact here, not an approximation: a record's totalFindings is
     * `highCount + mediumCount + lowCount` by construction (InsightsMath.appended counts the
     * same list three ways), and the sensitivity level is itself defined as a set of bands.
     * So dropping a band's count is precisely what the display filter does to the live scan.
     */
    fun bandsOf(record: ScanRecord, sensitivity: FindingSensitivity): Bands = Bands(
        high = if (sensitivity.includes(Confidence.HIGH)) record.highCount else 0,
        medium = if (sensitivity.includes(Confidence.MEDIUM)) record.mediumCount else 0,
        low = if (sensitivity.includes(Confidence.LOW)) record.lowCount else 0,
    )

    /**
     * How many findings the most recent scan cleared up — the reward half of the answer.
     *
     * On Home this is deliberately the PER-SCAN figure, not the all-time one: the landing
     * answers "what just happened", and the cumulative total belongs on Insights where
     * trends live. Zero is not rendered — "0 remediated" after a scan that found nothing to
     * clear is noise, and this line exists to acknowledge work the user actually did.
     */
    fun remediatedThisScan(records: List<ScanRecord>): Int =
        InsightsMath.remediation(records).thisScan

    /**
     * High/Medium/Low across the latest scan of every location — powers the Overall donut.
     * Narrowed to the reported bands for the same reason as [bandsOf].
     */
    fun activeBands(records: List<ScanRecord>, sensitivity: FindingSensitivity): Bands {
        val latest = InsightsMath.latestPerLocation(records).values.map { bandsOf(it, sensitivity) }
        return Bands(
            high = latest.sumOf { it.high },
            medium = latest.sumOf { it.medium },
            low = latest.sumOf { it.low },
        )
    }

    /**
     * The recent-scans list: the newest scan per distinct location, most-recent
     * first, capped at [RECENT_LIMIT]. Deduping by `folderPath` means rescanning the
     * same folder updates its single row rather than stacking duplicates — matching
     * iOS `recentLocations`.
     */
    fun recentLocations(records: List<ScanRecord>): List<ScanRecord> {
        val seen = HashSet<String>()
        val out = ArrayList<ScanRecord>(RECENT_LIMIT)
        for (r in records.sortedByDescending { it.dateMillis }) {
            if (seen.add(r.folderPath)) {
                out.add(r)
                if (out.size == RECENT_LIMIT) break
            }
        }
        return out
    }

    /** H/M/L counts for a donut/threat derivation. */
    data class Bands(val high: Int, val medium: Int, val low: Int) {
        val total: Int get() = high + medium + low
    }

    /** One colored arc of the risk donut, as fractions of the full ring [0, 1]. */
    data class DonutSegment(val band: Confidence, val start: Float, val sweep: Float)

    /**
     * Split the ring into proportional H→M→L segments (zero bands omitted), matching
     * iOS `RiskDonut.segments`. Contiguous: each segment starts where the previous
     * ended, and the last is stretched to close the ring exactly at 1.0 so float
     * rounding can't leave a sliver gap. Empty when there are no findings (the
     * composable then draws a neutral track ring instead).
     */
    fun donutSegments(high: Int, medium: Int, low: Int): List<DonutSegment> {
        val total = high + medium + low
        if (total <= 0) return emptyList()
        val out = ArrayList<DonutSegment>(3)
        var start = 0f
        for ((band, count) in listOf(
            Confidence.HIGH to high, Confidence.MEDIUM to medium, Confidence.LOW to low,
        )) {
            if (count <= 0) continue
            out.add(DonutSegment(band, start, count.toFloat() / total))
            start += count.toFloat() / total
        }
        val last = out.last()
        out[out.size - 1] = last.copy(sweep = 1f - last.start)
        return out
    }
}

/**
 * HOME LANDING: the calm at-a-glance overview and launch pad, backed entirely by the
 * persisted Insights history. The Android counterpart to iOS `HomeView` — two risk
 * cards (Latest scan / Overall), a "Scan Something" launch pad, and a Recent Scans
 * list — rendered as Material 3 cards. Navigation stays drawer-based (SPEC §2.0):
 * this screen is the drawer's [Routes.LANDING] start destination, not a tab.
 *
 * Everything here is derived by the pure [HomeLandingData]; the screen is
 * display-only and holds no scan state.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomeLandingScreen(
    records: List<ScanRecord>,
    // The level the app is REPORTING at. Home reads persisted records, which are stored
    // unfiltered, so without this the landing contradicts the Dashboard about the same scan.
    sensitivity: FindingSensitivity,
    onOpenDrawer: () -> Unit,
    onScanFolder: () -> Unit,
    onScanPreset: (QuickScanPreset) -> Unit,   // Downloads / Camera / Pictures quick tiles
    deepScanActive: Boolean,                   // All-files access held → presets scan whole folder
    // What the one-button device scan will cover, and the actions that drive it.
    deviceScanPlan: DeviceScanPlan,
    isScanning: Boolean,
    onScanDevice: () -> Unit,
    onCancelScan: () -> Unit,
    onScanPhotos: (() -> Unit)?,   // null until Android photo/OCR ships (backlog #14)
    // What the device scan is doing right now, when there is something more specific to say
    // than "Scanning…" (the photo pass is minutes long and reports its own count).
    scanProgressLabel: String? = null,
    // The card's action when the plan has no source yet. Defaults to the folder picker; the
    // Activity passes the photo-permission request, which is the one-step setup.
    onSetUpDevice: (() -> Unit)? = null,
    // Places (#78): those needing attention get an amber line with their fix on the card, and
    // "Manage places" opens the list.
    places: List<ScanPlace> = emptyList(),
    onPlaceAction: (ScanPlace) -> Unit = {},
    onManagePlaces: (() -> Unit)? = null,
    onOpenSettings: () -> Unit,
    onOpenScanDetail: (ScanRecord) -> Unit,
    onOpenInsights: () -> Unit,
    onLoadSample: (() -> Unit)? = null,   // debug-only sample data; null in release
) {
    val hasHistory = HomeLandingData.hasHistory(records)
    val activeBands = remember(records, sensitivity) {
        HomeLandingData.activeBands(records, sensitivity)
    }
    val latestSession = remember(records, sensitivity) {
        HomeLandingData.latestSessionSummary(records, sensitivity)
    }
    val recent = remember(records) { HomeLandingData.recentLocations(records) }
    val remediatedThisScan = remember(records) { HomeLandingData.remediatedThisScan(records) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Ferret Scan") },
                navigationIcon = {
                    IconButton(onClick = onOpenDrawer) {
                        Icon(Icons.Default.Menu, contentDescription = "Menu")
                    }
                },
                actions = {
                    IconButton(onClick = onOpenSettings) {
                        Icon(Icons.Default.Tune, contentDescription = "Settings")
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier
                .padding(padding)
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            // 1. THE primary action. First on the screen because it is the one thing most
            // users should do, and because four equal-weight tiles made them choose a strategy
            // before they had any findings to reason about.
            DeviceScanCard(
                plan = deviceScanPlan,
                isScanning = isScanning,
                progressLabel = scanProgressLabel,
                onScan = onScanDevice,
                onCancel = onCancelScan,
                onSetUp = onSetUpDevice ?: onScanFolder,
                places = places,
                onPlaceAction = onPlaceAction,
                onManagePlaces = onManagePlaces,
            )

            // 2. Risk cards (or the never-scanned empty state).
            if (!hasHistory) {
                EmptyRiskCard()
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (latestSession != null) {
                        val b = latestSession.bands
                        RiskCard(
                            title = "Latest scan",
                            // "This device · 3 places" rather than one folder's name, so the card
                            // cannot describe a fraction of what the scan read.
                            subtitle = if (latestSession.locationCount > 1) {
                                "${latestSession.name} · ${latestSession.locationCount} places"
                            } else {
                                latestSession.name
                            },
                            high = b.high, medium = b.medium, low = b.low,
                            level = ThreatLevel.from(true, b.high, b.medium, b.low),
                            hint = "See scan",
                            a11yHint = "Opens this scan's details",
                            modifier = Modifier.weight(1f),
                            onClick = { onOpenScanDetail(latestSession.openTarget) },
                        )
                    }
                    RiskCard(
                        title = "Overall",
                        subtitle = "active findings",
                        high = activeBands.high, medium = activeBands.medium, low = activeBands.low,
                        level = ThreatLevel.from(true, activeBands.high, activeBands.medium, activeBands.low),
                        hint = "See insights",
                        a11yHint = "Opens Insights",
                        modifier = Modifier.weight(1f),
                        onClick = onOpenInsights,
                    )
                }
                // What the last scan cleaned up. Sits under the two risk cards because it
                // qualifies them: a lower "Overall" number is only good news if it is
                // because findings went away rather than because less was looked at, and
                // this is the line that says which. Hidden at zero.
                if (remediatedThisScan > 0) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    ) {
                        Icon(
                            Icons.Default.CheckCircle,
                            contentDescription = null,
                            tint = BrandSuccess,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(8.dp))
                        Text(
                            "${pluralize(remediatedThisScan, "finding")} cleared up in your last scan",
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }

            // 3. Recent scans (omitted entirely when empty — matches iOS).
            if (recent.isNotEmpty()) {
                RecentScans(recent, sensitivity, onOpenScanDetail, onSeeAll = onOpenInsights)
            }

            // 4. The launch pad, DEMOTED rather than deleted. iOS removes its equivalent
            // because its Scan tab already owns both actions; Android has no Scan tab, so the
            // Photos tile is the only route to the photo screen in the whole app and neither
            // the drawer nor the app-icon shortcuts offer the folder presets. Deleting it would
            // orphan a screen and three features — and individual folder choice is meant to
            // stay available, just not to compete with the primary action.
            LaunchPad(
                onScanFolder = onScanFolder,
                onScanPreset = onScanPreset,
                deepScanActive = deepScanActive,
                onScanPhotos = onScanPhotos,
            )

            // Debug-only: seed a demo folder so the scanner can be exercised without
            // picking files. Never present in a release build (onLoadSample is null).
            if (onLoadSample != null) {
                TextButton(onClick = onLoadSample, modifier = Modifier.padding(horizontal = 4.dp)) {
                    Icon(Icons.Default.Science, contentDescription = null)
                    Spacer(Modifier.width(8.dp))
                    Text("Load sample data")
                }
            }
        }
    }
}

// MARK: - Risk cards

@Composable
private fun RiskCard(
    title: String,
    subtitle: String,
    high: Int,
    medium: Int,
    low: Int,
    level: ThreatLevel,
    hint: String,
    a11yHint: String,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val levelColor = level.color
    // Collapse the card into a single labelled button for TalkBack: it announces the
    // verdict + counts + hint rather than reading each chip as a separate stop.
    val cardLabel = "$title: ${level.label}. $high high, $medium medium, $low low. $hint"
    Card(
        onClick = onClick,
        // A slightly larger radius than the launch tiles / recent-scans container
        // promotes the two hero risk cards in the visual hierarchy (iOS steps 16→12).
        shape = RoundedCornerShape(20.dp),
        modifier = modifier.semantics(mergeDescendants = true) {
            contentDescription = cardLabel
            onClick(label = a11yHint, action = null)
        },
    ) {
        Column(
            Modifier.fillMaxWidth().padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(title.uppercase(), style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant)
            RiskDonut(high = high, medium = medium, low = low, level = level,
                modifier = Modifier.size(96.dp))
            Text(level.label, style = MaterialTheme.typography.titleSmall,
                color = levelColor, fontWeight = FontWeight.Bold)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                CountDot("H", high, Confidence.HIGH.color)
                CountDot("M", medium, Confidence.MEDIUM.color)
                CountDot("L", low, Confidence.LOW.color)
            }
            Text(subtitle, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(hint, style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(16.dp))
            }
        }
    }
}

/**
 * A compact donut whose ring splits into proportional High/Medium/Low arcs, so the
 * colored areas mean something (each band's share of findings) — the Android
 * counterpart of iOS `RiskDonut`. The center stacks the threat icon, the total
 * count, and a "findings" caption. With zero findings it draws a neutral track
 * ring (an all-clear scan and the not-scanned empty card both read as a calm,
 * uncolored ring). Purely decorative for TalkBack (semantics cleared here): every
 * enclosing card already announces the verdict and counts in its own label.
 */
@Composable
private fun RiskDonut(
    high: Int,
    medium: Int,
    low: Int,
    level: ThreatLevel,
    modifier: Modifier = Modifier,
) {
    val total = high + medium + low
    // Resolve theme-aware colors in composable context; the Canvas lambda only
    // consumes the values (same pattern as the Dashboard gauge).
    val segments = HomeLandingData.donutSegments(high, medium, low)
        .map { it to it.band.color }
    val track = MaterialTheme.colorScheme.surfaceVariant
    val levelColor = level.color

    // Sweep the ring in from 12 o'clock whenever the counts change (mirrors the
    // iOS 0.5s ease-in-out on value change).
    val progress = remember { Animatable(0f) }
    LaunchedEffect(high, medium, low) {
        progress.snapTo(0f)
        progress.animateTo(1f, tween(durationMillis = 600, easing = FastOutSlowInEasing))
    }

    Box(modifier.clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val stroke = 10.dp.toPx()
            val inset = stroke / 2
            val arcSize = Size(size.width - stroke, size.height - stroke)
            val topLeft = Offset(inset, inset)
            if (segments.isEmpty()) {
                drawArc(
                    color = track, startAngle = 0f, sweepAngle = 360f, useCenter = false,
                    topLeft = topLeft, size = arcSize, style = Stroke(width = stroke),
                )
            } else {
                // Scale start AND sweep by the animation progress so the segments
                // stay contiguous while the ring grows.
                val p = progress.value
                for ((seg, color) in segments) {
                    drawArc(
                        color = color,
                        startAngle = -90f + seg.start * 360f * p,
                        sweepAngle = seg.sweep * 360f * p,
                        useCenter = false, topLeft = topLeft, size = arcSize,
                        style = Stroke(width = stroke, cap = StrokeCap.Butt),
                    )
                }
            }
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(level.icon, contentDescription = null, tint = levelColor,
                modifier = Modifier.size(22.dp))
            Text("$total", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text(if (total == 1) "finding" else "findings",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** A tiny "H 3"-style chip: a colored dot + letter + count at full strength. */
@Composable
private fun CountDot(letter: String, count: Int, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(7.dp).clip(CircleShape).background(color))
        Spacer(Modifier.width(3.dp))
        // Full-strength, bold, tabular figures so the counts read as crisp confident
        // numbers rather than muted caption text (iOS renders these at primary
        // strength with monospaced digits). The colored dot carries the band meaning.
        Text(
            "$letter $count",
            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
        )
    }
}

@Composable
private fun EmptyRiskCard() {
    // The never-scanned state previews the donut as an empty gray ring beside the
    // pitch (matches iOS `emptyRiskCard`), so the first real scan visibly "fills in"
    // the same shape the user has already seen. Same promoted radius as RiskCard.
    Card(Modifier.fillMaxWidth(), shape = RoundedCornerShape(20.dp)) {
        Row(
            Modifier.fillMaxWidth().padding(20.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            RiskDonut(high = 0, medium = 0, low = 0, level = ThreatLevel.NOT_SCANNED,
                modifier = Modifier.size(80.dp))
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Not scanned yet", style = MaterialTheme.typography.titleMedium)
                Text(
                    "Scan a folder below to see what sensitive data you're holding.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

// MARK: - Device scan card

/**
 * The single primary action: one elevated card, one filled button, and the scope it covers
 * stated directly beneath it.
 *
 * The shape is iOS's device-scan card, and the reason it is one prominent card rather than a
 * grid of equal tiles is the same on both platforms: a security app's Home should have one
 * obvious thing to do. Four same-sized tiles make the user choose a strategy before they have
 * any findings to reason about.
 *
 * What is NOT copied from iOS is any claim the button cannot back. [DeviceScanPlan] derives the
 * label, the coverage line and the gap line from the sources the scan will actually read, so
 * the card upgrades its own wording as coverage grows and cannot describe a scan it is not
 * going to run.
 */
@Composable
private fun DeviceScanCard(
    plan: DeviceScanPlan,
    isScanning: Boolean,
    progressLabel: String?,
    onScan: () -> Unit,
    onCancel: () -> Unit,
    onSetUp: () -> Unit,
    places: List<ScanPlace> = emptyList(),
    onPlaceAction: (ScanPlace) -> Unit = {},
    onManagePlaces: (() -> Unit)? = null,
) {
    Card(
        Modifier.fillMaxWidth(),
        elevation = CardDefaults.elevatedCardElevation(defaultElevation = 3.dp),
        colors = CardDefaults.elevatedCardColors(),
    ) {
        Column(
            Modifier.fillMaxWidth().padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    Icons.Default.PhonelinkLock,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(24.dp),
                )
                Spacer(Modifier.width(10.dp))
                Text(
                    "Check this device",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                )
            }

            // Before the button: a place needing attention is skipped by the scan, so the user
            // sees which and why before tapping it, with the one-tap fix right there.
            places.filter { it.status.needsAttention }.forEach { place ->
                PlaceAttentionBanner(place, onAction = { onPlaceAction(place) })
            }

            if (isScanning) {
                // Progress belongs on the card that started it, and it keeps its own stop —
                // a long scan with no way out is what makes people force-quit.
                Text(
                    progressLabel ?: "Scanning…",
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                )
                LinearProgressIndicator(Modifier.fillMaxWidth())
                TextButton(onClick = onCancel) { Text("Cancel") }
            } else {
                Button(
                    onClick = if (plan.hasAnySource) onScan else onSetUp,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                ) {
                    Icon(Icons.Default.Search, contentDescription = null)
                    Spacer(Modifier.width(8.dp))
                    Text(plan.buttonLabel, fontWeight = FontWeight.Bold)
                }
                // The scope, immediately under the button that acts on it, so the two are read
                // together rather than the claim being somewhere the user has to go looking.
                plan.coverageLine?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                // What it will miss. Not hidden behind a chevron: a user who believes "my
                // device" means everything has to be corrected before they act on the result,
                // not after.
                plan.gapLine?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.tertiary,
                    )
                }
                plan.gapHint?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                if (onManagePlaces != null && places.isNotEmpty()) {
                    TextButton(onClick = onManagePlaces, contentPadding = PaddingValues(0.dp)) {
                        Text("${PlaceStatusEngine.summary(places)} · Manage places")
                    }
                }
                if (!plan.hasAnySource) {
                    Text(
                        "Ferret Scan has nothing it can read yet. Allow photo access to scan " +
                            "your photos, pick a folder, or turn on All-files access to cover " +
                            "Downloads, Camera and Pictures.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}

// MARK: - Launch pad

@Composable
private fun LaunchPad(
    onScanFolder: () -> Unit,
    onScanPreset: (QuickScanPreset) -> Unit,
    deepScanActive: Boolean,
    onScanPhotos: (() -> Unit)?,
) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Scan something specific", style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.padding(horizontal = 4.dp))
        // Quick-Scan presets: one tap opens the picker already in Downloads / Camera
        // (or, with Deep scan on, scans the whole folder directly). When Deep scan is
        // active the subtitle says so, so the user knows the whole folder is covered
        // rather than just a subfolder they'd otherwise grant.
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            LaunchTile(
                title = QuickScanPreset.DOWNLOADS.label,
                subtitle = if (deepScanActive) "Full folder" else QuickScanPreset.DOWNLOADS.subtitle,
                icon = Icons.Default.Download,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.weight(1f),
                onClick = { onScanPreset(QuickScanPreset.DOWNLOADS) },
            )
            LaunchTile(
                title = QuickScanPreset.CAMERA.label,
                subtitle = if (deepScanActive) "Full folder" else QuickScanPreset.CAMERA.subtitle,
                icon = Icons.Default.PhotoCamera,
                tint = MaterialTheme.colorScheme.secondary,
                modifier = Modifier.weight(1f),
                onClick = { onScanPreset(QuickScanPreset.CAMERA) },
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            // Pictures has a tile because the device-scan card's gap hint sends the user
            // "to the tiles below" for it. A hint pointing at a control that does not exist is
            // worse than no hint, so the two have to be added together.
            LaunchTile(
                title = QuickScanPreset.PICTURES.label,
                subtitle = if (deepScanActive) "Full folder" else QuickScanPreset.PICTURES.subtitle,
                icon = Icons.Default.Image,
                tint = MaterialTheme.colorScheme.secondary,
                modifier = Modifier.weight(1f),
                onClick = { onScanPreset(QuickScanPreset.PICTURES) },
            )
            LaunchTile(
                title = "Folder",
                subtitle = "Choose any folder",
                icon = Icons.Default.CreateNewFolder,
                tint = MaterialTheme.colorScheme.tertiary,
                modifier = Modifier.weight(1f),
                onClick = onScanFolder,
            )
        }
        // Photos last and on its own row: it is the only entry here that is not a folder — it
        // OCRs images rather than walking a directory — and it is the sole route to that screen
        // in the whole app, so it must not be the tile that gets squeezed.
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            LaunchTile(
                title = "Photos",
                subtitle = if (onScanPhotos != null) "Screenshots, IDs" else "Coming soon",
                icon = Icons.Default.PhotoLibrary,
                tint = MaterialTheme.colorScheme.tertiary,
                modifier = Modifier.weight(1f),
                enabled = onScanPhotos != null,
                onClick = onScanPhotos ?: {},
            )
            Spacer(Modifier.weight(1f))
        }
    }
}

@Composable
private fun LaunchTile(
    title: String,
    subtitle: String,
    icon: ImageVector,
    tint: Color,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    Card(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier,
    ) {
        Column(
            Modifier.fillMaxWidth().padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            TonalIcon(icon, tint = if (enabled) tint else MaterialTheme.colorScheme.outline)
            Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold,
                color = if (enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.outline)
            Text(subtitle, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/**
 * An icon on a soft same-hue tonal chip — the "graphic tile" treatment from the iOS
 * Home launch pad, done the Material way (tonal container rather than a raw glyph).
 */
@Composable
private fun TonalIcon(icon: ImageVector, tint: Color) {
    Box(
        Modifier.size(40.dp).clip(RoundedCornerShape(10.dp)).background(tint.copy(alpha = 0.14f)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(24.dp))
    }
}

// MARK: - Recent scans

@Composable
private fun RecentScans(
    recent: List<ScanRecord>,
    // Narrowed like every other displayed count, or a row reading "74" opens a detail
    // reading "128" — see HomeLandingData.bandsOf.
    sensitivity: FindingSensitivity,
    onOpenScanDetail: (ScanRecord) -> Unit,
    onSeeAll: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Recent Scans", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            TextButton(onClick = onSeeAll) { Text("See All") }
        }
        Card {
            Column {
                recent.forEachIndexed { i, record ->
                    RecentRow(record, sensitivity, onClick = { onOpenScanDetail(record) })
                    if (i < recent.size - 1) HorizontalDivider(Modifier.padding(start = 64.dp))
                }
            }
        }
    }
}

@Composable
private fun RecentRow(record: ScanRecord, sensitivity: FindingSensitivity, onClick: () -> Unit) {
    // photo:-prefixed records come from a photo/OCR scan (iOS keys them this way);
    // everything else is a folder. Android photo/OCR isn't shipped yet, so today
    // this is effectively always a folder — but the check keeps the row correct once
    // it lands, matching iOS.
    val isPhoto = record.folderPath.startsWith("photo")
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TonalIcon(
            if (isPhoto) Icons.Default.PhotoLibrary else Icons.Default.Folder,
            tint = if (isPhoto) MaterialTheme.colorScheme.tertiary
            else MaterialTheme.colorScheme.primary,
        )
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(record.folderName, style = MaterialTheme.typography.bodyMedium,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(relativeTime(record.dateMillis), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        // Total findings; red when any high-risk, so the riskiest locations stand out.
        Text(
            "${HomeLandingData.bandsOf(record, sensitivity).total}",
            style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Bold,
            color = if (HomeLandingData.bandsOf(record, sensitivity).high > 0) Confidence.HIGH.color
            else MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.clearAndSetSemantics {
                contentDescription =
                    pluralize(HomeLandingData.bandsOf(record, sensitivity).total, "finding")
            },
        )
        Spacer(Modifier.width(8.dp))
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
    }
}
