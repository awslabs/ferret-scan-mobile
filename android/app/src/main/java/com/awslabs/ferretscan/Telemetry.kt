// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import android.content.pm.PackageManager
import androidx.annotation.VisibleForTesting
import com.telemetrydeck.sdk.TelemetryDeck

/**
 * Anonymous usage telemetry (TelemetryDeck) — the ONE sanctioned network exception
 * to the on-device-only invariant (SPEC §7.1), and the Kotlin counterpart of iOS's
 * `Utilities/Telemetry.swift`. Same events, same parameter keys, same buckets, so
 * the two platforms produce comparable data in one dashboard.
 *
 * It is engineered so that content leakage is a **type error**, not a policy:
 *
 * - Signals are a **closed enum** ([Event]) — call sites cannot invent event names.
 * - Parameters are **typed and bucketed** ([Param]) — counts are coarsened into
 *   range buckets ("11-25"), booleans become "true"/"false", and there is NO API
 *   that accepts a free-form string. File names, paths, finding values, masked
 *   shapes, OCR text, and engine error messages can never be sent because no
 *   parameter type can hold them. **Never add a String-typed case.**
 * - TelemetryDeck is anonymous by design: the user identifier is double-hashed,
 *   no IP addresses are stored, no cross-app tracking.
 *   (https://telemetrydeck.com/privacy)
 *
 * **Dormant until configured.** The App ID is read from a manifest `meta-data` key
 * injected from the Gradle property `telemetryDeckAppId`, which defaults to EMPTY.
 * With no ID, [configure] returns before touching the SDK, so it is never started
 * and **no connection is ever attempted** — local, CI and fork builds send nothing.
 * The SDK's own auto-start `ContentProvider` is removed in the manifest precisely so
 * that "no App ID" means "no SDK", rather than the SDK silently starting itself.
 *
 * Note on the INTERNET permission: the TelemetryDeck AAR declares it, so the merged
 * manifest of a telemetry-enabled build has it. `AndroidManifest.xml` keeps that
 * declaration behind an explicit, commented decision, and [ManifestPermissionsTest]
 * pins the surrounding invariants (the ML Kit OCR removals stay in place).
 */
object Telemetry {

    /**
     * The closed set of events the app may report. Add cases here (with review)
     * rather than ever exposing a raw-string send. Values match iOS 1:1.
     */
    enum class Event(val signal: String) {
        APP_LAUNCHED("App.launched"),
        FOLDER_SCAN_COMPLETED("Scan.folder.completed"),
        PHOTO_SCAN_COMPLETED("Scan.photo.completed"),
        REVEAL_USED("Findings.revealUsed"),
        AI_SECOND_OPINION_USED("AI.secondOpinionUsed"),
        REPORT_EXPORTED("Report.exported"),
        SCAN_ERROR("Scan.error"),
        SCAN_CANCELLED("Scan.cancelled"),
    }

    /**
     * Counts are never sent exactly — they are collapsed into a coarse range
     * ("bucket") first. Rationale: even though the device is only pseudonymously
     * identified, an EXACT count ("this device holds 1,847 files, 23 SSNs") builds
     * a precise dossier of the user's private-data footprint and is a high-entropy
     * value that could be correlated against an external dataset. A range keeps the
     * analytics insight ("most scans find nothing", "most folders are small") while
     * discarding that precision.
     *
     * Two tiers, because identification risk tracks how RARE a value is, and small
     * counts are common (safe to report finely) while large counts are rare (must
     * stay coarse). Boundaries are identical to iOS `Telemetry.Bucket`.
     */
    object Bucket {
        /**
         * Low-sensitivity activity counts (files, photos scanned). Fine at the
         * bottom (exact 0–5 is common and useful signal), coarsening upward, with an
         * unbounded catch-all top bucket so no exact tail value escapes.
         */
        fun behavioral(n: Int): String = when {
            n < 0 -> "0"
            n <= 5 -> n.toString()          // exact 0,1,2,3,4,5
            n <= 10 -> "6-10"
            n <= 25 -> "11-25"
            n <= 50 -> "26-50"
            n <= 100 -> "51-100"
            n <= 500 -> "101-500"
            // Ranges continue up through large folders so "power user with 50k files"
            // is distinguishable from "600 files" (large-folder performance signal) —
            // still ranges, never an exact count.
            n <= 1_000 -> "501-1000"
            n <= 5_000 -> "1001-5000"
            n <= 25_000 -> "5001-25000"
            n <= 100_000 -> "25001-100000"
            else -> "100000+"               // unbounded catch-all
        }

