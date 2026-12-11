// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The photo/OCR scan screen — the Android counterpart of iOS `PhotoScanView`. Pick
 * images, OCR them on-device (ML Kit), scan the extracted text with the engine, and
 * show per-photo findings with an on-demand Reveal. Photos never leave the device;
 * revealed raw values are held in memory only and re-masked when the screen is left
 * or the app is backgrounded.
 *
 * State (scan results, per-photo reveal) is held here in a [PhotoScanState] and does
 * not survive process death — a photo scan is an in-session activity, and its
 * summary is persisted to Insights via [onScanRecorded]. The engine + hide-low
 * settings come in as [checks] / [sensitivity]; the all-detectors-disabled
 * guard is enforced before a scan can run.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PhotoScanScreen(
    checks: List<String>,
    sensitivity: FindingSensitivity,
    clipboardClearSeconds: Int,
    allDetectorsDisabled: Boolean,
    // Whether the on-device AI second opinion is turned on (capability is checked
    // per-device inside the screen). Gates the photo AI affordance.
    aiSecondOpinionEnabled: Boolean,
    // Record a completed photo scan (findings keyed by photo:<hash> identity) into
    // Insights, so it appears in history/Home exactly like a folder scan.
    onScanRecorded: (findingsByPath: Map<String, FileFindings>, scanned: Int, refs: Map<String, PhotoRef>) -> Unit,
    /** Called when a photo scan BEGINS, so a history reset during it can be honoured. */
    onScanStarted: () -> Unit = {},
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val scanner = remember { PhotoScanner(context) }
    var state by remember { mutableStateOf(PhotoScanState()) }
    // Held so the Cancel affordance (and the system Back gesture) can stop a multi-minute
    // OCR pass. Without it the only way out was navigating away, which cancels the whole
    // composition scope and destroyed every finding already produced.
    var scanJob by remember { mutableStateOf<Job?>(null) }
    // Foreground flag, readable from the reveal coroutine: a reveal that lands AFTER
    // the app backgrounds must DROP its raw values instead of writing them back into
    // state (which would defeat the ON_STOP re-mask and render raw text on return).
    // Mirrors iOS PhotoOCRScanner's `guard sceneActive` after a reveal re-scan.
    val foreground = remember { mutableStateOf(true) }
    // On-device AI availability (setting on AND device capable), resolved off-thread.
    var aiAvailable by remember { mutableStateOf(false) }
    LaunchedEffect(aiSecondOpinionEnabled) {
        aiAvailable = aiSecondOpinionEnabled &&
            withContext(kotlinx.coroutines.Dispatchers.IO) { AIVerifier.capability(context).isAvailable }
    }

    // Re-mask, wipe the OCR cache, AND drop the in-memory OCR text when the app
    // leaves the foreground (ON_STOP) or the screen is disposed — so no revealed
    // value or extracted plaintext lingers while suspended (the documented
    // "wiped on background" contract; iOS wipes on didEnterBackground + memoryWarning).
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val obs = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_STOP -> {
                    foreground.value = false
                    scanner.clearCache()          // drop cached OCR plaintext (bounded map)
                    state = state.maskAll()        // drop all revealed raw values
                }
                Lifecycle.Event.ON_START -> foreground.value = true
                else -> {}
            }
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(obs)
            scanner.clearCache()
        }
    }

    val picker = rememberLauncherForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia(MAX_PHOTOS)
    ) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        if (allDetectorsDisabled) {
            state = state.copy(blockedMessage = "All detectors are disabled. Enable at least " +
                "one detector in Settings to scan.")
            return@rememberLauncherForActivityResult
        }
        scanJob = scope.launch {
            onScanStarted()
            // The level is captured HERE, for the whole scan. Everything downstream reads
            // state.sensitivity, never the live setting.
            state = PhotoScanState(isScanning = true, sensitivity = sensitivity)
            try {
                val outcome = scanner.scan(uris, checks) { p ->
                    // Publish as each photo lands, so a cancel keeps what was found.
                    state = state.withProgress(p)
                }
                state = state.copy(isScanning = false, hasScanned = true)
                // Record to Insights (masked shapes + counts only) — a photo scan is a
                // scan event just like a folder scan. Recorded UNFILTERED, so history is
                // complete regardless of the level the scan was viewed at.
                //
                // Recorded even with ZERO results: an empty map is the clean outcome, and it
                // is the record that supersedes a previous, worse one. Without it, cleaning
                // up the flagged screenshots and re-scanning left Insights, Home and the
                // widget showing the old photo findings indefinitely. The ViewModel's
                // `scanned > 0` guard is what distinguishes "clean" from "read nothing".
                onScanRecorded(
                    outcome.results.associate { it.findings.path to it.findings },
                    outcome.scanned,
                    PhotoScanner.refsOf(outcome.results),
                )
            } catch (cancelled: CancellationException) {
                // Keep every photo already scanned — the user asked to stop, not to throw
                // work away — but mark it so nothing reads as a finished scan, and do NOT
                // record it: a stopped scan is not a scan event (same rule as folder scans).
                state = state.copy(isScanning = false, hasScanned = true, wasCancelled = true)
                throw cancelled
            }
        }
    }

    fun pick() = picker.launch(
        PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
    )

    val cancelScan: () -> Unit = { scanJob?.cancel() }
    // While scanning, Back STOPS the scan instead of leaving. Navigating away cancels the
    // composition scope, which would silently destroy every photo already scanned — so the
    // gesture that looks like "stop" must actually mean it. A second Back then leaves.
    BackHandler(enabled = state.isScanning) { cancelScan() }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Scan Photos") },
                navigationIcon = {
                    IconButton(onClick = { if (state.isScanning) cancelScan() else onBack() }) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        Box(Modifier.padding(padding).fillMaxSize()) {
            when {
                state.isScanning -> ScanningState(state.progress, state.totalFindings, cancelScan)
                state.hasScanned -> {
                    // Update one row by id via a FUNCTIONAL mutator that reads the
                    // CURRENT row from live state — so an async verify never writes a
                    // stale captured row (with its old `revealed`) back over a row that
                    // was re-masked meanwhile (the verify-after-background hazard).
                    val mutateRow = { id: String, transform: (PhotoRow) -> PhotoRow ->
                        state = state.copy(results = state.results.map {
                            if (it.result.id == id) transform(it) else it
                        })
                    }
                    ResultsState(
                        state = state,
                        clipboardClearSeconds = clipboardClearSeconds,
                        aiAvailable = aiAvailable,
                        onPickMore = ::pick,
                        onToggleReveal = { row ->
                            scope.launch {
                                toggleReveal(row.result.id, scanner, checks,
                                    isForeground = { foreground.value }, mutate = mutateRow)
                            }
                        },
                        onVerifyAi = { row ->
                            scope.launch {
                                verifyPhotoAI(row.result.id, context, aiSecondOpinionEnabled, checks,
                                    isForeground = { foreground.value },
                                    currentRow = { state.results.firstOrNull { it.result.id == row.result.id } },
                                    mutate = mutateRow)
                            }
                        },
                        onUndoAi = { row, findingId ->
                            mutateRow(row.result.id) {
                                it.copy(aiVerdicts = it.aiVerdicts - findingId,
                                    aiUnchecked = it.aiUnchecked - findingId)
                            }
                        },
                    )
                }
                else -> EmptyState(blockedMessage = state.blockedMessage, onPick = ::pick)
            }
        }
    }
}

