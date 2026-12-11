// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.app.Application
import android.net.Uri
import androidx.glance.appwidget.updateAll
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Scan configuration, mirroring the iOS ScanSettings.
 *
 * Like iOS, this stores the *disabled* validator set (opt-out): an empty set
 * means every validator runs, and validators added to the engine later are
 * enabled by default. [checksFor] turns that into the explicit enabled list the
 * engine wants (empty list => engine runs all).
 */
data class ScanSettings(
    val recursive: Boolean = true,
    val includeHidden: Boolean = false,
    // How much a scan reports. Replaces the two-state `hideLowConfidence`, which could not
    // express "high risk only". Persisted BY NAME (see [SensitivityMigration] for what an
    // existing install upgrades to — never silently narrower than what it was showing).
    //
    // BALANCED for a fresh install: high + medium, low withheld. A first scan that returns
    // dozens of weak guesses reads as noise and teaches the user to ignore the app, while
    // the medium band still carries real PII that a high-only pass would drop entirely.
    // This DIVERGES from iOS, which defaults to highOnly — a deliberate product choice,
    // recorded in SPEC.md §2.8 so neither platform "corrects" it by accident.
    val sensitivity: FindingSensitivity = FindingSensitivity.BALANCED,
    // "Remember folders". On by default, as on iOS: every folder the user picks keeps a
    // persistable read grant and joins the list Scan My Device covers, so the one-button scan
    // needs no picker after the first time. Without All-files access a picked folder is the
    // only way to Downloads' subfolders and the rest of shared storage, which is the same
    // tradeoff that made iOS default this on. Off: only the transient session grant is
    // taken, nothing is persisted, and each launch starts with no standing access. (The
    // stored key keeps its old name, so a user who turned it off stays off.)
    val rememberLastFolder: Boolean = true,
    // On by default: keep a masked, on-device Insights history (trends across scans).
    // User-controllable so a privacy-conscious user can decline persistence entirely
    // — never records file contents or raw values regardless (design guide §5).
    val saveScanHistory: Boolean = true,
    // Seconds after which a copied finding value is auto-cleared from the clipboard,
    // so a copied raw secret doesn't linger where other apps / a clipboard history
    // can read it. 0 = keep until overwritten ("Never"). Default 60s. Mirrors iOS
    // clipboardClearSeconds (design guide §5).
    val clipboardClearSeconds: Int = 60,
    // Off by default (privacy-first): when the user opts in AND grants Android's
    // All-files access, Quick-Scan presets read whole public folders (e.g. the
    // Downloads root, which SAF cannot grant) directly from the filesystem. The
    // grant is an OS-level permission; this flag is only the user's stated intent.
    // Reading remains on-device and files are only ever read, never modified.
    val deepScanEnabled: Boolean = false,
    // Opt-in scan reminder (a local notification when you haven't scanned in a
    // while). Default on for parity with iOS, but it never posts until the user
    // grants notification permission (Android 13+), so "on" is intent, not a
    // notification the user didn't ask for. [reminderIntervalDays] ∈ 7/14/30.
    val reminderEnabled: Boolean = true,
    val reminderIntervalDays: Int = ScanReminder.DEFAULT_INTERVAL_DAYS,
    // On-device AI second opinion (SPEC §2.13). Default on for iOS parity, but it
    // ONLY surfaces/runs where the device capability is AVAILABLE (a small minority
    // — 2024+ flagships with Gemini Nano via AICore); everywhere else the toggle is
    // shown disabled with the reason. Advisory + raise-only; never lowers a band.
    val aiSecondOpinionEnabled: Boolean = true,
    /**
     * How many of the most recent photos a device scan reads, newest first. 0 means every photo.
     *
     * A named few steps rather than a free number, because the tradeoff is time and battery and
     * "how many photos?" is not a question a user can answer usefully. 200 matches iOS. "All" is
     * offered but not the default: OCR plus an engine call is a fraction of a second per image, so
     * a 4,000-photo library is tens of minutes — and this app's scans run in the FOREGROUND, so a
     * pass that cannot finish in one sitting would be stopped by the user leaving.
     */
    val photoScanLimit: Int = 200,
    val disabledChecks: Set<String> = emptySet(),
) {
    fun isEnabled(check: String): Boolean = check !in disabledChecks

    fun setEnabled(check: String, enabled: Boolean): ScanSettings =
        copy(disabledChecks = if (enabled) disabledChecks - check else disabledChecks + check)

    /** The enabled subset to pass to the engine; empty => engine runs all. */
    fun checksFor(allChecks: List<String>): List<String> =
        if (disabledChecks.isEmpty()) emptyList() else allChecks.filterNot { it in disabledChecks }

    /**
     * True when the user has disabled EVERY known detector. This must block a scan:
     * [checksFor] would return an empty list, which the engine contract reads as
     * "run all" — the exact opposite of what the UI shows ("0 of N enabled").
     * Displayed state must equal actual behavior (design guide §2).
     */
    fun allDetectorsDisabled(allChecks: List<String>): Boolean =
        allChecks.isNotEmpty() && allChecks.all { it in disabledChecks }
}

/**
 * What a refresh/rescan changed vs. the prior enumeration of the same folder.
 * `null` on the first scan of a folder; a delta with both counts 0 means "nothing
 * changed". Surfaced as a brief dismissible banner (iOS parity).
 */
data class ScanDelta(val added: Int, val removed: Int) {
    val hasChanges: Boolean get() = added > 0 || removed > 0

    /** e.g. "3 new · 1 removed", or "No changes". */
    val label: String
        get() = when {
            !hasChanges -> "No changes"
            else -> buildList {
                if (added > 0) add("$added new")
                if (removed > 0) add("$removed removed")
            }.joinToString(" · ")
        }
}

/** Everything the UI renders. One immutable snapshot published via StateFlow. */
data class ScanUiState(
    val folderName: String = "No folder selected",
    val hasFolder: Boolean = false,
    // True when the current source is a re-readable SAF folder (so pull-to-refresh /
    // rescan can re-enumerate it). False for the debug sample-data source.
    val canRefresh: Boolean = false,
    // What changed vs. the previous enumeration of this folder — set after a
    // refresh/rescan, null on the first find. Drives the dismissible delta banner.
    val delta: ScanDelta? = null,
    val documents: List<FoundDocument> = emptyList(),
    val skippedFiles: List<SkippedFile> = emptyList(),
    val totalFiles: Int = 0,
    val skipped: Int = 0,
    val isScanning: Boolean = false,
    val isDetecting: Boolean = false,
    val detectProgress: Float = 0f,           // 0…1 across the batch
    val findingsByPath: Map<String, FileFindings> = emptyMap(),
    // Paths whose raw values are currently being fetched (reveal re-scan in flight),
    // so the detail screen can show a loading indicator on its reveal toggle.
    val revealingPaths: Set<String> = emptySet(),
    // On-device AI second-opinion overlay (SPEC §2.13), keyed by finding id. The AI
    // may only RAISE a band: an up-rank is baked into findingsByPath's confidence
    // in-place (so counts/gauge/File-Health/Insights see it with no extra plumbing),
    // while the verdict is kept HERE for the reason badge + Undo (which restores the
    // engine band). In-memory only, never persisted; cleared on re-mask / results
    // replacement. `aiVerdicts` = findings the model judged; `aiUnchecked` = revealed
    // findings sent to the model that got no verdict back ("Not checked by AI").
    val aiVerdicts: Map<String, AIVerdict> = emptyMap(),
    val aiUnchecked: Set<String> = emptySet(),
    // Paths with an AI verification in flight (drives the per-file "checking…" banner).
    val verifyingAiPaths: Set<String> = emptySet(),
    // Mirrors ScanSettings.sensitivity. Filtering happens at DISPLAY time via
    // [visibleFindingsByPath]: the underlying findings stay complete, so changing
    // the setting never requires a rescan and Insights history records everything.
    //
    // Defaults to EVERYTHING regardless of what ScanSettings defaults to, and
    // deliberately so: DataStore is asynchronous, so this holds its default until the
    // first real emission lands. Seeding it PERMISSIVE means that window can only ever
    // show more than the user asked for — never fewer bands than their stored level,
    // and never a narrowed clean claim for a level they did not choose. Showing extra
    // findings for an instant cannot falsely reassure anyone; hiding them can.
    val sensitivity: FindingSensitivity = FindingSensitivity.EVERYTHING,
    val errorMessage: String? = null,
    val accessErrors: List<String> = emptyList(),
    // True once a content scan has run to completion, EVEN IF it produced no
    // FileFindings — e.g. every document failed to decode (an engine-wide panic).
    // Without this, `hasScanned` (findings-present) would be false in that
    // total-failure case and the "results are partial" warning + completion flow
    // would be suppressed, making an engine failure read like an ordinary skip
    // (A-3 fail-loud regression). Set only on the content-scan completion path.
    val contentScanCompleted: Boolean = false,
    // True when the user STOPPED the last find/scan ([ScanViewModel.cancelScan])
    // instead of letting it finish. Cleared as each new find/scan begins.
    //
    // Partial results are kept on cancel deliberately — the user asked to stop, not to
    // throw away work already done — which is exactly why this flag has to exist. A
    // stopped scan leaves a non-empty findingsByPath, so `hasScanned` is true and every
    // completion surface (the completion snackbar, the results bar, the Dashboard
    // gauge, the exported PDF) would otherwise announce a scan that finished. The files
    // it never reached are UNKNOWN, not clean, so none of them may state a clean
    // verdict. iOS says the same thing in words: "Showing what was found before you
    // stopped it" (DeviceScanCoordinator).
    val wasCancelled: Boolean = false,
    // Set while a device scan's photo pass runs: how many of the photos it will read are done.
    // Null otherwise. The pass is minutes long, so the card says where it is rather than
    // sitting on "Scanning…".
    val photoProgress: PhotoPassProgress? = null,
) {
    /**
     * True when the app has results to show OR a content scan completed at all
     * (even one that only produced access errors). The findings-present sense is
     * kept as [hasFindings] for surfaces that specifically need a non-empty result;
     * everything that gates "a scan ran" (completion nav, the partial-results
     * warning, the Dashboard posture) uses this so a total decode failure is never
     * silently indistinguishable from "not scanned yet" (A-3).
     */
    val hasScanned: Boolean get() = findingsByPath.isNotEmpty() || contentScanCompleted

    /** True only when the completed scan actually produced findings. */
    val hasFindings: Boolean get() = findingsByPath.isNotEmpty()

    /** True while [ScanViewModel.revealValues] is fetching raw values for [path]. */
    fun isRevealing(path: String): Boolean = path in revealingPaths

    /**
     * The AI-effective confidence for [finding] in the file at [filePath]: the verdict's
     * suggested band if the model judged it, else the engine's.
     *
     * Keyed by [Finding.qualifiedId], not [Finding.id]. The unqualified id is file-local
     * by design, so keying a cross-file overlay with it let one file's verdict apply to
     * another file's identically-shaped finding.
     *
     * Raise-only is enforced HERE as well as where the verdict is built. `AIVerdict
     * .adjusted` is raise-only relative to the band it was CONSTRUCTED with, which is
     * not the same guarantee: a verdict built for a LOW finding carries
     * suggestedConfidence = LOW, and applying that to a HIGH finding lowers it. The
     * clamp makes the documented "can only ever raise, never lower" true regardless of
     * how a verdict reaches a finding, so a future keying mistake degrades to "no
     * effect" rather than to concealing risk.
     */
    fun effectiveConfidence(filePath: String, finding: Finding): Confidence {
        val suggested = aiVerdicts[finding.qualifiedId(filePath)]?.suggestedConfidence
            ?: return finding.confidence
        // Lower sortRank == higher severity (HIGH = 0), so take the more severe.
        return if (suggested.sortRank < finding.confidence.sortRank) suggested else finding.confidence
    }

    /** The effective confidences of a finding list (for count math). */
    fun effectiveConfidenceOf(filePath: String, findings: List<Finding>): List<Confidence> =
        findings.map { effectiveConfidence(filePath, it) }

    /**
     * A copy of [file] with each finding's band replaced by its AI-effective
     * (raise-only) band and H/M/L recomputed — a PURE display transform. findingsByPath
     * is never mutated, so dropping a verdict simply reverts to the engine band and a
     * stale/leaked verdict can only ever raise, never lower (the fail-safe asymmetry).
     */
    private fun withEffectiveBands(file: FileFindings): FileFindings {
        if (aiVerdicts.isEmpty()) return file
        val rebanded = file.findings.map { f ->
            val eff = effectiveConfidence(file.path, f)
            if (eff == f.confidence) f else f.copy(confidence = eff)
        }
        if (rebanded == file.findings) return file
        return file.copy(
            findings = rebanded,
            high = rebanded.count { it.confidence == Confidence.HIGH },
            medium = rebanded.count { it.confidence == Confidence.MEDIUM },
            low = rebanded.count { it.confidence == Confidence.LOW },
        )
    }

    /**
     * The findings as displayed: AI up-ranks applied (raise-only, pure transform), then
     * the bands [sensitivity] does not report removed. All UI surfaces + counts read THIS
     * map, so both the AI overlay and the sensitivity level apply consistently everywhere
     * with no extra plumbing.
     *
     * The ORDER is load-bearing and must stay this way round: the AI overlay first, the
     * band filter second. An AI up-rank of a MEDIUM finding to HIGH is exactly the case
     * where the model earns its keep, and at HIGH_ONLY the reverse order would filter that
     * finding out before the overlay could ever raise it.
     */
    val visibleFindingsByPath: Map<String, FileFindings>
        get() = findingsByPath.mapValues { (_, f) -> withEffectiveBands(f).filtering(sensitivity) }

    val totalFindings: Int get() = visibleFindingsByPath.values.sumOf { it.findingCount }
    val filesWithHits: Int get() = visibleFindingsByPath.values.count { it.findingCount > 0 }
    val totalHigh: Int get() = visibleFindingsByPath.values.sumOf { it.high }
    val totalMedium: Int get() = visibleFindingsByPath.values.sumOf { it.medium }
    val totalLow: Int get() = visibleFindingsByPath.values.sumOf { it.low }

    /** Files carrying at least one high-confidence finding — the alarming tier. */
    val filesWithHigh: Int get() = visibleFindingsByPath.values.count { it.high > 0 }

    /**
     * Files that have findings but none high-confidence. `filesWithHigh` +
     * `filesWithFindingsNoHigh` == `filesWithHits`, so the File Health bar can give
     * high-risk its own red segment without double-counting (iOS parity).
     */
    val filesWithFindingsNoHigh: Int get() = (filesWithHits - filesWithHigh).coerceAtLeast(0)

    /**
     * Files that were fully read AND reported nothing — the only ones that may be
     * counted green.
     *
     * Was `documents.size - filesWithHits`, which made "clean" mean "everything that
     * isn't a hit". That silently folded in every file the engine could not read, so a
     * folder of undecodable documents produced a Dashboard reading "12 clean". Counted
     * from the shared predicate now, so a file has to earn it.
     */
    val cleanFiles: Int get() = visibleFindingsByPath.values.count { it.isVerifiedClean }

    /** Files the engine opened but could not fully read — not clean, not a finding. */
    val filesNotFullyExamined: Int
        get() = visibleFindingsByPath.values.count { it.notFullyExamined }

    /**
     * Files with a partial read AND nothing found: the tier that used to be counted as
     * clean. Separated from [filesNotFullyExamined] because a file that was partly read
     * but still produced findings is already represented in the findings tiers, and
     * counting it in both would break the File Health bar's partition.
     */
    val filesNotExaminedWithoutFindings: Int
        get() = visibleFindingsByPath.values.count { it.findingCount == 0 && it.notFullyExamined }

    /**
     * Enumerated documents with no scan result at all — the scan was stopped, or a
     * document appeared after it ran. Neither clean nor a finding, so it must be
     * accounted for somewhere or the tiers silently stop summing to the file count.
     */
    val filesWithNoResult: Int get() = documents.count { it.path !in findingsByPath }

    /**
     * Every revealed raw value dropped, across ALL files — the folder-scan counterpart
     * of `PhotoScanState.maskAll()`.
     *
     * `matchText` AND the surrounding context go together: the context is raw file text
     * either side of the match, so it carries the same sensitivity and re-masking one
     * without the other would leave the secret's neighbourhood in memory.
     *
     * `revealingPaths` is cleared too, so an in-flight reveal that lands after this
     * cannot leave a stale spinner on a row that is masked again.
     *
     * Pure, so the lifecycle behaviour is testable without a ViewModel or an Android
     * runtime — [ScanViewModel.onLeavingForeground] is the only thing that calls it.
     */
    fun maskAllValues(): ScanUiState {
        val anyRevealed = findingsByPath.values.any { f -> f.findings.any { it.matchText.isNotEmpty() } }
        if (!anyRevealed) {
            return if (revealingPaths.isEmpty()) this else copy(revealingPaths = emptySet())
        }
        val next = LinkedHashMap<String, FileFindings>(findingsByPath.size)
        findingsByPath.forEach { (path, f) ->
            next[path] =
                if (f.findings.none { it.matchText.isNotEmpty() }) f
                else f.copy(
                    findings = f.findings.map {
                        it.copy(matchText = "", contextBefore = "", contextAfter = "")
                    },
                )
        }
        return copy(findingsByPath = next, revealingPaths = emptySet())
    }
}