        /**
         * Counts that describe the user's actual sensitive-data footprint (findings,
         * high-risk). Deliberately coarser: the valuable, low-risk insight is
         * "0 vs 1 vs a few vs many", never "exactly how many SSNs you have".
         */
        fun sensitive(n: Int): String = when {
            n < 1 -> "0"
            n == 1 -> "1"
            n == 2 -> "2"
            n <= 5 -> "3-5"
            n <= 10 -> "6-10"
            n <= 25 -> "11-25"
            n <= 100 -> "26-100"
            else -> "100+"                  // unbounded catch-all
        }
    }

    /** Wall-clock duration of a scan, coarsened. Never sent as milliseconds. */
    enum class DurationBucket(val label: String) {
        SUB_1S("<1s"), ONE_TO_FIVE("1-5s"), FIVE_TO_THIRTY("5-30s"),
        THIRTY_TO_TWO_MIN("30-120s"), OVER_TWO_MIN("120s+");

        companion object {
            fun of(seconds: Double): DurationBucket = when {
                seconds < 1 -> SUB_1S
                seconds < 5 -> ONE_TO_FIVE
                seconds < 30 -> FIVE_TO_THIRTY
                seconds < 120 -> THIRTY_TO_TWO_MIN
                else -> OVER_TWO_MIN
            }

            fun ofMillis(millis: Long): DurationBucket = of(millis / 1000.0)
        }
    }

    /**
     * Why the on-device AI second opinion is / isn't available on this device.
     * An EXPLICIT mapping of [AICapability] rather than its `name`, so the
     * user-facing `explanation` string can never leak onto the wire and a rename of
     * an enum constant can't silently change the reported vocabulary.
     *
     * The wire values match iOS's `AICap` where the concept is shared, so one
     * dashboard can compare platforms. `NOT_ENABLED` maps to iOS's
     * `appleIntelligenceNotEnabled` slot under the platform-neutral name
     * "aiNotEnabled" — same meaning ("the OS-level AI feature isn't set up").
     */
    enum class AICap(val label: String) {
        AVAILABLE("available"),
        UNSUPPORTED_OS("unsupportedOS"),
        DEVICE_NOT_ELIGIBLE("deviceNotEligible"),
        NOT_ENABLED("aiNotEnabled"),
        MODEL_NOT_READY("modelNotReady"),
        UNAVAILABLE_OTHER("unavailableOther");

        companion object {
            fun of(c: AICapability): AICap = when (c) {
                AICapability.AVAILABLE -> AVAILABLE
                AICapability.UNSUPPORTED_OS -> UNSUPPORTED_OS
                AICapability.DEVICE_NOT_ELIGIBLE -> DEVICE_NOT_ELIGIBLE
                AICapability.NOT_ENABLED -> NOT_ENABLED
                AICapability.MODEL_NOT_READY -> MODEL_NOT_READY
                AICapability.UNAVAILABLE_OTHER -> UNAVAILABLE_OTHER
            }
        }
    }

    /**
     * The strongest confidence band present in a scan's findings — `none` means a
     * clean scan. Tells us whether detection is landing without any counts.
     */
    enum class Band(val label: String) { NONE("none"), LOW("low"), MEDIUM("medium"), HIGH("high") }

    /**
     * Coarse fraction of detectors the user has enabled (config posture). A closed
     * set of buckets so the exact toggle combination — a ~19-bit quasi-identifier of
     * the user's sensitivity priorities — never leaves the device.
     */
    enum class FractionBucket(val label: String) {
        NONE("none"), MINIMAL("minimal"), FEW("few"), HALF("half"), MOST("most"), ALL("all");

        companion object {
            fun of(enabled: Int, total: Int): FractionBucket {
                if (total <= 0) return NONE
                val f = enabled.toDouble() / total.toDouble()
                return when {
                    f < 0.001 -> NONE
                    f < 0.25 -> MINIMAL
                    f < 0.50 -> FEW
                    f < 0.75 -> HALF
                    f < 1.0 -> MOST
                    else -> ALL
                }
            }
        }
    }