// MARK: - Screen state

/** Immutable snapshot of the photo-scan screen. */
internal data class PhotoScanState(
    val isScanning: Boolean = false,
    val progress: Float = 0f,
    val results: List<PhotoRow> = emptyList(),
    val scanned: Int = 0,
    val noText: Int = 0,
    // Photos we could not read at all, and photos we read but could not scan. Separate
    // counters because they are separate facts, and the summary line must not attribute one
    // to the other — see PhotoScanner.OcrOutcome.
    val unreadable: Int = 0,
    val scanFailed: Int = 0,
    /** Photos read and scanned with nothing in them, content-addressed. */
    val cleanPhotos: List<PhotoScanner.CleanPhoto> = emptyList(),
    val hasScanned: Boolean = false,
    val blockedMessage: String? = null,
    // The level THIS scan ran at, captured when it started — not read live from settings.
    // Everything on this screen derives from it: which findings are shown, which are
    // counted, and what a zero-findings result is allowed to claim. Reading the live
    // setting instead meant a mid-session change re-filtered results that had already been
    // produced, and (worse) misaligned a reveal against the masked rows it was matched to.
    val sensitivity: FindingSensitivity = FindingSensitivity.EVERYTHING,
    // True when the user stopped the scan. Partial results are kept on purpose, so this is
    // what stops them reading as a finished scan — the photo counterpart of
    // ScanUiState.wasCancelled.
    val wasCancelled: Boolean = false,
) {
    /**
     * Rows with at least one finding AT THIS LEVEL. The scanner stores every band, so
     * narrowing the level hides rows rather than discarding them, and widening it back
     * needs no re-OCR.
     */
    val visibleResults: List<PhotoRow> get() = results.filter { it.visibleCount(sensitivity) > 0 }

    val totalFindings: Int get() = results.sumOf { it.visibleCount(sensitivity) }

    /** Drop every revealed value across all photos (re-mask). */
    fun maskAll(): PhotoScanState = copy(results = results.map {
        // Drop revealed values AND their AI verdicts — verdicts are derived from raw
        // values, so they share the in-memory-only lifetime (SPEC §2.13).
        it.copy(revealed = null, aiVerdicts = emptyMap(), aiUnchecked = emptySet())
    })

    /** Fold one photo's progress in, keeping the results already accumulated. */
    fun withProgress(p: PhotoScanner.Progress): PhotoScanState = copy(
        progress = p.fraction,
        scanned = p.scanned,
        noText = p.noText,
        unreadable = p.unreadable,
        scanFailed = p.scanFailed,
        results = if (p.result == null) results else results + PhotoRow(p.result),
        cleanPhotos = if (p.cleanPhoto == null) cleanPhotos else cleanPhotos + p.cleanPhoto,
    )

    /**
     * Every photo the pass has accounted for. Equal to the number requested once a pass
     * finishes — that identity is the point: a photo in none of these buckets is one the app
     * has quietly lost, and its coverage would be overstated by exactly that many.
     */
    val accountedFor: Int get() = results.size + cleanPhotos.size + noText + unreadable + scanFailed
}