/**
 * Drives the folder-import + scan + delete flow and publishes state to the UI.
 *
 * This is the Android counterpart to the iOS ScanViewModel. The moving parts map
 * one-to-one; the only material difference is the front door: iOS selects a
 * security-scoped folder URL that is already a real path, while Android takes a
 * SAF tree/file URI, mirrors it into the cache via SafImporter, and scans the
 * mirror. Display names come from the importer's map so the UI shows the user's
 * filenames rather than cache paths.
 *
 * The ViewModel is the single owner of [ScanSettings] and the [availableChecks]
 * list; the UI reads them from here and mutates settings via [updateSettings].
 * Long-running work is guarded by cancellable [Job]s so switching folders (or
 * rescanning) tears down any in-flight scan rather than letting a stale coroutine
 * write the previous folder's findings on top of fresh state. Imports are
 * serialized through a [Mutex] so two overlapping imports can't corrupt the single
 * cache mirror.
 */
class ScanViewModel(app: Application) : AndroidViewModel(app) {

    private val importer = SafImporter(app)
    private val store = SettingsStore(app)
    private val insights = InsightsStore(app)

    private val _state = MutableStateFlow(ScanUiState())
    val state: StateFlow<ScanUiState> = _state.asStateFlow()

    /**
     * Persistent scan history for the Insights screen. Published as a snapshot list
     * the UI observes; [recordCompletedScan] and [resetInsights] update it. Seeded
     * from disk so history survives process death.
     */
    /**
     * The remembered folders, oldest first, as the device scan and Settings see them. Mirrors
     * [SettingsStore.rememberedTreeUris]; empty when remembering is off.
     */
    private val _rememberedFolders = MutableStateFlow<List<RememberedFolder>>(emptyList())
    val rememberedFolders: StateFlow<List<RememberedFolder>> = _rememberedFolders.asStateFlow()

    private val _insightsRecords = MutableStateFlow(insights.records)
    val insightsRecords: StateFlow<List<ScanRecord>> = _insightsRecords.asStateFlow()

    /** Scan settings, owned here and persisted; the UI observes and updates via [updateSettings]. */
    val settings: StateFlow<ScanSettings> =
        store.scanSettings.stateIn(viewModelScope, SharingStarted.Eagerly, ScanSettings())

    /** Theme mode, persisted; the UI observes and updates via [setThemeMode]. */
    val themeMode: StateFlow<ThemeMode> =
        store.themeMode.stateIn(viewModelScope, SharingStarted.Eagerly, ThemeMode.SYSTEM)

    /**
     * Full validator list from the engine, resolved once off the main thread.
     * [ChecksState.error] distinguishes "engine failed to report checks" from a
     * genuine empty list, so the UI need not conflate the two.
     */
    private val _checks = MutableStateFlow(ChecksState())
    val checks: StateFlow<ChecksState> = _checks.asStateFlow()

    // The enumerated SAF entries for the current folder (metadata only, no bytes),
    // and where sample data (a real cache dir) is scanned from directly.
    private var entries: List<SafImporter.Entry> = emptyList()
    private var entryByCachePath: Map<String, SafImporter.Entry> = emptyMap()
    private var sampleRoot: String? = null
    // Remember the source so a delete-triggered rescan can re-enumerate.
    private var sourceTreeUri: Uri? = null
    private var folderLabel: String = ""

    // Cancellable handles for the two mutually-exclusive long operations, plus a
    // lock that serializes materialize+scan+delete against the single mirror slot.
    private var reloadJob: Job? = null
    private var scanJob: Job? = null

    /**
     * [InsightsStore.resetGeneration] as it was when the in-flight scan STARTED.
     *
     * Compared before persisting, so a "Clear History" performed while a scan was
     * running is not silently undone by that scan completing — which used to write the
     * folder path, the file paths and the masked shapes straight back. Mirrors iOS's
     * `scanStartResetGeneration`.
     */
    private var scanStartResetGeneration: Int = 0
    private val importLock = Mutex()

    // The device scan's photo pass. Lazy so a session that never reads photos never builds
    // the OCR pipeline.
    private val photoScannerLazy = lazy { PhotoScanner(getApplication()) }
    private val photoScanner by photoScannerLazy

    /**
     * The OCR'd photos of the current device scan that had findings, keyed by their
     * `photo:<hash>` path, so a Reveal re-scans the exact text the masked scan used (re-running
     * OCR would drift and break finding-id matching). In memory only, and dropped on
     * background with every other revealed or plaintext-derived value. Written from the photo
     * pass's IO thread, hence concurrent.
     */
    private val photoResults = ConcurrentHashMap<String, PhotoScanner.PhotoResult>()

    /**
     * Every photo behind each `photo:<hash>` row, and the album of the first one. A LIST,
     * because the row is keyed by the photo's text: two photos holding the same text are
     * one row, and its screen shows both (iOS `PhotoBehindFindings`). Handles only, never
     * the image, so unlike [photoResults] this is not dropped on background: it holds no
     * scan content, and a picture is drawn only while a value is revealed, which needs
     * [photoResults] back first.
     */
    private val photoSources = ConcurrentHashMap<String, PhotoSources>()

    /** What [photoSources] holds per row: handles, the first known album, and file names. */
    private data class PhotoSources(val uris: List<Uri>, val place: String?, val names: List<String>)

    /**
     * The folder each device-scan entry came from, by cache path. A device scan walks
     * several remembered folders into one session, so [folderLabel] names the session,
     * not the file's folder. Unused (empty) for a single-folder scan.
     */
    private var treeLabelByCachePath: Map<String, String> = emptyMap()

    /**
     * True while the session on screen came from [scanDevice]. Rescan then re-runs the device
     * scan: the session spans several sources, and [scanContents] alone re-reads at most one
     * folder (and nothing at all for a direct-path or photo session, which left Rescan a
     * button that did nothing). Cleared by every entry point that starts a one-source session.
     */
    private var deviceSession = false

    init {
        // Resolve the engine's validator list once, off the main thread.
        viewModelScope.launch {
            val resolved = withContext(Dispatchers.IO) {
                runCatching { Scanner.availableChecks() }
            }
            _checks.value = resolved.fold(
                onSuccess = { ChecksState(checks = it, loaded = true) },
                onFailure = { ChecksState(checks = emptyList(), loaded = false) },
            )
            reportAppLaunched(resolved.getOrNull().orEmpty())
        }
        // Mirror the display-time sensitivity level into UI state so every surface
        // (rows, totals, Dashboard, All Results) filters consistently — and a change
        // applies instantly, no rescan needed. Collected from the DataStore flow rather
        // than the eagerly-seeded `settings` StateFlow, so state only ever holds a level
        // the user actually stored (see ScanUiState.sensitivity on why its own default is
        // the permissive one).
        viewModelScope.launch {
            store.scanSettings.collect { s ->
                _state.update { it.copy(sensitivity = s.sensitivity) }
                // Also written to disk for the WIDGET, which renders in another process and
                // cannot read this DataStore. Without it the home screen summed every
                // recorded band while the app showed the level's subset — 128 vs 74 on the
                // same scan. Re-rendered too, so the widget does not wait for the next scan
                // to stop contradicting the app.
                withContext(Dispatchers.IO) { insights.writeDisplayLevel(s.sensitivity) }
                refreshWidget()
            }
        }
        viewModelScope.launch {
            store.rememberedTreeUris.collect { uris ->
                _rememberedFolders.value = uris.map {
                    RememberedFolder(it, folderLabelFor(it), primaryPathOf(it))
                }
            }
        }
        // Reschedule the scan reminder on launch (mirrors iOS scheduling on launch),
        // reading the PERSISTED settings + last-scan timestamp directly so we don't
        // schedule against the eager StateFlow's default seed before DataStore loads.
        // No-op when off; WorkManager's unique-work REPLACE means a still-pending job
        // is simply refreshed against the current anchor.
        viewModelScope.launch {
            scheduleReminder(store.scanSettings.first(), store.readLastScanMillis())
        }
    }

    private fun activeChecks(): List<String> = settings.value.checksFor(_checks.value.checks)

    /**
     * The coverage fingerprint to stamp on a scan record — see [ScanRecord.coverageKey].
     *
     * NOT [activeChecks]: that returns an empty list to mean "run everything" (the engine's
     * shorthand), and an empty coverage key means "unknown", so using it would mark the
     * commonest configuration of all as un-comparable and silently switch remediation
     * tracking off for almost every user. This is the EFFECTIVE enabled set, spelled out.
     * It is legitimately empty only before the engine's validator list has resolved, when we
     * genuinely do not know what ran.
     */
    private fun coverageKeyForScan(): String =
        InsightsMath.coverageKey(_checks.value.checks.filter { settings.value.isEnabled(it) })

    /**
     * Guard for the all-detectors-disabled trap: [ScanSettings.checksFor] would
     * hand the engine an empty list, which it reads as "run ALL" — the opposite of
     * the "0 of N enabled" the UI shows. Blocks the scan and says why. Returns true
     * when the scan may proceed.
     */
    private fun guardDetectorsEnabled(): Boolean {
        if (settings.value.allDetectorsDisabled(_checks.value.checks)) {
            _state.update {
                it.copy(errorMessage = "All detectors are disabled. Enable at least one " +
                    "detector in Settings to scan.")
            }
            return false
        }
        return true
    }

    /** Update and persist the scan settings. The UI's settings screen calls this. */
    fun updateSettings(transform: (ScanSettings) -> ScanSettings) {
        val prev = settings.value
        val next = transform(prev)
        viewModelScope.launch {
            store.setScanSettings(next)
            if (prev.rememberLastFolder != next.rememberLastFolder) {
                if (next.rememberLastFolder) {
                    // Turned ON: take a standing read grant for the folder currently
                    // in use and remember it. The picker only takes a transient grant
                    // while this is off, so we must persist one here — else a stored
                    // URI would have no matching grant to restore on launch.
                    sourceTreeUri?.let {
                        takePersistedGrant(it)
                        rememberTree(it)
                    }
                } else {
                    // Turned OFF: forget EVERY folder and drop each standing read grant, so
                    // nothing is remembered or accessible after this session.
                    _rememberedFolders.value.forEach { releasePersistedGrant(Uri.parse(it.uri)) }
                    sourceTreeUri?.let { releasePersistedGrant(it) }
                    store.setRememberedTreeUris(emptyList())
                }
            }
            // (Re)schedule or cancel the scan reminder when either reminder setting
            // changes — toggling on schedules from the last scan; changing the
            // interval reschedules; toggling off cancels the pending job.
            if (prev.reminderEnabled != next.reminderEnabled ||
                prev.reminderIntervalDays != next.reminderIntervalDays) {
                rescheduleReminder(next)
            }
        }
    }