    /**
     * Coarse file-type categories, mapped from a file EXTENSION on-device. Only the
     * category ever leaves the device — never the raw extension or name. Used for
     * presence-only flags (which categories were scanned), never counts.
     */
    enum class FileCategory {
        IMAGE, PDF, DOCUMENT, SPREADSHEET, CODE, ARCHIVE, OTHER;

        companion object {
            fun of(ext: String): FileCategory = when (ext.lowercase().removePrefix(".")) {
                "pdf" -> PDF
                "doc", "docx", "odt", "rtf", "txt", "md", "pages" -> DOCUMENT
                "xls", "xlsx", "ods", "csv", "tsv", "numbers" -> SPREADSHEET
                "png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff",
                "heic", "heif", "webp", "cr2", "nef", "arw", "raw" -> IMAGE
                "zip", "tar", "gz", "7z", "rar" -> ARCHIVE
                "swift", "go", "py", "js", "ts", "java", "kt", "c",
                "cpp", "h", "rb", "rs", "sh", "json", "yaml", "yml",
                "xml", "html", "sql", "env", "toml", "ini", "conf" -> CODE
                else -> OTHER
            }
        }
    }

    /**
     * The only parameter payload shape: fixed keys with bucketed/enum values, or a
     * closed [Choice]. Deliberately NO String-typed subclass — every categorical
     * value is a concrete closed enum's label, so file names, paths, extensions,
     * values and error text remain **inexpressible**.
     */
    sealed interface Param {
        /** The (key, value) actually put on the wire. Buckets applied here. */
        val keyValue: Pair<String, String>

        data class Count(val key: CountKey, val n: Int) : Param {
            override val keyValue: Pair<String, String>
                get() = key.wire to when (key.tier) {
                    Tier.SENSITIVE -> Bucket.sensitive(n)
                    Tier.BEHAVIORAL -> Bucket.behavioral(n)
                }
        }

        data class Flag(val key: FlagKey, val on: Boolean) : Param {
            override val keyValue: Pair<String, String>
                get() = key.wire to if (on) "true" else "false"
        }

        data class Choose(val choice: Choice) : Param {
            override val keyValue: Pair<String, String> get() = choice.keyValue
        }
    }

    /** Which bucket tier a count uses — see [Bucket]. */
    enum class Tier { BEHAVIORAL, SENSITIVE }

    /**
     * Count parameter keys. The tier is attached to the KEY, not chosen at the call
     * site, so a sensitive count can never accidentally be reported on the fine
     * behavioral scale.
     */
    enum class CountKey(val wire: String, val tier: Tier) {
        FILES("files", Tier.BEHAVIORAL),
        PHOTOS("photos", Tier.BEHAVIORAL),
        FINDINGS("findings", Tier.SENSITIVE),
        HIGH("high", Tier.SENSITIVE),
        MEDIUM("medium", Tier.SENSITIVE),
        LOW("low", Tier.SENSITIVE),
        AI_UP_RANKED("aiUpRanked", Tier.SENSITIVE),
        AI_DOWN_RANKED("aiDownRanked", Tier.SENSITIVE),
        AI_UNCHANGED("aiUnchanged", Tier.SENSITIVE),
        DISTINCT_VALIDATOR_TYPES("distinctValidatorTypes", Tier.SENSITIVE),
    }

    /** Boolean parameter keys. */
    enum class FlagKey(val wire: String) {
        HAD_FINDINGS("hadFindings"),
        AI_AVAILABLE("aiAvailable"),
        PDF("pdf"),
        CSV("csv"),
        FIRST_SCAN("firstScan"),
        FIRST_LAUNCH("firstLaunch"),
        SCANNED_IMAGES("scannedImages"),
        SCANNED_PDF("scannedPdf"),
        SCANNED_DOCUMENT("scannedDocument"),
        SCANNED_SPREADSHEET("scannedSpreadsheet"),
        SCANNED_CODE("scannedCode"),
    }

    /**
     * Sealed set of explicitly-allowed (key, closed-value) pairings — the only
     * categorical carrier. Adding a categorical dimension means adding a subclass
     * here, a reviewable edit to the choke point. No case can hold a free-form or
     * caller-derived string.
     */
    sealed interface Choice {
        val keyValue: Pair<String, String>