/** A photo result plus its (optional) currently-revealed raw findings. */
internal data class PhotoRow(
    val result: PhotoScanner.PhotoResult,
    // Non-null only while the user is revealing this photo (raw values in memory).
    val revealed: List<Finding>? = null,
    val isRevealing: Boolean = false,
    // On-device AI second opinion (SPEC §2.13), keyed by finding id within this photo.
    // The verdict is kept for the badge + Undo; the displayed band is computed at
    // render (effectiveFindings) — `revealed` stays at the ENGINE band, so Undo is
    // just "drop the verdict". In-memory only, dropped on re-mask/background.
    val aiVerdicts: Map<String, AIVerdict> = emptyMap(),
    val aiUnchecked: Set<String> = emptySet(),
    val verifyingAi: Boolean = false,
) {
    /**
     * The revealed findings with each band replaced by its AI-suggested (raise-only)
     * band when a verdict exists — a pure display transform. `revealed` itself keeps
     * the engine band, so dropping a verdict (Undo) restores it with no snapshot.
     */
    val effectiveFindings: List<Finding>?
        get() = revealed?.map { f ->
            val v = aiVerdicts[f.id] ?: return@map f
            if (v.suggestedConfidence == f.confidence) f else f.copy(confidence = v.suggestedConfidence)
        }

    /**
     * The findings to show at [sensitivity]: the revealed set when revealing, else the
     * masked one, with AI up-ranks applied FIRST and the band filter second.
     *
     * That order is load-bearing, exactly as in the folder path: a medium finding the model
     * raised to HIGH must survive a high-only level rather than being filtered out before
     * the overlay can reach it. Both lists hold every band (the scanner no longer filters),
     * so filtering either one positionally agrees with the other.
     */
    fun visibleFindings(sensitivity: FindingSensitivity): List<Finding> =
        (effectiveFindings ?: result.findings.findings).filter { sensitivity.includes(it.confidence) }

    fun visibleCount(sensitivity: FindingSensitivity): Int =
        result.findings.findings.count { sensitivity.includes(it.confidence) }
}

/**
 * Run the on-device AI second opinion over a photo's REVEALED findings. Advisory +
 * raise-only; the verdicts land on the row (display band via [PhotoRow.effectiveFindings]).
 * A revealed finding that gets no verdict is marked "unchecked". No-op if AI is off/
 * unavailable or nothing is revealed. Mirrors the folder flow.
 */