    /**
     * (Re)schedule the opt-in scan reminder against the current settings, anchored on
     * the persisted last-scan timestamp. Reads the timestamp off the DataStore (not
     * Insights history) so the anchor is independent of the save-history opt-out and
     * of whether a scan found anything — every completed scan resets the clock, like
     * iOS's separate `lastScanDate`. Safe whether the reminder is on or off (off
     * cancels any pending job).
     */
    fun rescheduleReminder(settings: ScanSettings = this.settings.value) {
        viewModelScope.launch {
            scheduleReminder(settings, store.readLastScanMillis())
        }
    }

    /** Enqueue/cancel the reminder for [settings] anchored on [lastScan]. */
    private fun scheduleReminder(settings: ScanSettings, lastScan: Long?) {
        ScanReminder.schedule(
            context = getApplication(),
            enabled = settings.reminderEnabled,
            intervalDays = settings.reminderIntervalDays,
            lastScanMillis = lastScan,
        )
    }

    /**
     * Record that a content scan just completed (any outcome — clean, findings, empty,
     * or engine-error) and reset the reminder clock from now. This is the reminder's
     * true anchor: it is INDEPENDENT of whether the scan found anything or whether
     * Insights history is saved, matching iOS (which bumps `lastScanDate` on every
     * scan completion, separate from its history). Passes the just-written timestamp
     * straight to the schedule so there is no re-read race.
     */
    private fun markScanCompleted() {
        viewModelScope.launch {
            val now = System.currentTimeMillis()
            store.setLastScanMillis(now)
            scheduleReminder(settings.value, now)
        }
    }

    /**
     * Persist the theme mode on [viewModelScope] (retained across configuration
     * changes) so the write outlives the composition that triggered it.
     */
    /** Color theme, persisted; see [AppPalette]. */
    val palette: StateFlow<AppPalette> =
        store.palette.stateIn(viewModelScope, SharingStarted.Eagerly, AppPalette.DEFAULT)

    fun setPalette(palette: AppPalette) {
        viewModelScope.launch { store.setPalette(palette) }
    }

    fun setThemeMode(mode: ThemeMode) {
        viewModelScope.launch { store.setThemeMode(mode) }
    }

    /**
     * Decide how a Quick-Scan [preset] tile should act, WITHOUT launching anything
     * (the SAF picker is a Compose-hoisted launcher the UI owns). Returns:
     *
     *  - [QuickScanResolution.DeepScan] when the user opted into Deep scan, the OS
     *    grant is held, and the preset's real path exists → scan it in place, whole
     *    folder, no picker.
     *  - [QuickScanResolution.NeedsDeepScan] when Deep scan isn't usable AND the OS
     *    forbids a SAF tree grant on this location's root (Downloads) → there is no
     *    picker path to the whole folder, so the UI explains and offers the choice.
     *  - [QuickScanResolution.PickTree] otherwise → open the SAF picker seeded at the
     *    preset's location (default, no permission). Carries the initial-URI hint.
     *
     * Pure decision (no I/O beyond a cheap grant + path-exists check) so the UI can
     * call it on the main thread. Reads the settings snapshot directly (not the
     * StateFlow) so a just-toggled value is honored even before recomposition.
     */
    suspend fun resolveQuickScan(preset: QuickScanPreset): QuickScanResolution {
        val deepOptIn = store.scanSettings.first().deepScanEnabled
        val granted = DeepScanAccess.isGranted()
        if (deepOptIn && granted) {
            val path = withContext(Dispatchers.IO) { preset.directPath() }
            if (path != null) return QuickScanResolution.DeepScan(path, preset.label)
        }
        // Deep scan unusable here. If the OS also refuses a tree grant on this root,
        // the picker cannot deliver the whole folder — don't strand the user in it.
        // Only surfaced where Deep scan is even offered (API 30+); below that the
        // picker (subfolder) genuinely is the only door, so fall through to it.
        if (!preset.safRootGrantable && DeepScanAccess.isSupported) {
            return QuickScanResolution.NeedsDeepScan(
                initialUri = preset.initialTreeUri(),
                label = preset.label,
                optedInButNotGranted = deepOptIn && !granted,
            )
        }
        return QuickScanResolution.PickTree(preset.initialTreeUri(), preset.label)
    }

    /** A folder was picked (ACTION_OPEN_DOCUMENT_TREE). Import + scan it. */
    fun selectTree(treeUri: Uri, label: String, scanNow: Boolean = false) {
        deviceSession = false
        // Switching folders with remembering OFF: drop the previous folder's standing grant
        // so it doesn't linger with access (a no-op for a transient grant). With it on, the
        // previous folder is one of the remembered ones and keeps its grant.
        if (!settings.value.rememberLastFolder) {
            sourceTreeUri?.takeIf { it != treeUri }?.let { releasePersistedGrant(it) }
        }
        sourceTreeUri = treeUri
        folderLabel = label
        // Only remember the folder across launches when the user opted in.
        if (settings.value.rememberLastFolder) {
            viewModelScope.launch { rememberTree(treeUri) }
        }
        reload(thenScanContents = scanNow)
    }

    // MARK: - Opening a file from history

    /**
     * Where a file or photo in [record] can be opened: in the current session, after a
     * rescan of its location, or not at all (and why). Reads nothing.
     *
     * The session is checked first under both path layouts: a folder recorded on its own
     * and the same folder inside a device scan name the same file differently (the device
     * scan mirrors each folder under its own subdirectory; see [SafImporter.singleTreePath]).
     */
    fun historyTarget(record: ScanRecord, filePath: String): HistoryTarget {
        val st = _state.value
        val name = FindingSource.insightsNames(listOf(filePath),
            record.photoRefs.mapValues { it.value.name }).getValue(filePath)
        val candidates = buildList {
            add(filePath)
            if (record.folderPath.startsWith("content://")) {
                add(importer.deviceTreePath(filePath, treeSubdir(record.folderPath)))
            }
        }
        candidates.firstOrNull { it in st.findingsByPath }?.let { return HistoryTarget.Open(it) }
        val folder = record.folderName.displaySafe
        return when {
            isPhotoPath(filePath) -> when (record.photoRefs[filePath]) {
                null -> HistoryTarget.Unavailable(
                    "This scan didn't keep a link to the photo. Scan your photos again to see it.")
                else -> HistoryTarget.NeedsRescan(name, "this photo")
            }
            record.folderPath.startsWith("content://") -> {
                val held = getApplication<Application>().contentResolver.persistedUriPermissions
                    .any { it.uri.toString() == record.folderPath && it.isReadPermission }
                if (held) HistoryTarget.NeedsRescan(name, folder)
                else HistoryTarget.Unavailable(
                    "Ferret Scan no longer has access to $folder. Pick the folder again to scan it.")
            }
            record.folderPath == PhotoScanner.INSIGHTS_FOLDER_PATH -> HistoryTarget.Unavailable(
                "Scan your photos again to see this one.")
            File(record.folderPath).isDirectory &&
                (DeepScanAccess.isGranted() || record.folderPath == sampleRoot ||
                    record.folderPath.startsWith(getApplication<Application>().cacheDir.path)) ->
                HistoryTarget.NeedsRescan(name, folder)
            else -> HistoryTarget.Unavailable(
                "$folder can't be read right now. Turn on All-files access for Deep scan, then try again.")
        }
    }

    /**
     * Rescan the location of [filePath] in [record], then report where the file is in the new
     * session (null when the scan did not find it: moved, renamed, deleted, or stopped).
     *
     * A folder rescan is a normal scan and is recorded to Insights like any other. A PHOTO
     * rescan reads only that one photo and is deliberately NOT recorded: a one-photo record
     * under the photo location would supersede the full photo scan and report every other
     * photo as cleaned up.
     */
    fun rescanForHistory(record: ScanRecord, filePath: String, onDone: (String?) -> Unit) {
        val started = when {
            isPhotoPath(filePath) -> record.photoRefs[filePath]?.let {
                rescanPhotoFromHistory(Uri.parse(it.uri)); true
            } ?: false
            record.folderPath.startsWith("content://") -> {
                selectTree(Uri.parse(record.folderPath), record.folderName, scanNow = true); true
            }
            else -> { selectDirectPath(record.folderPath, record.folderName, thenScanContents = true); true }
        }
        if (!started) { onDone(null); return }
        viewModelScope.launch {
            // Wait for the scan to begin, then to end; a scan that never starts (all
            // detectors off) ends the wait at the timeout instead of hanging it.
            withTimeoutOrNull(5_000) { _state.first { it.isScanning || it.isDetecting } }
            _state.first { !it.isScanning && !it.isDetecting }
            val found = filePath.takeIf { it in _state.value.findingsByPath }
            if (found == null) {
                _state.update {
                    it.copy(errorMessage = "Couldn't find it in ${record.folderName.displaySafe} " +
                        "after scanning again. It may have moved, been renamed or deleted.")
                }
            }
            onDone(found)
        }
    }

    /** One photo, read again for a history link. Its own session; not recorded (see above). */
    private fun rescanPhotoFromHistory(uri: Uri) {
        if (!guardDetectorsEnabled()) return
        resetScan()
        folderLabel = PHOTOS_LABEL
        _state.update { it.copy(hasFolder = true, folderName = PHOTOS_LABEL, canRefresh = false) }
        scanJob = viewModelScope.launch {
            try {
                runPhotoPass(activeChecks(), listOf(uri))
            } finally {
                _state.update { it.copy(isScanning = false, isDetecting = false, contentScanCompleted = true) }
            }
        }
    }

    /**
     * Dev-only: scan a real filesystem directory directly, with no SAF import.
     * Used by the debug "Load sample data" hook — the path already belongs to the
     * process (the app cache), so the finder can walk it as-is and the real
     * filenames are the display names.
     */
    fun selectSampleFolder(rootPath: String, label: String) =
        selectDirectPath(rootPath, label, thenScanContents = false)

    /**
     * Scan a real filesystem directory IN PLACE — no SAF import, no byte ever copied
     * or deleted. Used by (a) the debug sample-data hook (an app-owned cache dir) and
     * (b) Deep-scan Quick-Scan presets (a public folder the user granted All-files
     * access to). The engine walks the path directly and the real filenames are the
     * display names.
     *
     * SAFETY: this reads the user's real files. It sets [sourceTreeUri]=null so the
     * per-file materialize→scan→**delete** mirror loop ([reload]) is never entered —
     * only the mirror path deletes, and it only ever deletes scratch copies. A Direct
     * source's files are read-only to this app.
     *
     * PRECONDITION for a Deep-scan target: the caller must have verified
     * [DeepScanAccess.isGranted]; without it the process cannot read the path and the
     * find returns an access error (surfaced, not silent).
     */
    fun selectDirectPath(rootPath: String, label: String, thenScanContents: Boolean = false) {
        deviceSession = false
        sourceTreeUri = null
        sampleRoot = rootPath
        folderLabel = label

        _state.update {
            it.copy(
                isScanning = true, errorMessage = null, accessErrors = emptyList(),
                folderName = label, hasFolder = true,
                // Direct-path sources aren't pull-to-refreshed (refresh() re-enumerates
                // only a SAF tree); the user re-taps the preset/sample to rescan. Reset
                // any prior scan state as a fresh source begins so stale findings from a
                // previous folder can't bleed into this one.
                canRefresh = false, contentScanCompleted = false, findingsByPath = emptyMap(),
                delta = null,
                // A new run is starting — the previous one's "you stopped this" state
                // must not qualify these results (or, worse, outlive them silently).
                wasCancelled = false,
                // Fresh source → drop any prior AI overlay so stale verdicts can't
                // bleed onto the new scan's findings.
                aiVerdicts = emptyMap(), aiUnchecked = emptySet(), verifyingAiPaths = emptySet(),
            )
        }
        val scanNow = thenScanContents && guardDetectorsEnabled()
        scanJob?.cancel()
        reloadJob?.cancel()
        reloadJob = viewModelScope.launch {
            val recursive = settings.value.recursive
            val includeHidden = settings.value.includeHidden
            val found = withContext(Dispatchers.IO) {
                // A real dir the process can read — walk in place (never mirrored).
                DocumentFinder.find(rootPath, recursive, includeHidden)
            }
            _state.update { it.withFindResult(found.toDocState()) }
            if (scanNow) scanContents()
        }
    }

    /**
     * On startup, re-adopt a previously picked tree URI ONLY when the user enabled
     * "remember last folder" (off by default). The URI's read permission was
     * persisted via takePersistableUriPermission, so the scan can resume without a
     * re-pick. Nothing is copied here — only the tree is re-enumerated to metadata.
     *
     * When the setting is off, this is a no-op and the app opens on the empty
     * "choose a folder" screen — the privacy-first default.
     */
    fun restoreLastTreeIfAvailable(label: (Uri) -> String) {
        if (sourceTreeUri != null || _state.value.hasFolder) return
        viewModelScope.launch {
            // Read the persisted value (settings StateFlow may not be hydrated yet).
            if (!store.scanSettings.first().rememberLastFolder) return@launch
            // The most recent folder is the one re-opened; the device scan covers all of them.
            val uriStr = store.rememberedTreeUris.first().lastOrNull() ?: return@launch
            val uri = runCatching { Uri.parse(uriStr) }.getOrNull() ?: return@launch
            sourceTreeUri = uri
            folderLabel = label(uri)
            reload(thenScanContents = false)
        }
    }