        data class AiCapability(val cap: AICap) : Choice {
            override val keyValue get() = "aiCapability" to cap.label
        }

        data class ScanDuration(val bucket: DurationBucket) : Choice {
            override val keyValue get() = "scanDuration" to bucket.label
        }

        data class TopBand(val band: Band) : Choice {
            override val keyValue get() = "topBand" to band.label
        }

        data class DetectorsEnabled(val fraction: FractionBucket) : Choice {
            override val keyValue get() = "detectorsEnabled" to fraction.label
        }
    }

    /**
     * Fixed salt for the user identifier. TelemetryDeck derives the anonymous
     * per-install user as a hash of the install identity plus this salt. Setting a
     * salt makes the identifier **app-specific** (without it the same device could
     * hash to a value another TelemetryDeck app would compute, allowing cross-app
     * correlation) while keeping per-device identity **stable**, so unique-user and
     * retention counts are unaffected.
     *
     * NOT a secret — it is baked into the shipped binary and only ever used locally
     * to compute the hash; the raw salt is never transmitted. Committed on purpose
     * so every install uses the identical value.
     *
     * This is the ANDROID salt and is deliberately different from the iOS one: the
     * two platforms have separate install-id spaces, and a shared salt would buy
     * nothing while making one leak affect both.
     *
     * ⚠️ NEVER CHANGE THIS after telemetry has shipped. Changing the salt re-hashes
     * every device to a new identity — a one-time reset of all unique-user and
     * retention metrics. (Safe to set now, pre-launch.)
     */
    private const val USER_SALT = "hZ4mQ4pR8vJx2cT7yLk3sWnB6dFgA9eU5oPzXqM1iVrCyEbNtKuSjHwZaDlOfGxT"

    /** Manifest `meta-data` key carrying the App ID (empty ⇒ telemetry dormant). */
    @VisibleForTesting
    internal const val APP_ID_META_KEY = "com.awslabs.ferretscan.TelemetryDeckAppID"

    /** True once [configure] found an App ID and started the SDK. */
    @Volatile
    var isActive: Boolean = false
        private set

    /**
     * Call once at app launch. No-ops — the SDK is never started and no connection
     * is attempted — when no App ID is configured. Safe to call repeatedly.
     */
    fun configure(context: Context) {
        if (isActive) return
        val appId = appIdFrom(context) ?: return
        runCatching {
            TelemetryDeck.start(
                context.applicationContext,
                TelemetryDeck.Builder()
                    .appID(appId)
                    .salt(USER_SALT)
                    // DEBUG builds land in TelemetryDeck's Test Mode view instead of
                    // polluting production metrics (iOS does the same via #if DEBUG).
                    .testMode(BuildConfig.DEBUG),
            )
            isActive = true
        }
        // A failure to start telemetry must never affect the app: swallow it. The
        // scanner is the product; analytics is not worth a crash.
    }

    /**
     * The App ID from the manifest, or null when absent/blank — the dormancy gate.
     * Blank is treated as absent so the committed default (an empty Gradle property)
     * reliably means "off".
     */
    private fun appIdFrom(context: Context): String? = runCatching {
        val ai = context.packageManager.getApplicationInfo(
            context.packageName, PackageManager.GET_META_DATA,
        )
        ai.metaData?.getString(APP_ID_META_KEY)?.takeIf { it.isNotBlank() }
    }.getOrNull()

    /**
     * Report an event. Does nothing until [configure] has activated, so every call
     * site is safe to write unconditionally.
     */
    fun send(event: Event, params: List<Param> = emptyList()) {
        if (!isActive) return
        val payload = HashMap<String, String>(params.size)
        for (p in params) {
            val (k, v) = p.keyValue
            payload[k] = v
        }
        runCatching { TelemetryDeck.signal(event.signal, payload) }
    }

    // ---- Activation-funnel state (two booleans, app-private) ----

