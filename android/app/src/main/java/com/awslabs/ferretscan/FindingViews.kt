// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.*
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/** Small colored pill showing a confidence band, mirroring iOS ConfidenceBadge. */
@Composable
fun ConfidenceBadge(confidence: Confidence) {
    // Band label only — the internal numeric score is never surfaced (SPEC §2.4).
    val text = confidence.label
    Box(
        Modifier
            .clip(RoundedCornerShape(50))
            .background(confidence.color.copy(alpha = 0.15f))
            .padding(horizontal = 8.dp, vertical = 3.dp)
    ) {
        Text(text, color = confidence.color, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold)
    }
}

/** A count chip like "3 High" used in summaries. */
@Composable
fun CountChip(count: Int, confidence: Confidence) {
    if (count <= 0) return
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(end = 10.dp)) {
        Box(Modifier.size(8.dp).clip(CircleShape).background(confidence.color))
        Spacer(Modifier.width(4.dp))
        Text("$count ${confidence.label}", style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** The trailing count pill on a file row, colored by the strongest band. */
@Composable
fun CountBadge(count: Int, confidence: Confidence) {
    Box(
        Modifier
            .padding(end = 4.dp)
            .clip(RoundedCornerShape(50))
            .background(confidence.color.copy(alpha = 0.15f))
            .padding(horizontal = 8.dp, vertical = 3.dp)
    ) {
        Text("$count", color = confidence.color, fontWeight = FontWeight.Bold,
            style = MaterialTheme.typography.labelMedium)
    }
}

/**
 * Detail screen: everything detected in one file, grouped by confidence. Mirrors
 * the iOS FileFindingsView, including the reveal toggle that fetches raw values
 * on demand and refreshes in place.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FileFindingsScreen(
    file: FileFindings,
    isRevealing: Boolean,
    clipboardClearSeconds: Int,
    // The active report level, so a zero-findings file cannot claim more than the scan
    // actually looked at. This screen is the most specific and most trusted surface: at
    // HIGH_ONLY it would otherwise show a green check and "No sensitive data detected in
    // this file." for a file whose ten medium-confidence SSNs were filtered out one layer
    // up in visibleFindingsByPath.
    sensitivity: FindingSensitivity,
    onReveal: () -> Unit,
    onHide: () -> Unit,
    onBack: () -> Unit,
    focusFindingId: String? = null,
    // On-device AI second opinion (SPEC §2.13). [aiAvailable] gates the affordance;
    // [aiVerdicts]/[aiUnchecked] are keyed by Finding.qualifiedId (file-qualified —
    // the unqualified id collides across files); [verifyingAi] shows the
    // per-file spinner. Callbacks: check the given revealed findings, or undo one.
    aiAvailable: Boolean = false,
    aiVerdicts: Map<String, AIVerdict> = emptyMap(),
    aiUnchecked: Set<String> = emptySet(),
    verifyingAi: Boolean = false,
    onVerifyAi: (Set<String>) -> Unit = {},
    onUndoAiVerdict: (String) -> Unit = {},
    // Where the file is, and what can be drawn of it (FindingPreview). The picture is
    // drawn only while this screen's values are revealed. Null draws nothing.
    source: RowSource? = null,
) {
    var reveal by remember { mutableStateOf(false) }
    val hasRawValues = file.findings.any { it.matchText.isNotEmpty() }

    // When arriving with a focus target (tapped a finding in All Results), land on
    // that exact finding: expand it and scroll it into view (iOS FindingFocus). The
    // index within file.findings; -1 if the target isn't in this file.
    val focusIndex = remember(file.findings, focusFindingId) {
        if (focusFindingId == null) -1 else file.findings.indexOfFirst { it.id == focusFindingId }
    }
    val listState = rememberLazyListState()

    // Drop revealed raw values from memory as soon as the screen is left, so a
    // revealed secret is never retained longer than it is shown.
    DisposableEffect(Unit) {
        onDispose { onHide() }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(file.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    if (file.findings.isNotEmpty()) {
                        // The most sensitive state in the app must be legible to
                        // TalkBack (audit C5): state-dependent action name + an
                        // explicit shown/masked stateDescription on the toggle.
                        val showing = reveal && hasRawValues
                        IconButton(
                            onClick = {
                                reveal = !reveal
                                if (reveal && !hasRawValues) onReveal()
                                else if (!reveal) onHide()
                            },
                            // Disabled while the reveal re-scan is in flight so a
                            // second tap can't queue a duplicate fetch.
                            enabled = !(isRevealing && !hasRawValues),
                            modifier = Modifier.semantics {
                                stateDescription = if (showing) "Values shown" else "Values masked"
                            },
                        ) {
                            if (isRevealing && !hasRawValues) {
                                // Show progress while raw values are being fetched.
                                CircularProgressIndicator(
                                    modifier = Modifier.size(24.dp),
                                    strokeWidth = 2.dp,
                                )
                            } else {
                                Icon(
                                    if (reveal) Icons.Default.Visibility else Icons.Default.VisibilityOff,
                                    contentDescription =
                                        if (showing) "Hide actual values" else "Reveal actual values",
                                )
                            }
                        }
                    }
                },
            )
        },
    ) { padding ->
        // Scroll the focused finding into view once it exists in the list. Deferred to
        // a LaunchedEffect so the list has composed; keyed on the target + list size so
        // it fires after the findings are present (e.g. arriving mid-reveal-rescan).
        if (focusIndex >= 0) {
            LaunchedEffect(focusIndex, file.findings.size) {
                // Header items before the findings block (reveal banner is absent at
                // arrival since reveal starts false): error notice, incomplete notice,
                // then the count header.
                val headerOffset = (if (source != null) 1 else 0) +
                    (if (file.error.isNotEmpty()) 1 else 0) +
                    (if (file.incomplete) 1 else 0) + 1
                listState.animateScrollToItem((headerOffset + focusIndex).coerceAtLeast(0))
            }
        }
        LazyColumn(state = listState, modifier = Modifier.padding(padding).fillMaxSize()) {
            // While raw values are on screen, an unmistakable screen-level banner —
            // the shoulder-surfable moment must be obvious, and the app's automatic
            // re-masking is worth surfacing as a trust affordance (design guide §5;
            // audit E4). The passive footer alone was too easy to miss.
            if (reveal && hasRawValues) {
                item {
                    Surface(color = MaterialTheme.colorScheme.errorContainer, modifier = Modifier.fillMaxWidth()) {
                        Row(
                            Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(Icons.Default.Visibility, contentDescription = null,
                                tint = MaterialTheme.colorScheme.onErrorContainer, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(10.dp))
                            Text(
                                "Raw values visible — automatically re-masked when you leave.",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onErrorContainer,
                            )
                        }
                    }
                }
            }
            // AI second opinion: only offered once raw values are on screen (the model
            // never sees masked values), and only where the device supports it. Judges
            // just the revealed findings; advisory + raise-only.
            if (aiAvailable && reveal && hasRawValues) {
                item {
                    val revealed = file.findings.filter { it.matchText.isNotEmpty() }
                    // Two sets, deliberately. The overlay maps are keyed by
                    // qualifiedId, because they span files; the SELECTION handed to
                    // onVerifyAi stays unqualified, because the ViewModel already
                    // scopes it to this one path.
                    val revealedIds = revealed.map { it.id }.toSet()
                    val revealedKeys = revealed.map { it.qualifiedId(file.path) }.toSet()
                    val checked = revealedKeys.count { aiVerdicts.containsKey(it) }
                    AiSecondOpinionBanner(
                        verifying = verifyingAi,
                        checked = checked,
                        total = revealedKeys.size,
                        hasUnchecked = revealedKeys.any { it in aiUnchecked },
                        onVerify = { onVerifyAi(revealedIds) },
                    )
                }
            }
            // Where the file is, then the file itself while revealed: what a user needs to
            // find it again and to see what the masked values are part of.
            if (source != null) {
                item(key = "source") { RowSourceHeader(source, revealed = reveal && hasRawValues) }
            }
            if (file.error.isNotEmpty()) {
                item { Notice(file.error, Icons.Default.Warning, Confidence.MEDIUM.color) }
            }
            if (file.notFullyExamined && file.error.isEmpty()) {
                // Say WHY, in the user's words. This used to render the engine's prose line
                // verbatim, which is measured to be:
                //
                //   cannot parse: /data/…/no_backup/scan-import/<uuid>/payroll.docx: Text
                //   Extractor: no text extracted from .docx: no document body part was
                //   found in the archive, so document content was NOT scanned
                //
                // — an absolute path inside the app's own cache plus engine vocabulary, on
                // the screen the user trusts most. coverageExplanation prefers the
                // structured cause mapped to a sentence and keeps the prose line only as a
                // fallback for the partial scans the engine states no cause for.
                //
                // The headline is cause-aware too: "no body text (metadata still scanned)"
                // means the file's details WERE checked and may have produced the findings
                // listed just above, so the generic caveat would contradict them.
                item {
                    Notice(
                        buildString {
                            append(file.coverageHeadline)
                            file.coverageExplanation?.let { append(' ').append(it) }
                        },
                        Icons.Default.Schedule,
                        Confidence.MEDIUM.color,
                    )
                }
            }
            // Two independent halves of a clean claim, and it needs BOTH. Coverage:
            // isVerifiedClean, because a file the engine could not read comes back with 0
            // findings and an EMPTY error, so without it the amber caveat and a green check
            // were drawn together and a user reads the green seal. Depth:
            // perFileCleanHeadline, because at a narrowed level "No sensitive data detected"
            // asserts something the scan never checked.
            if (file.isVerifiedClean) {
                item { Notice(sensitivity.perFileCleanHeadline,
                    Icons.Default.CheckCircle, BrandSuccess) }
            } else {
                item {
                    Text(
                        pluralize(file.findingCount, "finding"),
                        style = MaterialTheme.typography.titleSmall,
                        modifier = Modifier.padding(16.dp),
                    )
                }
                // Key on the finding's own id. It now folds in `ordinal` (assigned
                // from the engine's deterministic order in Bridge.decode), so even
                // same-shape findings — e.g. one AWS key matched twice on a line, or
                // several SSNs on one line that all mask alike — get distinct keys and
                // don't collide (a duplicate LazyColumn key throws). The ordinal is
                // stable across a reveal re-scan, so rows update in place.
                items(file.findings, key = { it.id }) { finding ->
                    FindingRow(
                        finding, reveal && hasRawValues, clipboardClearSeconds,
                        startExpanded = focusFindingId != null && finding.id == focusFindingId,
                        aiVerdict = aiVerdicts[finding.qualifiedId(file.path)],
                        aiUnchecked = finding.qualifiedId(file.path) in aiUnchecked,
                        onUndoAiVerdict = { onUndoAiVerdict(finding.qualifiedId(file.path)) },
                    )
                    HorizontalDivider()
                }
                item {
                    Text(
                        if (reveal) "Showing actual matched values — handle with care."
                        else "Values are masked. Tap the eye icon to reveal the actual matched text.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        // Announce the masked↔revealed transition to screen readers
                        // (WCAG 4.1.3) — the state change is otherwise silent.
                        modifier = Modifier.padding(16.dp)
                            .semantics { liveRegion = LiveRegionMode.Polite },
                    )
                }
            }
        }
    }
}

/**
 * Shown when the user taps a document before running the content scan. Mirrors the
 * iOS NotYetScannedView: explains the file hasn't been scanned and offers a "Scan
 * now" button that kicks off the content scan (after which this file's findings
 * appear and the screen swaps to [FileFindingsScreen]).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NotYetScannedScreen(
    name: String,
    fileCount: Int,
    isScanning: Boolean,
    onScan: () -> Unit,
    onBack: () -> Unit,
) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier.padding(padding).fillMaxSize().padding(32.dp),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Icon(Icons.Default.Search, contentDescription = null,
                tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(52.dp))
            Spacer(Modifier.height(16.dp))
            Text("“$name” hasn't been scanned yet",
                style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(8.dp))
            Text(
                // Copy matches scope (design guide §6): the button scans the WHOLE
                // folder, not just this file — say so before the user commits.
                "Scanning checks the whole folder at once — this file's results will " +
                    "open here when it finishes.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.height(20.dp))
            Button(onClick = onScan, enabled = !isScanning) {
                if (isScanning) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(18.dp),
                        strokeWidth = 2.dp,
                        color = MaterialTheme.colorScheme.onPrimary,
                    )
                    Spacer(Modifier.width(8.dp))
                    Text("Scanning…")
                } else {
                    Icon(Icons.Default.Search, contentDescription = null)
                    Spacer(Modifier.width(8.dp))
                    Text("Scan all ${pluralize(fileCount, "file")}")
                }
            }
        }
    }
}

@Composable
private fun Notice(text: String, icon: androidx.compose.ui.graphics.vector.ImageVector, tint: Color) {
    Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, tint = tint)
        Spacer(Modifier.width(10.dp))
        Text(text, color = tint, style = MaterialTheme.typography.bodyMedium)
    }
}

/** One expandable finding row, mirroring iOS FindingRow / DisclosureGroup. */
@Composable
fun FindingRow(
    finding: Finding,
    reveal: Boolean,
    clipboardClearSeconds: Int,
    startExpanded: Boolean = false,
    // On-device AI second opinion (SPEC §2.13): the verdict for this finding (if the
    // model judged it), whether it was sent but unchecked, and an Undo. The finding's
    // displayed [Confidence] already reflects any raise-only up-rank (baked in by the
    // ViewModel); this just shows the reason + engine-band transparency + Undo.
    aiVerdict: AIVerdict? = null,
    aiUnchecked: Boolean = false,
    onUndoAiVerdict: () -> Unit = {},
) {
    // Keyed on the finding id so the focused row opens once and other rows are
    // unaffected; a re-focus of a different finding re-seeds correctly.
    var expanded by remember(finding.id) { mutableStateOf(startExpanded) }

    // A revealed value is shown inline in the collapsed row too, so the top-bar
    // Reveal toggle has an immediate, visible per-row effect without expanding
    // (iOS FindingRow shows the value in its collapsed label). Masked-by-default is
    // preserved: raw only when reveal is on AND matchText exists.
    val revealed = reveal && finding.matchText.isNotEmpty()
    // Chevron rotates 0°→180° on expand, giving sighted users the disclosure hint
    // iOS gets for free from DisclosureGroup.
    val chevronRotation by animateFloatAsState(
        targetValue = if (expanded) 180f else 0f, label = "findingChevron",
    )

    val stripeColor = finding.confidence.color
    val stripeFill = finding.confidence.fillColor
    Column(
        Modifier
            .fillMaxWidth()
            // TalkBack must know this row expands and its current state (WCAG 4.1.2;
            // design guide §4): announce Expanded/Collapsed + a matching action label.
            .clickable(
                onClickLabel = if (expanded) "Collapse details" else "Show details",
            ) { expanded = !expanded }
            .semantics { stateDescription = if (expanded) "Expanded" else "Collapsed" }
            // Smoothly grow/shrink as the detail block appears (iOS animates the
            // DisclosureGroup) instead of popping.
            .animateContentSize()
            // A stripe in the band's color down the leading edge, so a long list can be
            // scanned for red by eye. Decorative: the badge carries the band in words.
            .drawBehind {
                drawRect(stripeFill, size = androidx.compose.ui.geometry.Size(4.dp.toPx(), size.height))
            }
            .padding(16.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier.size(36.dp).clip(CircleShape).background(stripeColor.copy(alpha = 0.16f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(iconFor(finding.type), contentDescription = null, tint = stripeColor,
                    modifier = Modifier.size(20.dp))
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(finding.typeTitle, style = MaterialTheme.typography.bodyLarge)
                // The value line: revealed → raw (onSurface), else masked shape
                // (onSurfaceVariant). Monospaced + single-line + middle-ellipsized so
                // long values don't reflow the row (mirrors iOS truncationMode(.middle)).
                Text(
                    if (revealed) finding.matchText else finding.masked,
                    style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                    color = if (revealed) MaterialTheme.colorScheme.onSurface
                    else MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text("Line ${finding.line}", style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            // Band only — the internal numeric score is intentionally not surfaced
            // to users (SPEC §2.4).
            ConfidenceBadge(finding.confidence)
            Spacer(Modifier.width(4.dp))
            Icon(
                Icons.Default.KeyboardArrowDown, contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(20.dp).graphicsLayer { rotationZ = chevronRotation },
            )
        }

        if (expanded) {
            Spacer(Modifier.height(10.dp))
            CopyableValue(
                label = if (revealed) "Value" else "Masked",
                value = if (revealed) finding.matchText else finding.masked,
                isRaw = revealed,
                clipboardClearSeconds = clipboardClearSeconds,
            )
            LabeledValue("Location", "Line ${finding.line}")
            if (finding.verdictLabel.isNotEmpty()) LabeledValue("Assessment", finding.verdictLabel)
            if (finding.rationale.isNotEmpty()) {
                Spacer(Modifier.height(6.dp))
                Text("Why this was flagged", style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(finding.rationale, style = MaterialTheme.typography.bodySmall)
            }
            // On-device AI second opinion (if the model judged this finding).
            if (aiVerdict != null) {
                Spacer(Modifier.height(8.dp))
                AiVerdictCard(aiVerdict, onUndo = onUndoAiVerdict)
            } else if (aiUnchecked) {
                Spacer(Modifier.height(8.dp))
                Text("Not checked by AI — the model didn’t return an opinion.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

/**
 * The on-device AI second opinion for one finding: the model's assessment + reason,
 * with the engine's original band always shown alongside ("Engine: … — always kept")
 * so an AI adjustment is transparent, and an Undo. Advisory + raise-only.
 */
@Composable
private fun AiVerdictCard(verdict: AIVerdict, onUndo: () -> Unit) {
    val accent = when (verdict.assessment) {
        AIAssessment.HIGH_RISK -> Confidence.HIGH.color
        AIAssessment.LIKELY_TEST -> Confidence.MEDIUM.color
        else -> MaterialTheme.colorScheme.primary
    }
    Surface(
        color = accent.copy(alpha = 0.08f),
        shape = RoundedCornerShape(10.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(Modifier.padding(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.AutoAwesome, contentDescription = null, tint = accent,
                    modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text("AI: ${verdict.assessment.label}", style = MaterialTheme.typography.labelMedium,
                    color = accent, fontWeight = FontWeight.Bold)
                Spacer(Modifier.weight(1f))
                if (verdict.didAdjust) {
                    TextButton(onClick = onUndo, contentPadding = PaddingValues(horizontal = 8.dp)) {
                        Text("Undo", style = MaterialTheme.typography.labelMedium)
                    }
                }
            }
            if (verdict.reason.isNotBlank()) {
                Text(verdict.reason, style = MaterialTheme.typography.bodySmall)
            }
            // Always show the engine's original band — an AI up-rank never hides it.
            Text(
                if (verdict.didUpRank)
                    "Engine: ${verdict.engineConfidence.label} → AI raised to ${verdict.suggestedConfidence.label} · engine value always kept"
                else "Engine: ${verdict.engineConfidence.label} — always kept",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/**
 * The per-file "double-check with AI" banner: a Check button (or spinner while
 * verifying), a "checked N of M" tally, and a retry hint when some came back
 * unchecked. Only shown where AI is available and raw values are on screen.
 */
/** Shared by the folder + photo findings screens. */
@Composable
fun AiSecondOpinionBanner(
    verifying: Boolean,
    checked: Int,
    total: Int,
    hasUnchecked: Boolean,
    onVerify: () -> Unit,
) {
    Surface(
        color = MaterialTheme.colorScheme.primary.copy(alpha = 0.06f),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Default.AutoAwesome, contentDescription = null,
                tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text("On-device AI second opinion", style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Bold)
                Text(
                    when {
                        verifying -> "Checking…"
                        checked == 0 -> "Double-check the revealed values on this device."
                        checked < total -> "Checked $checked of $total. ${if (hasUnchecked) "Some weren’t checked — try again." else ""}"
                        else -> "Checked all $total revealed."
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (verifying) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            } else {
                TextButton(onClick = onVerify) {
                    Text(if (checked == 0) "Check" else "Re-check")
                }
            }
        }
    }
}

/**
 * The value row with long-press-to-copy (mirrors iOS). Copies the RAW value only
 * when it's currently revealed ("Copy value"), else the masked shape ("Copy masked
 * value") — the raw value is never copyable without an explicit Reveal
 * (masked-by-default, design guide §5). Copies route through [SecureClipboard],
 * which flags a raw copy sensitive and auto-clears it after [clipboardClearSeconds].
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun CopyableValue(label: String, value: String, isRaw: Boolean, clipboardClearSeconds: Int) {
    var menuOpen by remember { mutableStateOf(false) }
    val context = LocalContext.current
    Box {
        Row(
            Modifier.fillMaxWidth()
                .combinedClickable(
                    onClickLabel = null,
                    onLongClickLabel = if (isRaw) "Copy value" else "Copy masked value",
                    onLongClick = { menuOpen = true },
                    onClick = {},
                )
                .padding(vertical = 3.dp),
        ) {
            Text(label, style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.width(90.dp))
            Text(
                value,
                style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                modifier = Modifier.weight(1f),
            )
        }
        DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
            DropdownMenuItem(
                text = { Text(if (isRaw) "Copy value" else "Copy masked value") },
                leadingIcon = { Icon(Icons.Default.ContentCopy, contentDescription = null) },
                onClick = {
                    SecureClipboard.copy(context, value, isSensitive = isRaw, clearAfterSeconds = clipboardClearSeconds)
                    menuOpen = false
                },
            )
        }
    }
}

@Composable
private fun LabeledValue(label: String, value: String, mono: Boolean = false) {
    Row(Modifier.fillMaxWidth().padding(vertical = 3.dp)) {
        Text(label, style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.width(90.dp))
        Text(
            value,
            style = if (mono) MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace)
            else MaterialTheme.typography.bodyMedium,
            modifier = Modifier.weight(1f),
        )
    }
}

/**
 * Material icon chosen from the finding type (parallels the iOS SF Symbols per
 * validator). Covers both finding-result type keys and the detector ids shown in
 * Settings, so the detector list reads at a glance instead of a wall of shields.
 * Unknown types fall back to a shield.
 */
fun iconFor(type: String): ImageVector = when (type) {
    "SSN", "PASSPORT", "PERSON_NAME" -> Icons.Default.Badge
    "CREDIT_CARD", "VISA", "MASTERCARD", "AMERICAN_EXPRESS",
    "DISCOVER", "JCB", "DINERS_CLUB", "UNKNOWN_CARD" -> Icons.Default.CreditCard
    "EMAIL" -> Icons.Default.Email
    "PHONE" -> Icons.Default.Phone
    "IP_ADDRESS" -> Icons.Default.Lan
    "SECRETS" -> Icons.Default.Key
    "CLOUD_RESOURCES" -> Icons.Default.Cloud
    "SOCIAL_MEDIA" -> Icons.Default.AlternateEmail
    "INTELLECTUAL_PROPERTY" -> Icons.Default.Copyright
    "VIN" -> Icons.Default.DirectionsCar
    "BUSINESS" -> Icons.Default.Business
    "METADATA" -> Icons.Default.Info
    // Newer engine validators (see FindingTypeNames on iOS): give each a distinct glyph.
    "US_BANK_ACCOUNT", "ABA_ROUTING", "IBAN", "SWIFT_BIC", "BANK_ACCOUNT" -> Icons.Default.AccountBalance
    "DATE_OF_BIRTH" -> Icons.Default.Cake
    "DRIVERS_LICENSE" -> Icons.Default.DirectionsCar
    "INSURANCE_MEMBER_ID", "MRN", "MEDICARE_MBI", "NPI", "DEA_NUMBER", "MEDICAL_ID" ->
        Icons.Default.LocalHospital
    "OTP_SECRET", "OTPAUTH_URI", "RECOVERY_CODES", "OTP" -> Icons.Default.Pin
    "US_STREET_ADDRESS", "PO_BOX", "US_RURAL_ROUTE", "US_MILITARY_ADDRESS", "PHYSICAL_ADDRESS" ->
        Icons.Default.Home
    else -> Icons.Default.Shield
}