    /** Take an OS-level persistable read grant for [uri] so it survives process death. */
    private fun takePersistedGrant(uri: Uri) {
        runCatching {
            getApplication<Application>().contentResolver.takePersistableUriPermission(
                uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        }
    }

    /** Drop the OS-level persistable read grant for [uri] so no standing access remains. */
    private fun releasePersistedGrant(uri: Uri) {
        runCatching {
            getApplication<Application>().contentResolver.releasePersistableUriPermission(
                uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        }
    }

    /**
     * Reconcile standing SAF grants with the user's opt-in on launch, so no read
     * access outlives a session it wasn't meant to. Called once at startup.
     *
     * - When "Remember folders" is off, release *every* persisted grant, so the app holds
     *   no standing access. This also reaps grants orphaned by a process killed before
     *   cleanup.
     * - When on, release every persisted grant *except* the remembered folders', so a folder
     *   the user removed (or one a crash left behind) can't linger with access.
     *
     * The rule itself is [RememberedTrees.grantsToRelease], which is unit-tested.
     */
    fun reconcilePersistedGrants() {
        viewModelScope.launch {
            val remember = store.scanSettings.first().rememberLastFolder
            val remembered = store.rememberedTreeUris.first()
            withContext(Dispatchers.IO) {
                val resolver = getApplication<Application>().contentResolver
                runCatching {
                    val persisted = resolver.persistedUriPermissions.map { it.uri.toString() }
                    RememberedTrees.grantsToRelease(persisted, remembered, remember).forEach { uri ->
                        runCatching {
                            resolver.releasePersistableUriPermission(
                                Uri.parse(uri),
                                android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    android.content.Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                            )
                        }
                    }
                }
            }
        }
    }

    /** Add [uri] to the remembered folders as the most recent one. */
    private suspend fun rememberTree(uri: Uri) {
        store.setRememberedTreeUris(
            RememberedTrees.adding(store.rememberedTreeUris.first(), uri.toString()),
        )
    }

    /** Settings' "Add a folder": take a standing grant and remember it, without opening it. */
    fun addRememberedFolder(uri: Uri) {
        if (!settings.value.rememberLastFolder) return
        takePersistedGrant(uri)
        viewModelScope.launch { rememberTree(uri) }
    }

    /**
     * Stop remembering one folder: remove it from the list and release its standing grant, so
     * the app can no longer read it after this session. Settings' per-folder remove control.
     * A session already showing that folder keeps its results; a rescan of it needs a re-pick.
     */
    fun forgetFolder(uri: String) {
        viewModelScope.launch {
            store.setRememberedTreeUris(store.rememberedTreeUris.first().filterNot { it == uri })
            // Not released while it is the folder on screen with remembering on: the session
            // still reads it for Reveal, and the grant goes at the next launch's reconcile.
            if (sourceTreeUri?.toString() != uri) releasePersistedGrant(Uri.parse(uri))
        }
    }

    /**
     * Re-enumerate the current SAF source and classify its files. Classification
     * needs the file bytes (the engine sniffs content), so each file is
     * materialized, classified, then deleted before the next — peak on-disk
     * plaintext stays ~one file even for a folder of hundreds. When
     * [thenScanContents] is true, each document is also scanned in the same pass
     * (materialized once, classified, scanned, deleted).
     */
    fun reload(thenScanContents: Boolean = false, computeDelta: Boolean = false) {
        val tree = sourceTreeUri ?: return
        sampleRoot = null

        // Snapshot the current document paths so a refresh can report what changed.
        // Empty on a first find (selectTree) — computeDelta is only set by refresh().
        val priorPaths = if (computeDelta) _state.value.documents.map { it.path }.toSet() else emptySet()

        _state.update {
            it.copy(
                isScanning = true,
                errorMessage = null,
                accessErrors = emptyList(),
                delta = null,   // clear any prior banner while the new find runs
                folderName = folderLabel.ifBlank { "Selected files" },
                hasFolder = true,
                canRefresh = true,   // a SAF tree can be re-enumerated
                wasCancelled = false,   // a new run supersedes any earlier stop
                // A rescan/refresh REPLACES results — drop the AI overlay so a prior
                // verdict can't re-key onto a fresh finding sharing a Finding.id
                // (matches iOS's unconditional clear at every content-scan start).
                aiVerdicts = emptyMap(), aiUnchecked = emptySet(), verifyingAiPaths = emptySet(),
            )
        }
        // All detectors disabled → a content scan would silently run ALL of them
        // (empty checks = engine default). Downgrade to a metadata-only refresh and
        // tell the user why no scan ran. (After the clear above so the message shows.)
        val thenScan = thenScanContents && guardDetectorsEnabled()

        // A fresh find supersedes any in-flight scan/reload for the old folder.
        scanJob?.cancel()
        reloadJob?.cancel()
        reloadJob = viewModelScope.launch {
            val recursive = settings.value.recursive
            val includeHidden = settings.value.includeHidden
            val checks = activeChecks()
            val scanNow = thenScan
            // Wall-clock start for the telemetry duration BUCKET (never sent as ms).
            // Taken after the lock-free setup so it measures the work the user waits on.
            val scanStartMillis = System.currentTimeMillis()

            importLock.withLock {
                // Metadata only — no bytes copied yet.
                val discovered = withContext(Dispatchers.IO) {
                    importer.clearMirror()
                    importer.enumerate(tree, recursive, includeHidden)
                }
                entries = discovered
                entryByCachePath = discovered.associateBy { it.cachePath }
                treeLabelByCachePath = emptyMap()

                if (scanNow) {
                    // Reset the completion flag as the new scan begins so a rescan
                    // (or a restored-then-rescanned session) doesn't inherit a stale
                    // "scanned" state before results land.
                    _state.update {
                        it.copy(isScanning = false, isDetecting = true, detectProgress = 0f,
                            contentScanCompleted = false)
                    }
                }

                val docs = mutableListOf<FoundDocument>()
                val skipped = mutableListOf<SkippedFile>()
                val findings = LinkedHashMap<String, FileFindings>()
                val errors = mutableListOf<String>()
                var done = 0

                for (entry in discovered) {
                    // Materialize one file, classify (and scan) it, then delete the copy.
                    val perFile = withContext(Dispatchers.IO) { materializeAndScan(entry, scanNow, checks) }

                    perFile.doc?.let { docs += it }
                    perFile.skip?.let { skipped += it }
                    perFile.finding?.let { findings[entry.cachePath] = it }
                    perFile.error?.let { errors += it }

                    done++
                    // Publish incrementally so the UI fills in as the scan proceeds.
                    val docsSnapshot = docs.sortedByNameInsensitive { it.name }
                    val skippedSnapshot = skipped.sortedByNameInsensitive { it.name }
                    val findingsSnapshot = findings.toMap()
                    val progress = done.toFloat() / discovered.size
                    _state.update {
                        it.copy(
                            documents = docsSnapshot,
                            skippedFiles = skippedSnapshot,
                            totalFiles = discovered.size,
                            skipped = skippedSnapshot.size,
                            accessErrors = errors.toList(),
                            findingsByPath = if (scanNow) findingsSnapshot else it.findingsByPath,
                            detectProgress = if (scanNow) progress else it.detectProgress,
                        )
                    }
                }

                // Compute the refresh delta from the final document set vs. what was
                // shown before (paths are stable across enumerations — SafImporter
                // assigns them deterministically from the tree layout).
                val delta = if (computeDelta) {
                    val nowPaths = docs.map { it.path }.toSet()
                    ScanDelta(
                        added = (nowPaths - priorPaths).size,
                        removed = (priorPaths - nowPaths).size,
                    )
                } else null

                _state.update {
                    it.copy(
                        isScanning = false, isDetecting = false, delta = delta,
                        // Mark a content scan complete even with zero findings, so an
                        // all-files-fail engine error still reads as "scanned" and its
                        // partial-results warning surfaces (A-3). Metadata-only finds
                        // (scanNow=false) are not scan events.
                        contentScanCompleted = if (scanNow) true else it.contentScanCompleted,
                        // Reaching this line means the whole loop finished, so nothing
                        // was stopped — clears the flag in the narrow race where a
                        // cancel lands after the last file (cancellation only takes
                        // effect at a suspension point, and there is none left here).
                        // Complete results must not carry a "you stopped this" caveat.
                        wasCancelled = false,
                    )
                }
                // A content scan just completed → record it in the persistent
                // history (dedup-aware) AND reset the reminder clock. A metadata-only
                // find (scanNow=false) is not a scan event, so neither happens.
                if (scanNow) {
                    recordCompletedScan()
                    markScanCompleted()
                    reportScanCompleted(startedAtMillis = scanStartMillis)
                }
            }
        }
    }

    /**
     * Materialize one SAF [entry], classify it (and scan it when [scanNow]), then delete the
     * copy, so a scan never holds more than one file's plaintext on disk. Blocking — call on
     * the IO dispatcher. Shared by [reload] and the device scan's remembered-folder pass, so
     * the two cannot drift on the fail-loud rules below.
     */
    private fun materializeAndScan(
        entry: SafImporter.Entry,
        scanNow: Boolean,
        checks: List<String>,
    ): PerFile {
        val path = importer.importOne(entry)
        // A file we can't read must never vanish silently — that would
        // let the app claim "no sensitive data found" about a file it
        // never saw. Surface it in the Skipped flow (grouped under
        // "Could not be read") AND in accessErrors for the summary
        // warning. Fail loudly (design guide §2).
            ?: return PerFile(
                error = "${entry.displayName}: could not read",
                skip = SkippedFile(
                    path = entry.cachePath,
                    name = entry.displayName,
                    ext = entry.displayName.substringAfterLast('.', ""),
                    size = 0,
                    sizeHuman = "—",
                    reason = "Could not be read",
                ),
            )
        try {
            val classified = DocumentFinder.classifyOne(path, entry.displayName)
            var doc = classified.documents.firstOrNull()
            var skip = classified.skippedFiles.firstOrNull()
            // The engine failing to classify is another silent-vanish
            // path (neither document nor skip): surface it too.
            if (doc == null && skip == null) {
                skip = SkippedFile(
                    path = entry.cachePath,
                    name = entry.displayName,
                    ext = entry.displayName.substringAfterLast('.', ""),
                    size = 0,
                    sizeHuman = "—",
                    reason = "Could not be read",
                )
            }
            var finding: FileFindings? = null
            var decodeError: String? = null
            if (scanNow && doc != null) {
                // scanOrNull, not scan: an undecodable engine response
                // (empty/garbage/panic) returns null here and MUST NOT
                // read as "clean" for a document we classified as
                // scannable. Surface it on the same fail-loud channel
                // as a read failure (accessError + a "Could not be read"
                // skip, and drop it from the found-documents list) rather
                // than dropping the failure silently (A-3).
                val results = Scanner.scanOrNull(listOf(path), checks)
                val r = results?.firstOrNull()
                if (r != null) {
                    // Keep ALL findings; hide-low is applied at display
                    // time (ScanUiState.visibleFindingsByPath), so the
                    // setting never forces a rescan.
                    finding = r.copy(path = entry.cachePath, name = entry.displayName)
                } else if (results == null) {
                    decodeError = "${entry.displayName}: could not scan"
                    doc = null
                    skip = SkippedFile(
                        path = entry.cachePath,
                        name = entry.displayName,
                        ext = entry.displayName.substringAfterLast('.', ""),
                        size = 0,
                        sizeHuman = "—",
                        reason = "Could not be read",
                    )
                }
            }
            return PerFile(doc = doc, skip = skip, finding = finding, error = decodeError)
        } finally {
            importer.deleteMirror(path)   // no plaintext left behind
        }
    }

    /** Result of materializing + classifying (+ optionally scanning) one file. */
    private data class PerFile(
        val doc: FoundDocument? = null,
        val skip: SkippedFile? = null,
        val finding: FileFindings? = null,
        val error: String? = null,
    )

    /**
     * Pull-to-refresh / "Refresh file list": re-enumerate the current SAF folder to
     * pick up added/removed/renamed files, re-scanning contents if results are
     * already shown. No-op for the sample-data source (nothing to re-read). The
     * delta vs. the prior enumeration is surfaced as a banner (see [ScanUiState.delta]).
     */
    fun refresh() {
        if (sourceTreeUri == null) return
        reload(thenScanContents = _state.value.hasScanned, computeDelta = true)
    }

    /** Dismiss the delta banner. */
    fun clearDelta() = _state.update { it.copy(delta = null) }

    /**
     * Run the detection engine over every found document. Delegates to [reload]'s
     * per-file materialize→scan→delete loop when scanning a SAF source, so a scan
     * never holds more than one file's plaintext on disk. Sample data (a real cache
     * dir the process owns) is scanned in place.
     */
    fun scanContents() {
        // Captured HERE, not at completion: the whole point is to notice a reset that
        // happens in between.
        scanStartResetGeneration = insights.resetGeneration
        if (!guardDetectorsEnabled()) return
        if (deviceSession) {
            scanDevice()
            return
        }
        if (sourceTreeUri != null) {
            reload(thenScanContents = true)
            return
        }
        sampleRoot ?: return   // a direct/sample source must be selected
        val docs = _state.value.documents

        _state.update {
            it.copy(isDetecting = true, detectProgress = 0f, findingsByPath = emptyMap(),
                contentScanCompleted = false, wasCancelled = false,
                aiVerdicts = emptyMap(), aiUnchecked = emptySet(), verifyingAiPaths = emptySet())
        }
        val paths = docs.map { it.path }
        val checks = activeChecks()
        // Wall-clock start for the telemetry duration BUCKET (never sent as ms).
        val scanStartMillis = System.currentTimeMillis()

        scanJob?.cancel()
        scanJob = viewModelScope.launch {
            // Nothing scannable (empty folder, or only unsupported files). For a
            // one-tap Quick-Scan preset especially, this must NOT be a silent
            // dead-end: setting isDetecting true above then false here produces the
            // true→false completion edge, firing the "no sensitive data found"
            // confirmation instead of stranding the user on an empty list. Findings
            // stay empty (hasFindings=false), so nothing is recorded as a clean scan.
            if (docs.isEmpty()) {
                _state.update {
                    it.copy(isDetecting = false, contentScanCompleted = true,
                        // Finishing means nothing was stopped — see the same clear in
                        // reload(). Complete results never carry the stopped caveat.
                        wasCancelled = false)
                }
                // An empty scan is still a completed scan — reset the reminder clock so
                // scanning an empty folder counts as "you scanned" (parity with iOS).
                markScanCompleted()
                return@launch
            }
            runContentScan(paths, checks)
            _state.update {
                it.copy(isDetecting = false, contentScanCompleted = true,
                    // Finishing means nothing was stopped — see the same clear in
                    // reload(). Complete results never carry the stopped caveat.
                    wasCancelled = false)
            }
            recordCompletedScan()
            markScanCompleted()
            reportScanCompleted(startedAtMillis = scanStartMillis)
        }
    }

    // ---- Anonymous usage telemetry (SPEC §2.14) ----
    //
    // Everything below reports through the Telemetry choke point, whose API cannot
    // carry a free-form string — so no file name, path, masked shape, raw value or
    // engine error message can leave, by construction rather than by care. Counts are
    // bucketed there; durations become coarse buckets. All of it is a no-op unless a
    // build injected an App ID.
    //
    // Note these are deliberately INDEPENDENT of the save-scan-history opt-out:
    // that setting governs what is written to the device's Insights store, which is a
    // different question from anonymous aggregate counts (iOS says the same in its
    // Settings copy — "Anonymous usage statistics are unaffected"). They are also
    // independent of Insights' dedup: telemetry describes THIS scan.

    /**
     * Report the completed content scan. Called from both scan paths (the SAF
     * per-file pipeline in [reload] and the direct/sample path in [scanContents]),
     * after the state update, so the counts it reads are final.
     */
    private fun reportScanCompleted(startedAtMillis: Long) {
        if (!Telemetry.isActive) return   // avoid the derivation work when dormant
        val s = _state.value.let { st ->
            // Photo rows a device scan merged in are reported by their own photo event.
            st.copy(
                documents = st.documents.filterNot { isPhotoPath(it.path) },
                findingsByPath = st.findingsByPath.filterKeys { !isPhotoPath(it) },
            )
        }
        // Read the DISPLAYED totals so telemetry matches what the user was told
        // (these already respect hide-low-confidence, like every other surface).
        val findings = s.findingsByPath.values
        val high = findings.sumOf { it.high }
        val medium = findings.sumOf { it.medium }
        val low = findings.sumOf { it.low }
        val total = findings.sumOf { it.findingCount }
        val params = buildList {
            add(Telemetry.Param.Count(Telemetry.CountKey.FILES, s.documents.size))
            add(Telemetry.Param.Count(Telemetry.CountKey.FINDINGS, total))
            add(Telemetry.Param.Count(Telemetry.CountKey.HIGH, high))
            add(Telemetry.Param.Count(Telemetry.CountKey.MEDIUM, medium))
            add(Telemetry.Param.Count(Telemetry.CountKey.LOW, low))
            add(Telemetry.Param.Flag(Telemetry.FlagKey.HAD_FINDINGS, total > 0))
            add(
                Telemetry.Param.Flag(
                    Telemetry.FlagKey.FIRST_SCAN,
                    Telemetry.markFirstScanIfNeeded(getApplication()),
                ),
            )
            add(
                Telemetry.Param.Choose(
                    Telemetry.Choice.ScanDuration(
                        Telemetry.DurationBucket.ofMillis(System.currentTimeMillis() - startedAtMillis),
                    ),
                ),
            )
            add(
                Telemetry.Param.Choose(
                    Telemetry.Choice.TopBand(Telemetry.topBand(high = high, medium = medium, low = low)),
                ),
            )
            // Coarse file-type PRESENCE only (never per-type counts, which would map
            // footprint→type). Derived from extensions on-device.
            addAll(Telemetry.fileCategoryFlags(s.documents.map { it.ext }))
            // Breadth of detection — HOW MANY distinct validators fired, never WHICH.
            add(
                Telemetry.Param.Count(
                    Telemetry.CountKey.DISTINCT_VALIDATOR_TYPES,
                    Telemetry.distinctValidatorCount(findings),
                ),
            )
        }
        Telemetry.send(Telemetry.Event.FOLDER_SCAN_COMPLETED, params)
        // A file the engine could not decode is reported as an event only — never the
        // message, which can embed a path (iOS does the same).
        if (findings.any { it.error.isNotEmpty() } || s.accessErrors.isNotEmpty()) {
            Telemetry.send(Telemetry.Event.SCAN_ERROR)
        }
    }

    /**
     * Report a completed photo/OCR scan. Same shape as the folder event but keyed on
     * [Telemetry.CountKey.PHOTOS], and with no file-category flags (the category is
     * always "image", so a flag would carry no information).
     */
    private fun reportPhotoScanCompleted(
        findingsByPath: Map<String, FileFindings>,
        totalScanned: Int,
    ) {
        if (!Telemetry.isActive) return
        val files = findingsByPath.values
        val high = files.sumOf { it.high }
        val medium = files.sumOf { it.medium }
        val low = files.sumOf { it.low }
        val total = files.sumOf { it.findingCount }
        Telemetry.send(
            Telemetry.Event.PHOTO_SCAN_COMPLETED,
            listOf(
                Telemetry.Param.Count(Telemetry.CountKey.PHOTOS, totalScanned),
                Telemetry.Param.Count(Telemetry.CountKey.FINDINGS, total),
                Telemetry.Param.Count(Telemetry.CountKey.HIGH, high),
                Telemetry.Param.Count(Telemetry.CountKey.MEDIUM, medium),
                Telemetry.Param.Count(Telemetry.CountKey.LOW, low),
                Telemetry.Param.Flag(Telemetry.FlagKey.HAD_FINDINGS, total > 0),
                Telemetry.Param.Flag(
                    Telemetry.FlagKey.FIRST_SCAN,
                    Telemetry.markFirstScanIfNeeded(getApplication()),
                ),
                Telemetry.Param.Choose(
                    Telemetry.Choice.TopBand(Telemetry.topBand(high = high, medium = medium, low = low)),
                ),
                Telemetry.Param.Count(
                    Telemetry.CountKey.DISTINCT_VALIDATOR_TYPES,
                    Telemetry.distinctValidatorCount(files),
                ),
            ),
        )
    }

    /**
     * Emit `App.launched` once the two async inputs it needs have resolved: the
     * engine's validator list ([availableChecks], passed in) and the persisted
     * detector selection. iOS can send this synchronously in `App.init` because both
     * are available there; here the call is deferred rather than dropped so the two
     * platforms report the same parameters.
     */
    private suspend fun reportAppLaunched(availableChecks: List<String>) {
        if (!Telemetry.isActive) return
        val disabled = store.scanSettings.first().disabledChecks.size
        Telemetry.sendAppLaunchedOnce(
            getApplication(),
            listOf(
                Telemetry.Param.Flag(
                    Telemetry.FlagKey.FIRST_LAUNCH,
                    Telemetry.markFirstLaunchIfNeeded(getApplication()),
                ),
                Telemetry.Param.Choose(
                    Telemetry.Choice.AiCapability(
                        Telemetry.AICap.of(OnDeviceVerifier.capability(getApplication())),
                    ),
                ),
                // Config posture: coarse fraction of detectors enabled (is the ~19-
                // toggle surface under-used?). A bucket, never the exact combination.
                Telemetry.Param.Choose(
                    Telemetry.Choice.DetectorsEnabled(
                        Telemetry.FractionBucket.of(
                            enabled = (availableChecks.size - disabled).coerceAtLeast(0),
                            total = availableChecks.size,
                        ),
                    ),
                ),
            ),
        )
    }

    /**
     * Append the just-completed content scan to the persistent insights history,
     * deduplicating against prior scans of the same folder (only genuinely new
     * findings count as "new"). Records only masked shapes + counts — never raw
     * values — so nothing sensitive is persisted. A no-op if nothing has been
     * scanned. The folder identity is the SAF tree URI (or the sample-data root);
     * [folderLabel] supplies the display name, matching iOS's folderPath/folderName.
     */
    private fun recordCompletedScan(sessionId: String? = null) {
        // Respect the user's opt-out: with history off, nothing about the scan is
        // persisted (design guide §5). Findings still show for the current session.
        if (!settings.value.saveScanHistory) return
        val s = _state.value
        // Record only when the scan actually produced findings (hasFindings), NOT the
        // broader hasScanned (which is now also true for an all-files-fail scan): an
        // engine-failure scan has an empty findings map and must never be persisted as
        // a misleading "clean" record in Insights/Home. Preserves prior behavior.
        //
        // Photo rows a device scan merged in are not this folder's: they are recorded under
        // the photo location by recordPhotoPass, so they are left out of both the guard and
        // the record. Filed under the folder, they would double-count in Insights.
        val fileFindings = s.findingsByPath.filterKeys { !isPhotoPath(it) }
        if (fileFindings.isEmpty()) return
        // History was cleared while this scan was running. The user asked for these
        // records to be gone; completing a scan is not consent to bring them back.
        if (insights.resetGeneration != scanStartResetGeneration) return
        val folderPath = sourceTreeUri?.toString() ?: sampleRoot ?: return
        val folderName = folderLabel.ifBlank { s.folderName }
        val json = insights.recordScan(
            id = UUID.randomUUID().toString(),
            dateMillis = System.currentTimeMillis(),
            folderPath = folderPath,
            folderName = folderName,
            totalFiles = s.documents.count { !isPhotoPath(it.path) },
            findingsByPath = fileFindings,
            coverageKey = coverageKeyForScan(),
            // A session of one unless a device scan passed its own, stamped rather than left
            // empty so every record written from here on is self-describing.
            sessionId = sessionId ?: UUID.randomUUID().toString(),
        )
        _insightsRecords.value = insights.records
        // Persist off the main thread — scan completion shouldn't block the UI on I/O.
        // Refresh the home-screen widget AFTER the write lands (it reads that file),
        // so the widget reflects the new exposure instead of showing stale counts —
        // the Android analog of iOS's WidgetCenter.reloadAllTimelines() on scan.
        viewModelScope.launch {
            withContext(Dispatchers.IO) { insights.writeSnapshot(json) }
            refreshWidget()
        }
    }

    /**
     * Record a completed photo/OCR scan into Insights under the `photos://scan`
     * location (iOS parity), keyed by each finding's `photo:<hash>` content identity
     * so re-scanning the same images dedups. Respects the save-history opt-out.
     * [totalScanned] is the number of photos with extractable text (the "files"
     * count for this record). Masked shapes + counts only — no image, no OCR text,
     * no raw value is ever persisted.
     */
    /**
     * The photo screen runs its own scan loop, so it tells us when that begins — the
     * ViewModel cannot observe it otherwise, and without a start point there is nothing
     * to compare a later reset against.
     */
    fun notePhotoScanStarted() {
        scanStartResetGeneration = insights.resetGeneration
    }

    fun recordPhotoScan(
        findingsByPath: Map<String, FileFindings>,
        totalScanned: Int,
        photoRefs: Map<String, PhotoRef> = emptyMap(),
    ) {
        // Telemetry first, and OUTSIDE both guards below: a photo scan that found
        // nothing is a completed scan worth counting (and is the interesting case for
        // "does photo scanning pay off?"), and anonymous counts are independent of the
        // save-history opt-out. No image, OCR text, or value can be expressed here.
        reportPhotoScanCompleted(findingsByPath, totalScanned)
        if (!settings.value.saveScanHistory) return
        // A photo scan that found NOTHING is recorded, and that is the point. PhotoScanner
        // only returns photos that had findings, so an empty map here is the CLEAN result —
        // not the "everything failed" case the folder path guards against (there, a clean
        // file still produces its own zero-findings entry, so an empty map really does mean
        // nothing was examined). Skipping it left the previous, worse photo record as the
        // only one for this location: the user deleted the flagged screenshots, re-scanned,
        // saw a clean screen — and Insights, Home and the widget went on showing the old
        // photo findings forever, because nothing ever superseded them. `scanned > 0` is the
        // real precondition: it says at least one photo was actually read.
        if (totalScanned <= 0) return
        // Same reset guard as the folder path — see recordCompletedScan.
        if (insights.resetGeneration != scanStartResetGeneration) return
        val json = insights.recordScan(
            id = UUID.randomUUID().toString(),
            dateMillis = System.currentTimeMillis(),
            folderPath = PhotoScanner.INSIGHTS_FOLDER_PATH,
            folderName = "Photos",
            totalFiles = totalScanned,
            findingsByPath = findingsByPath,
            coverageKey = coverageKeyForScan(),
            sessionId = UUID.randomUUID().toString(),
            photoRefs = photoRefs,
        )
        _insightsRecords.value = insights.records
        viewModelScope.launch { withContext(Dispatchers.IO) { insights.writeSnapshot(json) } }
    }

    /** Clear all persistent scan history (Insights "Reset History"). */
    fun resetInsights() {
        val json = insights.reset()
        _insightsRecords.value = insights.records
        viewModelScope.launch {
            withContext(Dispatchers.IO) { insights.writeSnapshot(json) }
            // Widget must stop showing the pre-clear exposure (iOS clears its widget
            // data + reloads on Reset History too).
            refreshWidget()
        }
    }

    /**
     * Re-render the home-screen widget from the freshly-persisted history. Best-effort
     * and swallowed on failure (no widget placed, or the host is unavailable) so it can
     * never surface as a user-facing error. Also re-provides the relative-time label,
     * which Glance bakes in at composition (a static RemoteViews, not a self-ticking
     * clock), so "3d ago" stays honest after a scan.
     */
    private suspend fun refreshWidget() {
        runCatching { ScanWidget().updateAll(getApplication()) }
    }

    /**
     * Reset the current scan session to its initial state (Dashboard "Reset"): drops
     * findings, documents, skips, and the folder selection, and wipes the scratch
     * mirror. Persistent insights history is left intact. The user's files are never
     * touched. Also releases any standing SAF grant so no access lingers.
     */
    fun resetScan() {
        deviceSession = false
        scanJob?.cancel()
        reloadJob?.cancel()
        photoResults.clear()
        photoSources.clear()
        treeLabelByCachePath = emptyMap()
        // Releases the session's folder only if it is not a remembered one. Reset clears the
        // results on screen; the remembered folders are managed in Settings, and dropping
        // them here would quietly empty the list Scan My Device covers.
        val remembered = _rememberedFolders.value.map { it.uri }
        sourceTreeUri?.takeIf { it.toString() !in remembered }?.let { releasePersistedGrant(it) }
        sourceTreeUri = null
        sampleRoot = null
        folderLabel = ""
        entries = emptyList()
        entryByCachePath = emptyMap()
        importer.clearMirror()
        _state.value = ScanUiState()
    }

    /**
     * Where the row at [path] came from and what can be drawn of it: the place in words,
     * and handles to the photo(s) or the document. Null for a path this session does not
     * know. Handles only; nothing here reads a byte (FindingPreview does, while revealed).
     */
    fun sourceOf(path: String): RowSource? {
        if (isPhotoPath(path)) {
            val src = photoSources[path] ?: return null
            return RowSource(place = src.place, pictures = src.uris, fileNames = src.names)
        }
        val name = _state.value.findingsByPath[path]?.name ?: path.displaySafeFileName
        entryByCachePath[path]?.let { entry ->
            val root = treeLabelByCachePath[path] ?: folderLabel
            return RowSource(
                place = FindingSource.folderBreadcrumb(root, entry.folders),
                document = DocumentRef(name = entry.displayName, uri = entry.uri),
            )
        }
        // A real path: Deep scan's direct roots, or sample data in the app's own cache.
        return RowSource(
            place = FindingSource.directPathBreadcrumb(path),
            document = DocumentRef(name = name, file = java.io.File(path)),
        )
    }

    /**
     * Re-scan a single file with raw values revealed (fetched on demand only). For
     * a SAF source the file is re-materialized just for this scan and deleted
     * immediately after, so revealed content is never left on disk.
     */
    fun revealValues(path: String) {
        // Event only — never WHAT was revealed, which file, or how many values.
        Telemetry.send(Telemetry.Event.REVEAL_USED)
        val checks = activeChecks()
        val entry = entryByCachePath[path]
        // Mark this file as revealing so the detail screen shows a loading spinner
        // on its toggle while the re-scan (which re-reads bytes) is in flight.
        _state.update { it.copy(revealingPaths = it.revealingPaths + path) }
        viewModelScope.launch {
            val r = withContext(Dispatchers.IO) {
                if (isPhotoPath(path)) {
                    // A photo merged in by a device scan: re-scan its cached OCR text, never a
                    // second OCR (that would drift and break the positional finding match).
                    // Gone after a background, like every other plaintext-derived value.
                    val photo = photoResults[path] ?: return@withContext null
                    photoScanner.reveal(photo, checks)?.let { photo.findings.copy(findings = it) }
                } else if (entry != null) {
                    // SAF: re-materialize this one file, scan, delete.
                    val local = importer.importOne(entry) ?: return@withContext null
                    try {
                        Scanner.scan(listOf(local), checks, showMatch = true).firstOrNull()
                            ?.copy(path = entry.cachePath, name = entry.displayName)
                    } finally {
                        importer.deleteMirror(local)
                    }
                } else {
                    // Sample data lives at a real path already.
                    Scanner.scan(listOf(path), checks, showMatch = true).firstOrNull()
                }
            }
            _state.update {
                val nextRevealing = it.revealingPaths - path
                if (r == null && isPhotoPath(path)) {
                    return@update it.copy(
                        revealingPaths = nextRevealing,
                        errorMessage = "Couldn't reveal values for this photo. Its text is " +
                            "cleared when the app goes to the background. Scan again, then try " +
                            "revealing.",
                    )
                }
                if (r == null) {
                    // Reveal failed (file unreadable/moved). Say so — the UI must
                    // never keep asserting values were revealed when they weren't.
                    return@update it.copy(
                        revealingPaths = nextRevealing,
                        errorMessage = "Couldn't read “${entry?.displayName ?: path.displaySafeFileName}” " +
                            "to reveal values. The file may have moved or changed — try rescanning.",
                    )
                }
                val next = LinkedHashMap(it.findingsByPath)
                next[path] = r
                it.copy(findingsByPath = next, revealingPaths = nextRevealing)
            }
        }
    }

    // MARK: - On-device AI second opinion (SPEC §2.13)

    /**
     * Run the on-device AI second opinion over the REVEALED findings of [path]
     * (identified by [findingIds] — masked values are never sent). Advisory +
     * RAISE-ONLY: verdicts are stored in [ScanUiState.aiVerdicts] and applied as a
     * PURE DISPLAY TRANSFORM ([ScanUiState.effectiveFindings]) — findingsByPath is
     * NEVER mutated, so a stale or dropped verdict can only ever *raise* a band, never
     * lower one (the fail-safe asymmetry, matching iOS). A revealed finding that gets
     * no verdict is marked "unchecked". No-op if AI is unavailable/off.
     */
    fun verifyWithAI(path: String, findingIds: Set<String>) {
        val file = _state.value.findingsByPath[path] ?: return
        _state.update { it.copy(verifyingAiPaths = it.verifyingAiPaths + path) }
        viewModelScope.launch {
            // Resolve the verifier off the main thread (capability check suspends).
            val verifier = withContext(Dispatchers.IO) {
                AIVerifier.make(getApplication(), settings.value.aiSecondOpinionEnabled)
            }
            val inputs = file.findings.filter { it.matchText.isNotEmpty() && it.id in findingIds }.map { f ->
                FindingInput(
                    // The verdict map is keyed by this, so it must be file-qualified.
                    // The SELECTION set (findingIds, above) stays unqualified because it
                    // is already scoped to this one path by the caller.
                    id = f.qualifiedId(path), type = f.type,
                    detectorDescription = ValidatorLabels.singular(f.type),
                    rawValue = f.matchText, engineVerdict = f.verdict,
                    engineRationale = f.rationale,
                    contextBefore = f.contextBefore, contextAfter = f.contextAfter,
                    // Always judge against the ENGINE band (findingsByPath is never
                    // mutated, so f.confidence IS the engine band) — re-checks are idempotent.
                    engineConfidence = f.confidence,
                )
            }
            if (verifier == null || inputs.isEmpty()) {
                _state.update { it.copy(verifyingAiPaths = it.verifyingAiPaths - path) }
                return@launch
            }
            val verdicts = withContext(Dispatchers.IO) { verifier.verify(inputs) }
            _state.update { s ->
                // If results were replaced (rescan) or dropped (background) while the
                // verify was in flight, the file/findings may be gone — only apply
                // verdicts for findings that still exist, so a stale verdict can never
                // attach to a fresh finding. (Pure transform means even a leaked
                // verdict could only raise, but we keep it clean anyway.)
                val liveIds = s.findingsByPath[path]?.findings
                    ?.map { it.qualifiedId(path) }?.toSet() ?: emptySet()
                val nextVerdicts = HashMap(s.aiVerdicts)
                val nextUnchecked = HashSet(s.aiUnchecked)
                for (input in inputs) {
                    if (input.id !in liveIds) continue
                    val v = verdicts[input.id]
                    if (v != null) { nextVerdicts[input.id] = v; nextUnchecked.remove(input.id) }
                    else nextUnchecked.add(input.id)
                }
                s.copy(aiVerdicts = nextVerdicts, aiUnchecked = nextUnchecked,
                    verifyingAiPaths = s.verifyingAiPaths - path)
            }
            // Directional impact (aggregate, sensitive-tier bucketed counts only): is
            // the AI catching under-scored risk, or mostly agreeing? Never per-finding,
            // never combined with type/band, never the model's reason text.
            //
            // aiDownRanked is reported as a constant 0 rather than omitted: Android's
            // verdict model is RAISE-ONLY (AIVerdict has no didDownRank — LIKELY_TEST
            // deliberately does not lower a band), so the true value is always zero.
            // Sending it keeps the parameter set identical to iOS's, so one dashboard
            // can compare platforms without a missing series, and makes the raise-only
            // invariant externally visible: a non-zero value here would mean the
            // asymmetry had been broken.
            if (Telemetry.isActive) {
                var up = 0
                var unchanged = 0
                for (input in inputs) {
                    val v = verdicts[input.id] ?: continue
                    if (v.didUpRank) up++ else unchanged++
                }
                Telemetry.send(
                    Telemetry.Event.AI_SECOND_OPINION_USED,
                    listOf(
                        Telemetry.Param.Count(Telemetry.CountKey.FINDINGS, inputs.size),
                        Telemetry.Param.Count(Telemetry.CountKey.AI_UP_RANKED, up),
                        Telemetry.Param.Count(Telemetry.CountKey.AI_DOWN_RANKED, 0),
                        Telemetry.Param.Count(Telemetry.CountKey.AI_UNCHANGED, unchanged),
                    ),
                )
            }
            syncEffectiveToInsights()
        }
    }

    /**
     * Undo one finding's AI adjustment (drop the verdict → engine band shows again).
     * [findingId] is a [Finding.qualifiedId], which is what the row hands back.
     */
    fun clearAiVerdict(findingId: String) {
        _state.update { s ->
            s.copy(aiVerdicts = s.aiVerdicts - findingId, aiUnchecked = s.aiUnchecked - findingId)
        }
        syncEffectiveToInsights()
    }

    /**
     * Drop all AI verdicts (re-mask / background / results replaced). Because verdicts
     * are a pure display overlay (findingsByPath is never mutated), this simply removes
     * them — the displayed bands revert to the engine's with no snapshot to restore.
     * A hygiene drop deliberately does NOT rewrite persisted Insights (only an explicit
     * Undo does — the drop-vs-undo distinction, matching iOS).
     */
    private fun clearAllAiVerdicts() {
        _state.update { s ->
            s.copy(aiVerdicts = emptyMap(), aiUnchecked = emptySet(), verifyingAiPaths = emptySet())
        }
    }

    /**
     * Push the AI-adjusted (effective) H/M/L for the current scan into the persisted
     * Insights record, so history matches the dashboard after an AI adjustment. Only
     * on an explicit verify/undo — never on a hygiene drop — mirroring iOS. No-op if
     * history is off or nothing is recorded for the current folder. Counts come from
     * the EFFECTIVE (verdict-adjusted) findings, computed as a pure transform.
     */
    private fun syncEffectiveToInsights() {
        if (!settings.value.saveScanHistory) return
        val folderPath = sourceTreeUri?.toString() ?: sampleRoot ?: return
        val s = _state.value
        val effective = s.findingsByPath.values.flatMap { s.effectiveConfidenceOf(it.path, it.findings) }
        val high = effective.count { it == Confidence.HIGH }
        val medium = effective.count { it == Confidence.MEDIUM }
        val low = effective.count { it == Confidence.LOW }
        val json = insights.applyEffectiveConfidence(folderPath, high, medium, low) ?: return
        _insightsRecords.value = insights.records
        viewModelScope.launch { withContext(Dispatchers.IO) { insights.writeSnapshot(json) } }
    }

    /**
     * Scan [paths] in chunks, publishing findings into state as they land.
     *
     * Factored out so the single-source and device-scan passes share ONE scan loop. Two copies
     * of a loop that publishes partial results is how the two paths would drift on the things
     * that matter here — the incremental publish (which is what makes a cancel keep what it
     * found) and the progress denominator.
     */
    private suspend fun runContentScan(paths: List<String>, checks: List<String>) {
        val collected = LinkedHashMap<String, FileFindings>()
        var done = 0
        paths.chunked(4).forEach { chunk ->
            val results = withContext(Dispatchers.IO) { Scanner.scan(chunk, checks) }
            for (r in results) collected[r.path] = r
            done += chunk.size
            val snapshot = collected.toMap()
            _state.update {
                it.copy(detectProgress = done.toFloat() / paths.size, findingsByPath = snapshot)
            }
        }
    }

    /**
     * Scan every source in one session: find across all of them, scan the union once, then
     * record ONE Insights entry per location.
     *
     * The reason this is not a loop over [selectDirectPath] is that every existing entry point
     * REPLACES the session — it clears findingsByPath and overwrites documents before it finds —
     * so a second folder would erase the first, fire the completion side effects N times, and
     * write N Insights rows for a single user action. One begin, N sources, one completion.
     */
    /**
     * The SAF folders a device scan reads: every remembered folder, plus the session's own
     * folder when it is not one of them (remembering off, or picked before it was turned on).
     *
     * Read from the sources themselves, never from the session's display name: a device
     * session labels itself "This device" or "Photos" without being a folder, and treating that
     * label as a folder made the card claim "Covers Photos and Photos".
     */
    fun deviceTrees(): List<RememberedFolder> {
        val remembered = _rememberedFolders.value
        val current = sourceTreeUri?.toString()
            ?.takeIf { uri -> remembered.none { it.uri == uri } }
            ?.let { RememberedFolder(it, folderLabel.ifBlank { folderLabelFor(it) }, primaryPathOf(it)) }
        return remembered + listOfNotNull(current)
    }

    fun scanDevice() {
        // Re-planned HERE rather than taking the card's plan as an argument: All-files access and
        // photo access are both changed in the system Settings app, so the plan the card
        // composed with may already be stale — it could name a source the app can no longer
        // read, or omit one it now can.
        val plan = DeviceScanPlanner.plan(
            deepScanGranted = DeepScanAccess.isGranted() && settings.value.deepScanEnabled,
            directPathFor = { it.directPath() },
            rememberedTrees = deviceTrees(),
            photoAccess = PhotoLibraryAccess.current(getApplication()),
        )
        if (plan.sources.isEmpty()) return
        if (!guardDetectorsEnabled()) return
        // Captured at the START, like every other record path: the point is to notice a
        // "Clear History" that happens while this is running.
        scanStartResetGeneration = insights.resetGeneration
        photoResults.clear()
        photoSources.clear()
        treeLabelByCachePath = emptyMap()
        deviceSession = true
        val withPhotos = plan.sources.any { it.isPhotoLibrary }
        val roots = plan.sources.filter { it.directPath != null }
        val trees = plan.sources.filter { it.treeUri != null }
        // ONE id across every location this session writes, so Home can show "your latest scan"
        // as the session rather than as whichever location happened to be recorded last.
        val session = UUID.randomUUID().toString()

        val sessionLabel = plan.sources.singleOrNull()?.label ?: DEVICE_SCAN_LABEL
        // The session is the device, not one folder: Refresh (which re-reads sourceTreeUri) is
        // off, and Rescan re-runs this (see deviceSession).
        sourceTreeUri = null
        sampleRoot = null
        folderLabel = sessionLabel
        _state.update {
            it.copy(
                isScanning = true, errorMessage = null, accessErrors = emptyList(),
                folderName = sessionLabel, hasFolder = true,
                // Pull-to-refresh re-enumerates a single SAF tree; it has no meaning for a
                // multi-root session, and offering it would re-run only part of the scan.
                canRefresh = false,
                documents = emptyList(), skippedFiles = emptyList(), totalFiles = 0, skipped = 0,
                findingsByPath = emptyMap(), contentScanCompleted = false, delta = null,
                // Session-scoped: cleared once here, at the session's start, and never by an
                // individual source finishing.
                wasCancelled = false,
                aiVerdicts = emptyMap(), aiUnchecked = emptySet(), verifyingAiPaths = emptySet(),
            )
        }

        val recursive = settings.value.recursive
        val includeHidden = settings.value.includeHidden
        val checks = activeChecks()
        val startedAt = System.currentTimeMillis()

        scanJob?.cancel()
        reloadJob?.cancel()
        reloadJob = viewModelScope.launch {
            // Keyed by path so two roots that somehow overlap contribute a file once, not
            // twice — a duplicated document would double-count in every Dashboard tier.
            val docs = LinkedHashMap<String, FoundDocument>()
            val skipped = mutableListOf<SkippedFile>()
            val errors = mutableListOf<String>()
            fun publish() = _state.update { st ->
                st.copy(
                    documents = docs.values.toList().sortedByNameInsensitive { it.name },
                    skippedFiles = skipped.sortedByNameInsensitive { it.name },
                    totalFiles = docs.size + skipped.size,
                    skipped = skipped.size,
                    accessErrors = errors.toList(),
                )
            }
            for (src in roots) {
                // Per source, before its work: stopping must not pay for another whole folder
                // walk. Cancelling here keeps every source already found.
                currentCoroutineContext().ensureActive()
                val found = withContext(Dispatchers.IO) {
                    DocumentFinder.find(src.directPath!!, recursive, includeHidden)
                }
                found.documents.forEach { docs[it.path] = it }
                skipped += found.skippedFiles
                errors += found.errors
                publish()
            }

            val paths = docs.keys.toList()
            _state.update { it.copy(isScanning = false, isDetecting = true, detectProgress = 0f) }
            // An empty walk skips the content pass but not the folders or photos: a phone whose
            // Deep-scan roots hold nothing scannable can still have a screenshot of a password.
            if (paths.isNotEmpty()) runContentScan(paths, checks)

            // Remembered folders, after the direct roots: walked, materialized, scanned and
            // deleted one file at a time, the same per-file step a single folder uses. Each
            // file's findings are MERGED into what is already on screen and published as they
            // land, so a cancel keeps everything found so far. Which folder each file came from
            // is kept for its Insights record.
            val treeOfPath = HashMap<String, DeviceScanSource>()
            if (trees.isNotEmpty()) {
                importLock.withLock {
                    withContext(Dispatchers.IO) { importer.clearMirror() }
                    val allEntries = mutableListOf<SafImporter.Entry>()
                    for (tree in trees) {
                        currentCoroutineContext().ensureActive()
                        val uri = Uri.parse(tree.treeUri!!)
                        val discovered = withContext(Dispatchers.IO) {
                            runCatching {
                                importer.enumerate(uri, recursive, includeHidden, treeSubdir(tree.treeUri))
                            }
                        }.getOrElse { e ->
                            if (e is kotlinx.coroutines.CancellationException) throw e
                            // The grant is gone (revoked in system settings, or the folder was
                            // removed). Said, not skipped: a silent gap would read as clean.
                            errors += "${tree.label}: access was removed — pick the folder again"
                            publish()
                            emptyList()
                        }
                        discovered.forEach { treeOfPath[it.cachePath] = tree }
                        allEntries += discovered
                    }
                    // Kept for Reveal, which re-materializes one file by its cache path.
                    entries = allEntries
                    entryByCachePath = allEntries.associateBy { it.cachePath }
                    treeLabelByCachePath = treeOfPath.mapValues { it.value.label }
                    allEntries.forEachIndexed { i, entry ->
                        val perFile = withContext(Dispatchers.IO) {
                            materializeAndScan(entry, scanNow = true, checks)
                        }
                        perFile.doc?.let { docs[it.path] = it }
                        perFile.skip?.let { skipped += it }
                        perFile.error?.let { errors += it }
                        publish()
                        _state.update { st ->
                            st.copy(
                                findingsByPath = perFile.finding
                                    ?.let { st.findingsByPath + (entry.cachePath to it) }
                                    ?: st.findingsByPath,
                                detectProgress = (i + 1f) / allEntries.size,
                            )
                        }
                    }
                }
            }

            val photos = if (withPhotos) runPhotoPass(checks) else null
            _state.update {
                it.copy(isDetecting = false, contentScanCompleted = true, wasCancelled = false)
            }
            // Nothing scannable anywhere is still a completed scan, so the true→false edge
            // fires and the user is not stranded. Each record path below carries its own
            // "contributed nothing" guard, so no location's history is overwritten with a zero.
            recordDeviceScan(roots, session)
            recordTreeSlices(trees, treeOfPath, session)
            photos?.let { recordPhotoPass(it, session) }
            markScanCompleted()
            if (docs.isNotEmpty()) reportScanCompleted(startedAtMillis = startedAt)
        }
    }

    /**
     * Record each remembered folder a device scan read as its own Insights location, keyed by
     * the folder's URI exactly as a scan of that folder alone records it, so either kind of
     * scan supersedes the other and new/cleaned-up findings are diffed against the same
     * history. File paths are recorded in the single-folder layout for the same reason.
     *
     * Same precondition as [recordDeviceScan]: a folder that contributed nothing is not
     * recorded, so an unreadable folder cannot zero out its own exposure.
     */
    private fun recordTreeSlices(
        trees: List<DeviceScanSource>,
        treeOfPath: Map<String, DeviceScanSource>,
        session: String,
    ) {
        if (!settings.value.saveScanHistory) return
        if (insights.resetGeneration != scanStartResetGeneration) return
        val s = _state.value
        val coverage = coverageKeyForScan()
        var json: String? = null
        for (tree in trees) {
            val subdir = treeSubdir(tree.treeUri!!)
            val slice = s.findingsByPath.filterKeys { treeOfPath[it] == tree }
                .entries.associate { (path, f) ->
                    val single = importer.singleTreePath(path, subdir)
                    single to f.copy(path = single)
                }
            if (slice.isEmpty()) continue
            json = insights.recordScan(
                id = UUID.randomUUID().toString(),
                dateMillis = System.currentTimeMillis(),
                folderPath = tree.treeUri,
                folderName = tree.label,
                totalFiles = s.documents.count { treeOfPath[it.path] == tree },
                findingsByPath = slice,
                coverageKey = coverage,
                sessionId = session,
            )
        }
        if (json == null) return
        _insightsRecords.value = insights.records
        viewModelScope.launch {
            withContext(Dispatchers.IO) { insights.writeSnapshot(json) }
            refreshWidget()
        }
    }

    /**
     * The device scan's photo pass: OCR the newest photos the app may read and merge them into
     * the session, so one scan produces one answer instead of a second results screen.
     *
     * Runs inside the caller's job, so the caller's cancel stops it per photo and the partial
     * results stay (published as each photo lands). Returns null when there was nothing to
     * read. The rows it adds are `photo:<hash>`-keyed, content-addressed like the Photos
     * screen's, so the same photo merged twice cannot grow anything.
     */
    private suspend fun runPhotoPass(
        checks: List<String>,
        // Given: exactly these photos (a history link). Null: the newest the app may read.
        only: List<Uri>? = null,
    ): PhotoScanner.ScanOutcome? {
        val app = getApplication<Application>()
        // 0 is the "All photos" choice in Settings; recentImages reads it as "none".
        val limit = settings.value.photoScanLimit.let { if (it <= 0) Int.MAX_VALUE else it }
        val uris = only ?: withContext(Dispatchers.IO) { PhotoLibraryAccess.recentImages(app, limit) }
        if (uris.isEmpty()) return null
        _state.update {
            it.copy(
                isScanning = false, isDetecting = true,
                photoProgress = PhotoPassProgress(done = 0, total = uris.size),
                // The session now spans more than the folder it started from. Refresh would
                // re-run the folder alone and drop the photos, so it is off for this session.
                folderName = if (it.documents.isEmpty()) it.folderName else DEVICE_SCAN_LABEL,
                canRefresh = false,
            )
        }
        try {
            val outcome = photoScanner.scan(uris, checks) { p -> mergePhotoProgress(p) }
            val missed = outcome.unreadable + outcome.scanFailed
            if (missed > 0) {
                // On the same channel as an unreadable file, so the Dashboard's partial-results
                // warning covers it: an unread photo is unknown, not clean.
                _state.update {
                    it.copy(
                        accessErrors = it.accessErrors +
                            "$missed of ${uris.size} photos could not be read, so they were not scanned",
                    )
                }
            }
            reportPhotoScanCompleted(
                outcome.results.associate { it.findings.path to it.findings },
                outcome.scanned,
            )
            return outcome
        } finally {
            _state.update { it.copy(photoProgress = null) }
        }
    }

    /** Fold one photo's result into the session's documents and findings. */
    private fun mergePhotoProgress(p: PhotoScanner.Progress) {
        val (path, label, findings) = when {
            p.result != null -> {
                photoResults[p.result.findings.path] = p.result
                p.result.uri?.let { uri ->
                    val add = PhotoSources(listOf(uri), p.result.place, listOfNotNull(p.result.fileName))
                    photoSources.merge(p.result.findings.path, add) { old, new ->
                        if (uri in old.uris) old
                        else PhotoSources(old.uris + new.uris, old.place ?: new.place, old.names + new.names)
                    }
                }
                Triple(p.result.findings.path, p.result.label, p.result.findings)
            }
            // A clean photo is a real row, the way a clean file is: it counts as scanned, and
            // its zero-findings entry is what lets the record supersede an older, worse one.
            p.cleanPhoto != null -> Triple(
                p.cleanPhoto.identity, p.cleanPhoto.label,
                FileFindings(
                    path = p.cleanPhoto.identity, name = p.cleanPhoto.label, findingCount = 0,
                    high = 0, medium = 0, low = 0, incomplete = false, error = "",
                    findings = emptyList(),
                ),
            )
            else -> null
        } ?: run {
            _state.update { it.copy(photoProgress = PhotoPassProgress(p.done, p.total)) }
            return
        }
        _state.update { st ->
            val docs = if (st.documents.any { it.path == path }) st.documents else
                (st.documents + FoundDocument(path, label, ext = "photo", size = 0, sizeHuman = "—"))
                    .sortedByNameInsensitive { it.name }
            st.copy(
                documents = docs,
                totalFiles = docs.size + st.skippedFiles.size,
                findingsByPath = LinkedHashMap(st.findingsByPath).apply { put(path, findings) },
                photoProgress = PhotoPassProgress(p.done, p.total),
            )
        }
    }

    /**
     * Record a device scan's photo pass under the photo location, in the device session.
     *
     * The same location the Photos screen records under, so either scan supersedes the other.
     * Recorded even when clean — that is the record that replaces a worse one — but only when
     * at least one photo was actually read, the same precondition as [recordPhotoScan].
     */
    private fun recordPhotoPass(outcome: PhotoScanner.ScanOutcome, session: String) {
        if (!settings.value.saveScanHistory) return
        if (outcome.scanned <= 0) return
        if (insights.resetGeneration != scanStartResetGeneration) return
        val json = insights.recordScan(
            id = UUID.randomUUID().toString(),
            dateMillis = System.currentTimeMillis(),
            folderPath = PhotoScanner.INSIGHTS_FOLDER_PATH,
            folderName = PHOTOS_LABEL,
            totalFiles = outcome.scanned,
            findingsByPath = outcome.results.associate { it.findings.path to it.findings },
            coverageKey = coverageKeyForScan(),
            sessionId = session,
            photoRefs = PhotoScanner.refsOf(outcome.results),
        )
        _insightsRecords.value = insights.records
        viewModelScope.launch {
            withContext(Dispatchers.IO) { insights.writeSnapshot(json) }
            refreshWidget()
        }
    }

    /**
     * Record a finished device scan as ONE Insights entry per location.
     *
     * Per location, not one merged row, because the whole of Insights is keyed on
     * `folderPath`: [InsightsMath.latestPerLocation] sums locations, and new/remediated
     * findings are diffed against the previous scan OF THE SAME LOCATION. A single merged row
     * would make every device scan its own new "location" and never dedup against anything.
     *
     * THE PRECONDITION, and the reason this is not a loop with a global guard: a location that
     * contributed NOTHING is not recorded at all. The two single-source record paths each carry
     * their own version of this — `recordCompletedScan` returns early on an empty findings map,
     * `recordPhotoScan` on nothing having been read — and a merged predicate over the whole
     * session would lose it. What that costs is concrete: scan Downloads and find 74 findings,
     * then run a device scan on a phone where Downloads has since been removed or turned
     * unreadable, and Downloads would get a fresh record with zero findings. `latestPerLocation`
     * treats the newest record as the current truth, so active exposure would drop to zero and
     * the app would report a clean device while the data sat there untouched.
     */
    private fun recordDeviceScan(roots: List<DeviceScanSource>, session: String) {
        if (!settings.value.saveScanHistory) return
        // History was cleared while this ran. Completing a scan is not consent to bring it back.
        if (insights.resetGeneration != scanStartResetGeneration) return
        val s = _state.value
        val coverage = coverageKeyForScan()
        // Longest prefix wins, so a root nested inside another attributes its files to the
        // deeper one instead of both. The default set does not nest; a future one might.
        val byDepth = roots.sortedByDescending { it.directPath!!.length }
        fun rootFor(path: String): DeviceScanSource? =
            byDepth.firstOrNull { path.startsWith(it.directPath!!.trimEnd('/') + "/") }

        val findingsByRoot = s.findingsByPath.entries.groupBy { rootFor(it.key) }
        val filesByRoot = s.documents.groupingBy { rootFor(it.path) }.eachCount()
        var json: String? = null
        for (root in roots) {
            val slice = findingsByRoot[root]?.associate { it.key to it.value } ?: continue
            // See the KDoc: no slice means this location was never examined in this session, so
            // its previous record stands rather than being superseded by a zero.
            if (slice.isEmpty()) continue
            json = insights.recordScan(
                id = UUID.randomUUID().toString(),
                dateMillis = System.currentTimeMillis(),
                folderPath = root.directPath!!,
                folderName = root.label,
                totalFiles = filesByRoot[root] ?: slice.size,
                findingsByPath = slice,
                coverageKey = coverage,
                sessionId = session,
            )
        }
        if (json == null) return
        _insightsRecords.value = insights.records
        viewModelScope.launch {
            withContext(Dispatchers.IO) { insights.writeSnapshot(json) }
            refreshWidget()
        }
    }

    /**
     * Cancel any in-flight find/scan, keeping whatever partial results have already
     * been published. The user stays in control of long operations (design guide §2);
     * jobs were already cancellable internally — this exposes it.
     *
     * Keeping the partial results is what makes [ScanUiState.wasCancelled] necessary:
     * see its comment. Note it is published in the SAME emission as `isDetecting =
     * false`, so the composition that observes the completion edge also observes WHY it
     * happened — there is no snapshot in which a stopped scan looks like a finished one.
     *
     * Almost nothing can write state after this: every loop iteration in [reload] and
     * [scanContents] publishes only after a `withContext`, which throws on resume once
     * cancelled, so a cancelled scan does not go on to set `contentScanCompleted` or
     * record itself. The one exception is a cancel arriving after the LAST file, with no
     * suspension point left to observe it — that run really did finish, and its
     * completion update clears the flag again for exactly that reason.
     */
    fun cancelScan() {
        scanJob?.cancel()
        reloadJob?.cancel()
        _state.update { it.copy(isScanning = false, isDetecting = false, wasCancelled = true) }
        // Event only. Cancellation is a UX signal (are scans too slow to sit through?)
        // and carries nothing about the folder or the partial results.
        Telemetry.send(Telemetry.Event.SCAN_CANCELLED)
    }

    /**
     * Re-mask a revealed file: drop its raw matchText back out of state so a
     * revealed secret is not retained in memory after the user hides it or leaves
     * the detail screen. The masked shape is preserved from the existing finding.
     */
    fun maskValues(path: String) {
        _state.update { st ->
            // Also stop treating this file as "revealing": if the user hides (or
            // leaves) before the reveal fetch lands, no stale spinner should remain.
            val revealing = st.revealingPaths - path
            val current = st.findingsByPath[path] ?: return@update st.copy(revealingPaths = revealing)
            if (current.findings.none { it.matchText.isNotEmpty() }) {
                return@update st.copy(revealingPaths = revealing)
            }
            // Drop matchText AND the surrounding context (same sensitivity) so no
            // raw file text is retained in memory after re-masking.
            val remasked = current.copy(
                findings = current.findings.map { it.copy(matchText = "", contextBefore = "", contextAfter = "") },
            )
            val next = LinkedHashMap(st.findingsByPath)
            next[path] = remasked
            st.copy(findingsByPath = next, revealingPaths = revealing)
        }
    }

    /** A removal that can be undone: enough state to restore the row exactly. */
    class RemovedDocs internal constructor(
        internal val docs: List<FoundDocument>,
        internal val findings: Map<String, FileFindings>,
        internal val entries: List<SafImporter.Entry>,
    )

    /**
     * Remove the given documents from the scan session, returning an undo token.
     *
     * On Android the engine only ever sees a transient cache copy that is already
     * deleted after each file is scanned, so there is no persistent copy to remove
     * here — this drops the document (and any revealed values) from the session and
     * forgets its SAF entry so a rescan won't re-list it. The user's original file
     * in its source location is never touched. Reversible via [restore] (the UI
     * offers an Undo snackbar) — nothing is destroyed, so undo is a pure re-insert.
     */
    fun delete(docs: List<FoundDocument>): RemovedDocs {
        val deleted = docs.map { it.path }.toSet()
        val removedFindings = _state.value.findingsByPath.filterKeys { it in deleted }
        val removedEntries = entries.filter { it.cachePath in deleted }
        if (deleted.isNotEmpty()) {
            entries = entries.filterNot { it.cachePath in deleted }
            entryByCachePath = entryByCachePath.filterKeys { it !in deleted }
            _state.update {
                it.copy(
                    documents = it.documents.filterNot { d -> d.path in deleted },
                    findingsByPath = it.findingsByPath.filterKeys { k -> k !in deleted },
                )
            }
        }
        return RemovedDocs(docs, removedFindings, removedEntries)
    }

    /** Undo a [delete]: re-insert the removed documents, findings, and SAF entries. */
    fun restore(removed: RemovedDocs) {
        if (removed.docs.isEmpty()) return
        entries = (entries + removed.entries).distinctBy { it.cachePath }
        entryByCachePath = entries.associateBy { it.cachePath }
        _state.update {
            // Re-insert then re-sort by name so the row lands back where it belongs.
            val docs = (it.documents + removed.docs)
                .distinctBy { d -> d.path }
                .sortedByNameInsensitive { d -> d.name }
            val findings = it.findingsByPath.toMutableMap().apply { putAll(removed.findings) }
            it.copy(documents = docs, findingsByPath = findings)
        }
    }

    fun clearError() = _state.update { it.copy(errorMessage = null) }

    /**
     * Wipe every scratch copy at the end of the scan session so no scanned
     * plaintext outlives the app. Called on ViewModel teardown; the Activity also
     * calls [clearMirror] on stop/destroy for the backgrounding path.
     */
    override fun onCleared() {
        importer.clearMirror()
    }

    /** Wipe the scratch mirror now (Activity lifecycle + launch cleanup). */
    /**
     * Everything that must not outlive the foreground. Called from ON_STOP.
     *
     * Renamed from `clearMirror()`, which described only the first of these and so read
     * as if the rest were already happening. They were not: revealed folder-scan values
     * survived backgrounding, against a contract SPEC.md states as shipped, and the
     * verdict cache had no caller at all. The photo screen has always done the
     * equivalent three things in its own ON_STOP; this is the folder screen catching up.
     */
    fun onLeavingForeground() {
        // Skipped while an import/scan is in flight, and that is not a weakening of the
        // wipe. `clearMirror()` is `mirrorRoot.deleteRecursively()` called from the main
        // thread with no lock, while the scan loop holds `importLock` and does
        // importOne → Scanner.scanOrNull → deleteMirror inside one withContext(IO). A
        // background transition landing between the copy and the engine call deleted the
        // file out from under the engine, so a perfectly readable file came back as
        // "could not read" — the app stating a coverage failure it had caused itself.
        //
        // The property the wipe protects still holds without it: the loop deletes each
        // mirrored file immediately after scanning it, so peak on-disk plaintext during a
        // scan is ~one file (that is the documented reason the loop is per-file at all),
        // and MainActivity.onCreate purges the whole scan-import directory at launch, so
        // nothing survives to the next session even if the process is killed mid-scan.
        // Waiting on importLock instead would be worse: it is held for the entire scan, so
        // the wipe would be deferred for minutes on a large folder.
        if (reloadJob?.isActive != true && scanJob?.isActive != true) importer.clearMirror()

        // Drop every revealed raw value and its surrounding context. Without this, a
        // folder scan's plaintext sat in the suspended process image — reachable in a
        // memory capture or a debugger attach, and rendered again on return.
        _state.update { it.maskAllValues() }

        // A device scan's photo OCR text, and the scanner's OCR cache: plaintext extracted from
        // the user's photos, dropped on the same edge (the Photos screen does this in its own
        // ON_STOP). A later Reveal on a photo row then says to scan again.
        photoResults.clear()
        if (photoScannerLazy.isInitialized()) photoScanner.clearCache()

        // The static verdict cache is keyed by a hash over the REVEALED value plus its
        // context, so it is derived from the plaintext above and must not outlive it
        // either. Its own KDoc said "wiped on wipeCache" and nothing called it, so it
        // survived background, Hide, and folder switches for the whole process lifetime.
        CachingVerifier.wipeCache()

        // AI verdicts are derived from revealed raw values — drop them when the app
        // backgrounds (same in-memory-only lifetime as revealed values, SPEC §2.13).
        // This is a hygiene drop, so it reverts the DISPLAYED bands but deliberately
        // does not rewrite persisted Insights (only an explicit Undo does).
        clearAllAiVerdicts()
    }

    // --- find-result -> UI-state mapping ---

    /** Fold a whole-directory [FindResult] (sample data) into UI state, name-sorted. */
    private fun FindResult.toDocState(): ScanUiState = ScanUiState(
        documents = documents.sortedByNameInsensitive { it.name },
        skippedFiles = skippedFiles.sortedByNameInsensitive { it.name },
        totalFiles = totalFiles,
        skipped = skipped,
        accessErrors = errors,
        errorMessage = fatalError,
        isScanning = false,
    )

    /** Copy only the find-relevant fields onto the current snapshot. */
    private fun ScanUiState.withFindResult(from: ScanUiState): ScanUiState = copy(
        documents = from.documents,
        skippedFiles = from.skippedFiles,
        totalFiles = from.totalFiles,
        skipped = from.skipped,
        accessErrors = from.accessErrors,
        errorMessage = from.errorMessage,
        isScanning = from.isScanning,
    )
}

/** The engine's validator list plus whether it loaded, so the UI can tell empty from failed. */
data class ChecksState(
    val checks: List<String> = emptyList(),
    val loaded: Boolean = false,
) {
    val isEmpty: Boolean get() = checks.isEmpty()
}

/** Case-insensitive sort by a name selector, shared across the find paths. */
private fun <T> List<T>.sortedByNameInsensitive(name: (T) -> String): List<T> =
    sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER, name))