    /**
     * Backed by [android.content.SharedPreferences] rather than the app's DataStore
     * on purpose: both flags must be read and written **synchronously** at launch /
     * scan-completion, and DataStore is suspend-only. These are the Android analog of
     * iOS's two `UserDefaults` keys. Nothing here is user-facing or sensitive — two
     * "has this happened before" bits.
     */
    private const val STATE_PREFS = "telemetry_state"
    private const val KEY_HAS_LAUNCHED = "hasLaunchedBefore"
    private const val KEY_HAS_SCANNED = "hasCompletedScanBefore"

    private fun statePrefs(context: Context) =
        context.applicationContext.getSharedPreferences(STATE_PREFS, Context.MODE_PRIVATE)

    /**
     * True exactly once — on the first launch that reaches here, ever. Survives
     * relaunches. Drives the activation funnel.
     */
    fun markFirstLaunchIfNeeded(context: Context): Boolean = markOnce(context, KEY_HAS_LAUNCHED)

    /**
     * True exactly once — on the first completed scan ever. Answers "is the first
     * scan an aha or a dud" when paired with [FlagKey.HAD_FINDINGS].
     */
    fun markFirstScanIfNeeded(context: Context): Boolean = markOnce(context, KEY_HAS_SCANNED)

    private fun markOnce(context: Context, key: String): Boolean = runCatching {
        val prefs = statePrefs(context)
        if (prefs.getBoolean(key, false)) return false
        prefs.edit().putBoolean(key, true).apply()
        true
    }.getOrDefault(false)

    /**
     * Send [Event.APP_LAUNCHED] at most once per PROCESS. `MainActivity.onCreate`
     * runs again on every configuration change (rotation, theme switch, locale) and
     * on a new task launch, so without this guard one session would report many
     * launches and inflate the metric. iOS gets this free — its `App.init` runs once
     * per process — so the guard lives here to keep the two platforms comparable.
     */
    @Volatile
    private var launchReported = false

    fun sendAppLaunchedOnce(context: Context, params: List<Param>) {
        if (launchReported) return
        launchReported = true
        send(Event.APP_LAUNCHED, params)
    }

    /** Test seam: reset the process-level guards so each test starts clean. */
    @VisibleForTesting
    internal fun resetForTest() {
        launchReported = false
        isActive = false
    }

    // ---- Derived-metric helpers (all output is enum/bucket/bool only) ----

    /** Strongest confidence band present — [Band.NONE] = a clean scan. */
    fun topBand(high: Int, medium: Int, low: Int): Band = when {
        high > 0 -> Band.HIGH
        medium > 0 -> Band.MEDIUM
        low > 0 -> Band.LOW
        else -> Band.NONE
    }

    /**
     * Presence-only flags for the coarse file-type categories in a scanned set.
     * Never counts (which would map footprint→type); archive/other are omitted as
     * low-signal. Derived from extensions on-device; only the booleans are sent.
     */
    fun fileCategoryFlags(exts: List<String>): List<Param> {
        val cats = exts.mapTo(HashSet()) { FileCategory.of(it) }
        return listOf(
            Param.Flag(FlagKey.SCANNED_IMAGES, FileCategory.IMAGE in cats),
            Param.Flag(FlagKey.SCANNED_PDF, FileCategory.PDF in cats),
            Param.Flag(FlagKey.SCANNED_DOCUMENT, FileCategory.DOCUMENT in cats),
            Param.Flag(FlagKey.SCANNED_SPREADSHEET, FileCategory.SPREADSHEET in cats),
            Param.Flag(FlagKey.SCANNED_CODE, FileCategory.CODE in cats),
        )
    }

    /**
     * How many DISTINCT validators produced at least one finding — the *breadth* of
     * detection, never *which* validators. Reported as a single sensitive-tier
     * bucketed count.
     *
     * This deliberately does NOT send per-validator tokens: emitting one signal per
     * fired validator, bound to the stable install id, would let the backend
     * reconstruct the exact SET of sensitive-data categories a device holds (a
     * content-derived footprint — flagged HIGH by the telemetry privacy audit on
     * iOS and removed there too). A bucketed breadth count reveals "found 1 vs a few
     * vs many kinds" without naming any category.
     */
    fun distinctValidatorCount(files: Collection<FileFindings>): Int {
        val seen = HashSet<String>()
        for (file in files) {
            for (f in file.findings) if (f.validator.isNotEmpty()) seen.add(f.validator)
        }
        return seen.count()
    }
}