private suspend fun verifyPhotoAI(
    rowId: String,
    context: android.content.Context,
    aiEnabled: Boolean,
    checks: List<String>,
    isForeground: () -> Boolean,
    currentRow: () -> PhotoRow?,      // reads the LIVE row (may have been re-masked)
    mutate: (String, (PhotoRow) -> PhotoRow) -> Unit,
) {
    val verifier = withContext(kotlinx.coroutines.Dispatchers.IO) { AIVerifier.make(context, aiEnabled) } ?: return
    val revealed = currentRow()?.revealed ?: return   // engine-band findings, in memory
    val inputs = revealed.filter { it.matchText.isNotEmpty() }.map { f ->
        FindingInput(
            id = f.id, type = f.type,
            detectorDescription = ValidatorLabels.singular(f.type),
            rawValue = f.matchText, engineVerdict = f.verdict, engineRationale = f.rationale,
            contextBefore = f.contextBefore, contextAfter = f.contextAfter,
            engineConfidence = f.confidence,   // revealed stays at engine band (pure transform)
        )
    }
    if (inputs.isEmpty()) return
    mutate(rowId) { it.copy(verifyingAi = true) }
    val verdicts = withContext(kotlinx.coroutines.Dispatchers.IO) { verifier.verify(inputs) }
    // Apply onto the CURRENT row via the mutator. If the app backgrounded / the photo
    // was hidden mid-verify, the live row has revealed == null — drop the verdicts
    // rather than resurrect raw values. Never writes the stale captured row back.
    mutate(rowId) { live ->
        if (!isForeground() || live.revealed == null) return@mutate live.copy(verifyingAi = false)
        val nextVerdicts = HashMap(live.aiVerdicts)
        val nextUnchecked = HashSet(live.aiUnchecked)
        val liveIds = live.revealed.map { it.id }.toSet()
        for (input in inputs) {
            if (input.id !in liveIds) continue     // finding no longer present
            val v = verdicts[input.id]
            if (v != null) { nextVerdicts[input.id] = v; nextUnchecked.remove(input.id) }
            else nextUnchecked.add(input.id)
        }
        live.copy(aiVerdicts = nextVerdicts, aiUnchecked = nextUnchecked, verifyingAi = false)
    }
}

/** Toggle reveal for one photo: fetch raw values on first reveal, else re-mask. */
private suspend fun toggleReveal(
    rowId: String,
    scanner: PhotoScanner,
    checks: List<String>,
    isForeground: () -> Boolean,
    mutate: (String, (PhotoRow) -> PhotoRow) -> Unit,
) {
    // Capture the target + its current reveal state from a single mutate read, and
    // start the spinner (or hide) atomically on the LIVE row.
    var wasRevealed = false
    var result: PhotoScanner.PhotoResult? = null
    mutate(rowId) { live ->
        result = live.result
        wasRevealed = live.revealed != null
        if (wasRevealed) live.copy(revealed = null, aiVerdicts = emptyMap(), aiUnchecked = emptySet())
        else live.copy(isRevealing = true)
    }
    if (wasRevealed) return   // hide is done
    val photo = result ?: return
    val raw = scanner.reveal(photo, checks)
    // Apply onto the LIVE row. If backgrounded mid-reveal, drop the raw values (iOS
    // PhotoOCRScanner `guard sceneActive`) — never resurrect them into a masked row.
    mutate(rowId) { live ->
        if (!isForeground()) return@mutate live.copy(revealed = null, isRevealing = false)
        val ok = raw != null && raw.size == photo.findings.findings.size
        live.copy(revealed = if (ok) raw else null, isRevealing = false)
    }
}

// MARK: - States