/** How far a device scan's photo pass has got. */
data class PhotoPassProgress(val done: Int, val total: Int) {
    val label: String get() = "Reading photos · $done of $total"
}

/** What opening a file from a history record takes. */
sealed interface HistoryTarget {
    /** It is in the current session at [path]. */
    data class Open(val path: String) : HistoryTarget
    /** Its location can be scanned again: "Rescan [where] to open [name]?". */
    data class NeedsRescan(val name: String, val where: String) : HistoryTarget
    /** It can't be reached; [message] says why and what to do. */
    data class Unavailable(val message: String) : HistoryTarget
}

/** A `photo:<hash>` row a device scan merged in, as opposed to a file. */
internal fun isPhotoPath(path: String): Boolean = path.startsWith("photo:")

/** The scratch-mirror subdirectory a remembered folder uses in a device scan. Stable per URI. */
internal fun treeSubdir(treeUri: String): String = "tree-" + stableHash(treeUri)

/** A remembered folder's display name, from its URI. */
internal fun folderLabelFor(treeUri: String): String = folderLabel(Uri.parse(treeUri))

/**
 * Where a SAF tree sits on the primary shared volume ("primary:Download/Docs" →
 * "/storage/emulated/0/Download/Docs"), or null for any other provider. Used only so the device
 * scan does not read a remembered folder twice; null just means "assume it is separate".
 */
internal fun primaryPathOf(treeUri: String): String? = runCatching {
    val id = android.provider.DocumentsContract.getTreeDocumentId(Uri.parse(treeUri))
    if (!id.startsWith("primary:")) return@runCatching null
    val rel = id.removePrefix("primary:").trim('/')
    @Suppress("DEPRECATION")
    val root = android.os.Environment.getExternalStorageDirectory().absolutePath
    if (rel.isEmpty()) root else "$root/$rel"
}.getOrNull()
