// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.ListAlt
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * Current-scan security posture at a glance: a threat gauge, stat tiles, a
 * findings-by-type breakdown, and a file-health bar. The Android counterpart to
 * iOS `DashboardView` — same information, rendered with Material 3 cards and a
 * Compose-Canvas gauge rather than iOS chrome.
 *
 * Elements drill through to the existing screens (reusing the organizers) instead
 * of bespoke list screens: tiles/segments open the All Findings browser or the
 * document list, where the user already has full group/sort/search.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DashboardScreen(
    state: ScanUiState,
    coverage: CoverageInfo,
    onOpenResults: (ResultsFilter) -> Unit,
    onExportMessage: (String) -> Unit,
    onReset: () -> Unit,
    onBack: () -> Unit,
) {
    var showResetConfirm by remember { mutableStateOf(false) }
    val level = ThreatLevel.of(state)
    val byType = remember(state.visibleFindingsByPath) { findingsByType(state) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Dashboard") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    if (state.hasScanned) {
                        // Export the whole scan (masked-only) as PDF/CSV — mirrors the
                        // iOS Dashboard's leading Export button.
                        ExportAction(
                            dataProvider = { exportDataFrom(state, coverage) },
                            onMessage = onExportMessage,
                        )
                        TextButton(onClick = { showResetConfirm = true }) {
                            Icon(Icons.Default.RestartAlt, contentDescription = null)
                            Spacer(Modifier.width(4.dp))
                            Text("Reset")
                        }
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(
            Modifier.padding(padding).fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            item { ThreatGauge(level, state, coverage) }
            if (state.hasScanned) {
                // Prominent entry point to the full results browser (unfiltered).
                item {
                    Button(
                        onClick = { onOpenResults(ResultsFilter.allFindings()) },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Icon(Icons.AutoMirrored.Filled.ListAlt, contentDescription = null)
                        Spacer(Modifier.width(8.dp))
                        Text("All Results")
                    }
                }
                item { StatTiles(state, onOpenResults) }
                if (byType.isNotEmpty()) item { BreakdownByType(byType, onOpenResults) }
                item { FileHealth(state, onOpenResults) }
            }
        }
    }

    if (showResetConfirm) {
        AlertDialog(
            onDismissRequest = { showResetConfirm = false },
            title = { Text("Reset Dashboard?") },
            text = {
                // Disclose the FULL consequence, including the folder selection being
                // dropped (design guide §6) — the post-reset "choose a folder" screen
                // must never read as a crash.
                Text("This clears the current scan and the folder selection — you'll " +
                    "choose a folder again to rescan. Your files, and your saved " +
                    "Insights history, are not affected.")
            },
            confirmButton = {
                TextButton(onClick = { onReset(); showResetConfirm = false }) {
                    Text("Reset", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { showResetConfirm = false }) { Text("Cancel") }
            },
        )
    }
}

// MARK: - Threat gauge

@Composable
private fun ThreatGauge(level: ThreatLevel, state: ScanUiState, coverage: CoverageInfo) {
    Column(
        Modifier.fillMaxWidth().padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // Resolve theme-aware colors in composable context; the Canvas lambda only
        // consumes the values. The gauge also carries a computed description so the
        // arc's meaning isn't lost on TalkBack (WCAG 1.1.1; design guide §4).
        val levelColor = level.color
        val track = MaterialTheme.colorScheme.surfaceVariant
        // The fill arc sweeps in from empty to the verdict fraction — the post-scan
        // hero moment (iOS eases this in over 0.8s). Keyed on the target so it
        // re-animates whenever the verdict changes (e.g. after a rescan).
        val gaugeFill by animateFloatAsState(
            targetValue = level.gaugeValue,
            animationSpec = tween(durationMillis = 800, easing = FastOutSlowInEasing),
            label = "gaugeFill",
        )
        val gaugeDescription = if (state.hasScanned) {
            // The stopped caveat belongs in the gauge's own description too: it is the
            // one node a TalkBack user is guaranteed to land on when the verdict is read.
            val stopped = if (state.wasCancelled) " Scan was stopped; results are partial." else ""
            "Threat level: ${level.label}. ${pluralize(state.totalFindings, "finding")}.$stopped"
        } else {
            "Threat level: not scanned yet."
        }
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.size(180.dp).semantics { contentDescription = gaugeDescription },
        ) {
            Canvas(Modifier.fillMaxSize()) {
                // A 270° arc (like the iOS gauge): background track + a colored fill
                // proportional to the threat level, both rounded-capped.
                val stroke = 16.dp.toPx()
                val inset = stroke / 2
                val arcSize = Size(size.width - stroke, size.height - stroke)
                val topLeft = Offset(inset, inset)
                val startAngle = 135f
                val sweepMax = 270f
                drawArc(
                    color = track, startAngle = startAngle, sweepAngle = sweepMax,
                    useCenter = false, topLeft = topLeft, size = arcSize,
                    style = Stroke(width = stroke, cap = StrokeCap.Round),
                )
                if (level.gaugeValue > 0f && gaugeFill > 0f) {
                    drawArc(
                        brush = Brush.sweepGradient(
                            listOf(levelColor.copy(alpha = 0.6f), levelColor)
                        ),
                        startAngle = startAngle, sweepAngle = sweepMax * gaugeFill,
                        useCenter = false, topLeft = topLeft, size = arcSize,
                        style = Stroke(width = stroke, cap = StrokeCap.Round),
                    )
                }
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(level.icon, contentDescription = null, tint = levelColor,
                    modifier = Modifier.size(36.dp))
                Spacer(Modifier.height(4.dp))
                Text(level.label, style = MaterialTheme.typography.titleMedium,
                    color = levelColor, fontWeight = FontWeight.Bold)
                if (state.hasScanned) {
                    Text(pluralize(state.totalFindings, "finding"),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        if (state.hasScanned) {
            // THE post-scan moment: say what this verdict covers — the folder, how
            // many files, and any coverage narrowing — so a stale or narrowed
            // dashboard is never mistaken for a full, fresh one (audit E5/B5).
            Spacer(Modifier.height(4.dp))
            Text(
                "“${state.folderName}” · ${pluralize(state.documents.size, "file")}",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            coverage.caveat?.let {
                Text("Scanned with $it", style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            // The file count above is what the scan REACHED, not the folder's size, so a
            // stopped scan needs that said out loud — otherwise the gauge reads as a
            // verdict over the whole folder.
            if (state.wasCancelled) {
                Text(
                    "You stopped this scan — the files it never reached are unknown, not clean",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                )
            }
            if (state.accessErrors.isNotEmpty()) {
                Text(
                    "${pluralize(state.accessErrors.size, "file")} could not be read — results are partial",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                )
            }
        } else {
            Spacer(Modifier.height(8.dp))
            Text("Run a scan to see your security posture",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

// MARK: - Stat tiles

@Composable
private fun StatTiles(state: ScanUiState, onOpenResults: (ResultsFilter) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            // Files Scanned → Files view, all files.
            StatTile("${state.documents.size}", "Files Scanned", Icons.Default.Description,
                MaterialTheme.colorScheme.primary, Modifier.weight(1f)) {
                onOpenResults(ResultsFilter.files(FileHealthFilter.ALL))
            }
            // Total Findings → Findings view, unfiltered.
            StatTile("${state.totalFindings}", "Total Findings", Icons.Default.Warning,
                if (state.totalFindings > 0) Confidence.MEDIUM.color else BrandSuccess,
                Modifier.weight(1f)) {
                onOpenResults(ResultsFilter.allFindings())
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            // High Risk → Findings view filtered to HIGH.
            StatTile("${state.totalHigh}", "High Risk", Icons.Default.LocalFireDepartment,
                if (state.totalHigh > 0) Confidence.HIGH.color else BrandSuccess,
                Modifier.weight(1f)) {
                onOpenResults(ResultsFilter.findingsOfConfidence(Confidence.HIGH))
            }
            // Clean Files → Files view filtered to clean-only.
            StatTile("${state.cleanFiles}", "Clean Files", Icons.Default.VerifiedUser,
                BrandSuccess, Modifier.weight(1f)) {
                onOpenResults(ResultsFilter.files(FileHealthFilter.CLEAN_ONLY))
            }
        }
    }
}

@Composable
private fun StatTile(
    value: String, label: String, icon: ImageVector, color: Color,
    modifier: Modifier = Modifier, onClick: () -> Unit,
) {
    Card(
        onClick = onClick,
        modifier = modifier,
    ) {
        Box(Modifier.fillMaxWidth()) {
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
            // A faint corner chevron signals the tile drills into filtered results
            // (iOS StatTile draws chevron.right when drillable) — otherwise the tiles
            // read as static summary numbers rather than navigation entry points.
            // Decorative: the Card's own click already carries the semantics.
            Icon(
                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f),
                modifier = Modifier.align(Alignment.TopEnd).padding(8.dp).size(16.dp),
            )
        }
    }
}

// MARK: - Findings by type

@Composable
private fun BreakdownByType(byType: List<Pair<String, Int>>, onOpenResults: (ResultsFilter) -> Unit) {
    val maxCount = byType.firstOrNull()?.second ?: 1
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Findings by Type", style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.padding(horizontal = 4.dp))
        Card {
            Column {
                byType.take(8).forEachIndexed { i, (type, count) ->
                    Row(
                        // Tapping a type opens All Results filtered to that type
                        // (e.g. tap "Credit Card" → only Credit Card findings).
                        Modifier.fillMaxWidth()
                            .clickableNoRipple { onOpenResults(ResultsFilter.findingsOfType(type)) }
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(iconFor(type), contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(22.dp))
                        Spacer(Modifier.width(12.dp))
                        Text(ValidatorLabels.singular(type),
                            style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f),
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text("$count", style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Bold,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Spacer(Modifier.width(10.dp))
                        // Proportional bar, longest = full width.
                        Box(
                            Modifier
                                .width((40 * count / maxCount.coerceAtLeast(1)).dp.coerceAtLeast(4.dp))
                                .height(6.dp)
                                .clip(RoundedCornerShape(3.dp))
                                .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.7f))
                        )
                    }
                    if (i < byType.take(8).size - 1) {
                        HorizontalDivider(Modifier.padding(start = 46.dp))
                    }
                }
            }
        }
    }
}

// MARK: - File health

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun FileHealth(state: ScanUiState, onOpenResults: (ResultsFilter) -> Unit) {
    val clean = state.cleanFiles
    val high = state.filesWithHigh
    val otherFindings = state.filesWithFindingsNoHigh
    val skipped = state.skipped
    // Files whose contents are UNKNOWN: opened but not fully read, or never reached at
    // all (a stopped scan). Carved out of the green segment, where they used to sit
    // because `cleanFiles` was inferred by subtraction. Files that were partly read but
    // still produced findings are excluded — they are already in the findings tiers, and
    // counting them twice would break the bar's partition.
    val notExamined = state.filesNotExaminedWithoutFindings + state.filesWithNoResult
    // Theme colors resolved in composable scope for the Canvas-free segments.
    val highColor = Confidence.HIGH.fillColor
    val findingsColor = Confidence.MEDIUM.fillColor
    val cleanColor = BrandSuccessFill
    // Distinct from findingsColor (also amber) so the two tiers are tellable apart, and
    // deliberately not green: "we don't know" must not read as a pass.
    val unknownColor = MaterialTheme.colorScheme.tertiary
    val skippedColor = MaterialTheme.colorScheme.outline
    val openHigh = { onOpenResults(ResultsFilter.files(FileHealthFilter.HIGH_RISK)) }
    val openClean = { onOpenResults(ResultsFilter.files(FileHealthFilter.CLEAN_ONLY)) }
    val openWithFindings = { onOpenResults(ResultsFilter.files(FileHealthFilter.WITH_FINDINGS)) }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("File Health", style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.padding(horizontal = 4.dp))
        Card {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                // Proportional stacked capsule — DECORATIVE only. Thin segments can't
                // meet the 48dp touch minimum and would be unlabeled TalkBack stops
                // (audit C2); interaction lives on the legend rows below, which
                // describe the same data. High-risk gets its own RED segment so the most
                // alarming category keeps its emphasis rather than folding into the
                // generic "with findings" bucket (iOS parity), and files whose contents
                // are unknown get their own segment rather than being counted green.
                val highPart = if (high > 0) "$high high-risk, " else ""
                val unknownPart = if (notExamined > 0) "$notExamined not fully examined, " else ""
                val barDescription = "File health: $highPart$otherFindings with other " +
                    "findings, ${unknownPart}$clean clean, $skipped skipped."
                // A 2dp gap between segments, so the boundary does not depend on telling
                // two colors apart.
                Row(
                    Modifier.fillMaxWidth().height(14.dp).clip(CircleShapeCapsule())
                        .semantics { contentDescription = barDescription },
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    if (high > 0) Box(Modifier.weight(high.toFloat()).fillMaxHeight()
                        .background(highColor))
                    if (otherFindings > 0) Box(Modifier.weight(otherFindings.toFloat()).fillMaxHeight()
                        .background(findingsColor))
                    if (notExamined > 0) Box(Modifier.weight(notExamined.toFloat()).fillMaxHeight()
                        .background(unknownColor))
                    if (clean > 0) Box(Modifier.weight(clean.toFloat()).fillMaxHeight()
                        .background(cleanColor))
                    if (skipped > 0) Box(Modifier.weight(skipped.toFloat()).fillMaxHeight()
                        .background(skippedColor))
                    // Guard: if everything is zero, show a neutral track.
                    if (high == 0 && otherFindings == 0 && notExamined == 0 && clean == 0 && skipped == 0) {
                        Box(Modifier.weight(1f).fillMaxHeight().background(MaterialTheme.colorScheme.outlineVariant))
                    }
                }
                FlowRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    // Red high-risk legend first (worst-first), only when present.
                    if (high > 0) {
                        LegendDot(highColor, "$high high-risk",
                            onClickLabel = "Show high-risk files", onClick = openHigh)
                    }
                    LegendDot(findingsColor, "$otherFindings with findings",
                        onClickLabel = "Show files with findings", onClick = openWithFindings)
                    // No deep-link: there is no "not examined" filter, and inventing one
                    // that silently returned the wrong set would be worse than none.
                    if (notExamined > 0) LegendDot(unknownColor, "$notExamined not fully examined")
                    LegendDot(cleanColor, "$clean clean",
                        onClickLabel = "Show clean files", onClick = openClean)
                    // Skipped isn't a "result"; it has its own screen, so no deep-link.
                    LegendDot(skippedColor, "$skipped skipped")
                }
            }
        }
    }
}

@Composable
private fun LegendDot(
    color: Color,
    label: String,
    onClickLabel: String? = null,
    onClick: (() -> Unit)? = null,
) {
    // Interactive legends get a ≥48dp target (minimumInteractiveComponentSize),
    // ripple, and an action label so TalkBack reads "label, <onClickLabel>, button".
    val base = if (onClick != null) {
        Modifier
            .minimumInteractiveComponentSize()
            .clickable(onClickLabel = onClickLabel, onClick = onClick)
    } else Modifier
    Row(base, verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(8.dp).clip(androidx.compose.foundation.shape.CircleShape).background(color))
        Spacer(Modifier.width(4.dp))
        Text(label, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** A capsule (fully-rounded) shape for the health bar. */
private fun CircleShapeCapsule() = RoundedCornerShape(percent = 50)

// MARK: - helpers

/** Findings across the whole scan grouped by type, most-common first (matches iOS). */
private fun findingsByType(state: ScanUiState): List<Pair<String, Int>> {
    val counts = HashMap<String, Int>()
    for (file in state.visibleFindingsByPath.values) {
        for (f in file.findings) counts[f.type] = (counts[f.type] ?: 0) + 1
    }
    return counts.entries.sortedByDescending { it.value }.map { it.key to it.value }
}

// MARK: - Threat level

/** Overall risk level for the current scan; drives the gauge. Mirrors iOS ThreatLevel. */
enum class ThreatLevel(val label: String, val gaugeValue: Float) {
    NOT_SCANNED("Not Scanned", 0f),
    CLEAN("All Clear", 0.15f),
    LOW("Low Risk", 0.35f),
    // "Medium Risk" (not "Attention") keeps the plain-language ladder parallel:
    // All Clear / Low Risk / Medium Risk / High Risk (iOS ThreatLevel parity). Drives
    // both the Dashboard gauge center label and the Home risk-card verdict.
    WARNING("Medium Risk", 0.65f),
    CRITICAL("High Risk", 1.0f);

    /** Theme-aware level color (composable: status colors adapt to light/dark). */
    val color: Color
        @Composable get() = when (this) {
            NOT_SCANNED -> MaterialTheme.colorScheme.outline
            CLEAN -> BrandSuccess
            LOW -> MaterialTheme.colorScheme.primary // "low risk" accent, distinct from clean green
            WARNING -> Confidence.MEDIUM.color       // orange
            CRITICAL -> Confidence.HIGH.color        // red
        }

    val icon: ImageVector
        get() = when (this) {
            NOT_SCANNED -> Icons.Default.GppMaybe
            CLEAN -> Icons.Default.VerifiedUser
            LOW -> Icons.Default.Security
            WARNING -> Icons.Default.GppMaybe
            CRITICAL -> Icons.Default.GppBad
        }

    companion object {
        /**
         * The level for the live scan session.
         *
         * A scan the user STOPPED can never earn [CLEAN]. Findings it did produce are
         * real, so those levels stand unchanged — but zero findings from a scan that
         * never reached most of the files means *unknown*, not clean, so the all-clear
         * is downgraded to [NOT_SCANNED] (the conservative direction: a false unknown
         * costs a rescan, a false all-clear costs the user their data). The gauge's
         * caveat line says why in words.
         *
         * Deliberately handled here and not as a new enum case: the count-only
         * [from] overload also serves persisted records (Home landing, widget), which
         * have no notion of cancellation because a cancelled scan is never recorded.
         */
        fun of(state: ScanUiState): ThreatLevel {
            val level = from(hasScanned = state.hasScanned, high = state.totalHigh,
                medium = state.totalMedium, low = state.totalLow)
            return if (level == CLEAN && state.wasCancelled) NOT_SCANNED else level
        }

        /**
         * Derive the level from raw H/M/L counts (e.g. a persisted [ScanRecord] on the
         * Home landing). Mirrors iOS `ThreatLevel.from(hasScanned:high:medium:low:)`:
         * any high → critical, else any medium → attention, else any low → low, else
         * clean; [hasScanned] false → not-scanned regardless of counts.
         */
        fun from(hasScanned: Boolean, high: Int, medium: Int, low: Int): ThreatLevel = when {
            !hasScanned -> NOT_SCANNED
            high > 0 -> CRITICAL
            medium > 0 -> WARNING
            low > 0 -> LOW
            else -> CLEAN
        }
    }
}