@Composable
private fun ScanningState(progress: Float, foundSoFar: Int, onCancel: () -> Unit) {
    Column(
        Modifier.fillMaxSize().padding(40.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        CircularProgressIndicator()
        Spacer(Modifier.height(16.dp))
        Text("Reading text from your photos…", style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        // What stopping would keep. A progress bar with no stop is what makes people
        // force-quit, and knowing the partial results survive is what makes stopping safe
        // to choose.
        if (foundSoFar > 0) {
            Spacer(Modifier.height(4.dp))
            Text("${pluralize(foundSoFar, "finding")} so far",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Spacer(Modifier.height(8.dp))
        LinearProgressIndicator(
            progress = { progress.coerceIn(0f, 1f) },
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(8.dp))
        TextButton(onClick = onCancel) { Text("Cancel") }
    }
}

@Composable
private fun EmptyState(blockedMessage: String?, onPick: () -> Unit) {
    Column(
        Modifier.fillMaxSize().padding(40.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(Icons.Default.PhotoLibrary, contentDescription = null,
            modifier = Modifier.size(48.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.height(16.dp))
        Text("Scan photos for sensitive data", style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.height(8.dp))
        Text("Pick screenshots or photos of documents and IDs. Text is read on your " +
            "device — the images never leave your phone.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center)
        if (blockedMessage != null) {
            Spacer(Modifier.height(16.dp))
            Text(blockedMessage, style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center)
        }
        Spacer(Modifier.height(24.dp))
        Button(onClick = onPick) {
            Icon(Icons.Default.PhotoLibrary, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text("Choose photos")
        }
    }
}

@Composable
private fun ResultsState(
    state: PhotoScanState,
    clipboardClearSeconds: Int,
    aiAvailable: Boolean,
    onPickMore: () -> Unit,
    onToggleReveal: (PhotoRow) -> Unit,
    onVerifyAi: (PhotoRow) -> Unit,
    onUndoAi: (PhotoRow, String) -> Unit,
) {
    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        // A stopped scan reached only some of the photos, so the counts below describe
        // what it got to — not the library. Said before them, in the error color.
        if (state.wasCancelled) {
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Schedule, contentDescription = null,
                        tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(
                        "You stopped this scan — showing the photos it got to",
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
            }
        }
        item {
            // Summary: how many photos had text, how many findings, how many had none.
            val summary = buildString {
                append(pluralize(state.scanned, "photo")).append(" scanned")
                if (state.totalFindings > 0) append(" · ${pluralize(state.totalFindings, "finding")}")
                // Each cause named as itself. "with no text" used to absorb photos we
                // could not read AND photos whose scan failed, so a memory failure on a
                // 12MP image was reported to the user as a fact about the photo's contents.
                if (state.noText > 0) append(" · ${state.noText} read, nothing in them")
                if (state.unreadable > 0) append(" · ${state.unreadable} couldn't be read")
                if (state.scanFailed > 0) append(" · ${state.scanFailed} couldn't be scanned")
            }
            Text(summary, style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (state.visibleResults.isEmpty()) {
            item {
                Card {
                    Column(Modifier.fillMaxWidth().padding(24.dp),
                        horizontalAlignment = Alignment.CenterHorizontally) {
                        // "No readable text" stays FIRST: it is a different and more
                        // specific fact than "nothing sensitive in the text we read".
                        when {
                            state.scanned == 0 && state.wasCancelled ->
                                Text("Stopped before any photo was read.",
                                    style = MaterialTheme.typography.bodyMedium)
                            // Before the textless message: "no readable text" is a claim
                            // about the photos' CONTENTS, and it is false for photos the app
                            // never managed to open. Saying it anyway is the same class of
                            // error as calling an unread file clean.
                            state.scanned == 0 && state.unreadable > 0 -> Text(
                                "${pluralize(state.unreadable, "photo")} couldn't be read, so " +
                                    "nothing in them was checked.",
                                style = MaterialTheme.typography.bodyMedium,
                            )
                            state.scanned == 0 ->
                                Text("No readable text found in those photos.",
                                    style = MaterialTheme.typography.bodyMedium)
                            // A stopped scan may not claim a clean library at ANY level:
                            // the photos it never opened are unknown, not clean.
                            state.wasCancelled ->
                                Text("No findings in the photos it got to.",
                                    style = MaterialTheme.typography.bodyMedium)
                            else -> {
                                // Level-aware, same rule as the folder scan bar, and read
                                // from the level the SCAN ran at.
                                Text("${state.sensitivity.cleanHeadline}.",
                                    style = MaterialTheme.typography.bodyMedium)
                                state.sensitivity.cleanCaveat?.let {
                                    Spacer(Modifier.height(4.dp))
                                    Text(it, style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                // The COVERAGE half, alongside the level half above: some
                                // photos in this pass were never examined, so the clean
                                // result covers fewer photos than the user picked. Exactly
                                // the qualification a folder scan carries for a file it
                                // could not read.
                                val unexamined = state.unreadable + state.scanFailed
                                if (unexamined > 0) {
                                    Spacer(Modifier.height(4.dp))
                                    Text(
                                        "${pluralize(unexamined, "photo")} couldn't be " +
                                            "checked, so this doesn't cover them.",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.error,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        items(state.visibleResults, key = { it.result.id }) { row ->
            PhotoResultCard(row, state.sensitivity, clipboardClearSeconds, aiAvailable,
                onToggleReveal, onVerifyAi, onUndoAi)
        }
        item {
            OutlinedButton(onClick = onPickMore, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Default.PhotoLibrary, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text("Scan more photos")
            }
        }
    }
}

@Composable
private fun PhotoResultCard(
    row: PhotoRow,
    sensitivity: FindingSensitivity,
    clipboardClearSeconds: Int,
    aiAvailable: Boolean,
    onToggleReveal: (PhotoRow) -> Unit,
    onVerifyAi: (PhotoRow) -> Unit,
    onUndoAi: (PhotoRow, String) -> Unit,
) {
    val photo = row.result
    // The findings to display: revealed (raw, with any AI up-rank applied) when revealing,
    // else the masked set — in both cases narrowed to the bands this scan reports. The
    // scanner stores every band, so this is where the level is applied.
    val display = row.visibleFindings(sensitivity)
    val revealing = row.revealed != null
    Card {
        Column {
            Row(
                Modifier.fillMaxWidth().padding(12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // A photo glyph tile, not a thumbnail: a thumbnail would show the
                // sensitive text while the values are masked. The picture itself is
                // drawn below, and only while revealed.
                Box(
                    Modifier.size(48.dp).clip(RoundedCornerShape(8.dp))
                        .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Default.PhotoLibrary, contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(22.dp))
                }
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(photo.label, style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    // The DISPLAYED count, so the card's header cannot disagree with the
                    // rows beneath it when the level hides some of them.
                    Text(pluralize(row.visibleCount(sensitivity), "finding"),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                // Per-photo reveal-all toggle (fetches raw values on demand).
                if (row.isRevealing) {
                    CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                } else {
                    IconButton(onClick = { onToggleReveal(row) }) {
                        Icon(
                            if (revealing) Icons.Default.VisibilityOff else Icons.Default.Visibility,
                            contentDescription = if (revealing) "Hide values" else "Reveal values",
                            tint = MaterialTheme.colorScheme.primary,
                        )
                    }
                }
            }
            HorizontalDivider()
            // The photo itself, once its values are revealed (iOS PhotoBehindFindings): a
            // library photo's label names nothing the user can look up, so the picture is
            // how they tell which photo this is. Decoded only while revealed and released
            // on hide, so the glyph above stays the masked state's only image.
            photo.uri?.let { uri ->
                RowSourceHeader(
                    RowSource(place = photo.place, pictures = listOf(uri),
                        fileNames = listOfNotNull(photo.fileName)),
                    revealed = revealing,
                )
            }
            // AI second opinion banner — only once raw values are on screen and the
            // device supports it (the model never sees masked values).
            if (aiAvailable && revealing) {
                val revealedIds = (row.revealed ?: emptyList())
                    .filter { it.matchText.isNotEmpty() }.map { it.id }.toSet()
                val checked = revealedIds.count { row.aiVerdicts.containsKey(it) }
                AiSecondOpinionBanner(
                    verifying = row.verifyingAi,
                    checked = checked,
                    total = revealedIds.size,
                    hasUnchecked = revealedIds.any { it in row.aiUnchecked },
                    onVerify = { onVerifyAi(row) },
                )
            }
            display.forEach { finding ->
                FindingRow(
                    finding = finding,
                    reveal = revealing,
                    clipboardClearSeconds = clipboardClearSeconds,
                    aiVerdict = row.aiVerdicts[finding.id],
                    aiUnchecked = finding.id in row.aiUnchecked,
                    onUndoAiVerdict = { onUndoAi(row, finding.id) },
                )
                HorizontalDivider(Modifier.padding(start = 52.dp))
            }
        }
    }
}

private const val MAX_PHOTOS = 30
