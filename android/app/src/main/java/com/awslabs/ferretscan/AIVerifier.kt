// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

/**
 * The on-device AI "second opinion" — the Android counterpart of iOS
 * `FindingVerifier` (SPEC §2.13). An **advisory** layer that asks an on-device model
 * whether a flagged value looks like a genuine high-risk instance or a
 * test/placeholder, and may only **RAISE** a finding's displayed confidence — never
 * lower it. The engine's detection is always authoritative and always shown; the AI
 * can never create, hide, or down-rank a finding.
 *
 * This file is the model-AGNOSTIC core (enums, verdict math, the verifier interface,
 * the content-keyed session cache, and the capability/entry-point seam). The concrete
 * on-device backend lives in [OnDeviceVerifier]; on the vast majority of devices no
 * backend is available and the feature simply isn't offered. Everything here is pure
 * and unit-tested — the safety-critical raise-only + injection-fence + coherence logic
 * must never regress.
 *
 * Safety invariants (MUST hold): on-device only (no network); verdicts are in-memory
 * only, never persisted, cleared on re-mask/leave; finding values are UNTRUSTED and
 * are sanitized + fenced before prompting; the AI adjusts severity, never existence.
 */

/** The AI's judgment about one flagged value. */
enum class AIAssessment(val label: String) {
    HIGH_RISK("Looks high-risk"),    // genuine AND high-risk context — up-rank toward High
    REAL("Likely real"),             // genuinely sensitive, severity as engine scored — keep
    LIKELY_TEST("Likely test / placeholder"), // advisory flag only — NEVER changes the band
    UNSURE("Unsure"),                // can't tell — keep the engine's value
}

/**
 * An AI second opinion attached to one finding — in memory only, never persisted
 * (mirrors the revealed-value privacy model). Records the engine's original
 * confidence alongside the AI's suggestion so the adjustment is always transparent
 * and reversible.
 */
data class AIVerdict(
    val assessment: AIAssessment,
    val reason: String,
    val engineConfidence: Confidence,
    /** The AI's suggested (displayed) confidence. RAISE-ONLY — see [adjusted]. */
    val suggestedConfidence: Confidence,
) {
    /** The AI raised severity above the engine's (lower sortRank == higher severity). */
    val didUpRank: Boolean get() = suggestedConfidence.sortRank < engineConfidence.sortRank
    val didAdjust: Boolean get() = suggestedConfidence != engineConfidence

    companion object {
        /**
         * Map an assessment to a suggested confidence. **RAISE-ONLY**: the AI may only
         * UP-rank the displayed band; it never lowers it.
         *
         * Why (the deliberate fail-safe asymmetry for a security tool): an on-device
         * model has no independent signal to tell a genuine value from a well-formed
         * test value, so a `LIKELY_TEST` down-rank was frequently a confident-but-wrong
         * guess that demoted a real, engine-validated secret — HIDING risk. So
         * `LIKELY_TEST` no longer moves the band; it's shown as an advisory note. Only
         * `HIGH_RISK` adjusts the band, and only upward (surfaces more, never conceals).
         */
        fun adjusted(engine: Confidence, assessment: AIAssessment): Confidence = when (assessment) {
            AIAssessment.REAL, AIAssessment.UNSURE, AIAssessment.LIKELY_TEST -> engine // never lower
            AIAssessment.HIGH_RISK -> Confidence.HIGH  // up-rank (HIGH is the top band → raises or holds)
        }
    }
}

/**
 * Why the AI second-opinion feature is or isn't available on this device — drives
 * whether the UI offers the "Double-check with AI" affordance at all, and what
 * Settings says when it can't. Mirrors iOS `AICapability`.
 */
enum class AICapability(val explanation: String) {
    AVAILABLE("On-device AI can give a second opinion on a finding."),
    UNSUPPORTED_OS("Requires a newer version of Android."),
    DEVICE_NOT_ELIGIBLE("This device can't run on-device AI."),
    NOT_ENABLED("On-device AI isn't set up on this device."),
    MODEL_NOT_READY("The on-device model is still downloading. Try again shortly."),
    UNAVAILABLE_OTHER("On-device AI isn't available right now.");

    val isAvailable: Boolean get() = this == AVAILABLE
}

/**
 * One finding handed to the verifier. [rawValue] is the REVEALED value (in memory
 * only, never persisted). [id] is the finding's stable id so verdicts correlate back.
 */
data class FindingInput(
    val id: String,
    val type: String,
    /** What the detector looks for, so the AI judges a real-vs-placeholder instance
     *  of THAT rather than re-guessing the category. Empty if unknown. */
    val detectorDescription: String = "",
    val rawValue: String,
    val engineVerdict: String,
    val engineRationale: String,
    val contextBefore: String = "",
    val contextAfter: String = "",
    val engineConfidence: Confidence,
) {
    /**
     * Content-derived cache key: a hash of EVERYTHING the model would see — but NOT
     * [id] (a runtime handle). Identical key ⇒ identical judgment by construction, so
     * a cached verdict can never be stale (changed content ⇒ changed key ⇒ fresh run).
     * Includes [engineConfidence] so a cached verdict always carries the band it was
     * minted against. FNV-1a with a unit-separator between fields (matches iOS).
     */
    val contentKey: String
        get() {
            val sep = "\u001F"  // U+001F unit separator: cannot occur in field text, so fields cannot alias
            val joined = listOf(
                type, detectorDescription, rawValue, engineVerdict,
                engineRationale, contextBefore, contextAfter, engineConfidence.raw,
            ).joinToString(sep) + sep
            return PhotoScanner.fnv1a(joined)
        }
}

/**
 * Runs an on-device AI second opinion over findings. All implementations MUST stay
 * fully on-device (no network). Missing keys in the result mean "no opinion"
 * (unavailable / failed / model abstained) — the caller shows an honest "not checked".
 */
interface FindingVerifier {
    val capability: AICapability
    suspend fun verify(inputs: List<FindingInput>): Map<String, AIVerdict>
}

/**
 * Wraps any [FindingVerifier] with a session-only verdict cache keyed by
 * [FindingInput.contentKey], so every scan surface (folder, photo) gets caching
 * transparently. Safe by construction: identical key ⇒ identical judgment. [force]
 * (the user's explicit Re-check) bypasses lookups and refreshes stored entries.
 * Storage is in-memory only, bounded, wiped on [wipeCache].
 */
class CachingVerifier(private val wrapped: FindingVerifier) : FindingVerifier {
    override val capability: AICapability get() = wrapped.capability

    override suspend fun verify(inputs: List<FindingInput>): Map<String, AIVerdict> =
        verify(inputs, force = false)

    suspend fun verify(inputs: List<FindingInput>, force: Boolean): Map<String, AIVerdict> {
        val out = HashMap<String, AIVerdict>()
        val misses = ArrayList<FindingInput>()
        for (input in inputs) {
            val hit = if (force) null else cache[input.contentKey]
            if (hit != null) out[input.id] = hit else misses.add(input)
        }
        if (misses.isEmpty()) return out
        val fresh = wrapped.verify(misses)
        for (input in misses) {
            fresh[input.id]?.let { v ->
                out[input.id] = v
                putCache(input.contentKey, v)
            }
        }
        return out
    }

    companion object {
        private const val MAX_ENTRIES = 500
        private val cache = LinkedHashMap<String, AIVerdict>()

        @Synchronized private fun putCache(key: String, v: AIVerdict) {
            cache.remove(key); cache[key] = v
            while (cache.size > MAX_ENTRIES) cache.remove(cache.keys.firstOrNull() ?: break)
        }

        /** Wipe the verdict cache (call on background / memory pressure). */
        @Synchronized fun wipeCache() = cache.clear()
    }
}

/**
 * The app's single entry point. Resolves to the on-device verifier when the device
 * supports it, else reports why not so the feature can be hidden. Same binary
 * everywhere — decided at runtime. A test/preview [override] injects a stub.
 */
object AIVerifier {
    /** Test/preview override — a stub verifier so the flow can run without a model. */
    var override: FindingVerifier? = null

    /** The device capability (ignores the user setting — for Settings display). */
    fun capability(context: android.content.Context): AICapability =
        override?.capability ?: OnDeviceVerifier.capability(context)

    fun isAvailable(context: android.content.Context): Boolean = capability(context).isAvailable

    /**
     * A usable verifier (with transparent session caching), or null when AI can't or
     * shouldn't run: the device capability isn't AVAILABLE, OR the user turned the
     * feature off. Callers pass the current [enabled] setting so a disabled toggle
     * fully suppresses the feature even on a capable device.
     */
    fun make(context: android.content.Context, enabled: Boolean): CachingVerifier? {
        if (!enabled) return null
        override?.let { return CachingVerifier(it) }
        return if (OnDeviceVerifier.capability(context).isAvailable) {
            CachingVerifier(OnDeviceVerifier(context))
        } else null
    }
}

/**
 * The pure, testable safety helpers shared by every verifier backend — the
 * injection fence + the coherence guard. Kept here (not in the backend) so they're
 * unit-tested independent of any model and can never silently regress.
 */
object VerifierSafety {
    /**
     * Neutralize an untrusted value before putting it in a prompt: replace control
     * chars / newlines with a SPACE (so a value can't glue adjacent lines into bogus
     * tokens), collapse whitespace, BREAK DASH RUNS so the prompt's own fence cannot be
     * reconstructed, and cap length (so one crafted value can't dominate or overflow the
     * context). Matches iOS `sanitize`.
     *
     * ## Why dash runs specifically
     *
     * [OnDeviceVerifier.buildPrompt] delimits the untrusted block with
     * `-----BEGIN ITEM-----` / `-----END ITEM-----` and tells the model everything
     * between them is DATA, never instructions. That is the entire injection defence,
     * and it is only as good as the value's inability to write the closing marker.
     *
     * Control-character mapping and whitespace collapsing did not touch dashes, so a
     * scanned value containing `-----END ITEM-----` closed the fence early and everything
     * after it read as prompt text. The KDoc claimed "a value can't fake block markers"
     * and claimed to match iOS; iOS does
     * `while value.contains("---") { … "- -" }` in FindingVerifier.swift for exactly this
     * reason, and that line had no Kotlin counterpart.
     *
     * Breaking every run of three or more is deliberately broader than the five-dash
     * marker: it means the guarantee does not depend on the fence's current spelling, so
     * changing the marker later cannot silently reopen this. The loop terminates because
     * `---` -> `- -` is length-preserving and removes one run per pass.
     */
    fun sanitize(s: String, max: Int = 200): String {
        val mapped = buildString(s.length) {
            for (ch in s) append(if (ch.isISOControl() || ch == '\u2028' || ch == '\u2029') ' ' else ch)
        }
        var value = mapped.split(' ').filter { it.isNotEmpty() }.joinToString(" ")
        while (value.contains("---")) value = value.replace("---", "- -")
        if (value.length > max) value = value.take(max) + "\u2026"
        return value
    }

    /**
     * The model sometimes echoes the scanner's own rationale back as its reason —
     * drop it so we never present the engine's text as the AI's reasoning.
     */
    fun cleanReason(raw: String, engineRationale: String): String {
        val r = raw.trim()
        if (engineRationale.isBlank() || r.isBlank()) return r
        val a = r.lowercase().trim()
        val b = engineRationale.lowercase().trim()
        return if (a == b || a.contains(b) || b.contains(a)) "" else r
    }

    /**
     * Fail-safe against an INCOHERENT model response: a small on-device model can
     * return a judgment that contradicts its own reason. If the reason clearly
     * contradicts the judgment's DIRECTION, downgrade to [AIAssessment.UNSURE] so the
     * band is left unchanged — a confused model can never (up-rank on "this is test
     * data", nor — were down-ranking ever re-enabled — hide a genuine finding).
     */
    fun coherentAssessment(judged: AIAssessment, reason: String): AIAssessment {
        val r = reason.lowercase()
        if (r.isBlank()) return judged
        val saysReal = listOf("is a real", "is a genuine", "genuine", "authentic",
            "authenticity", "appears real", "looks real", "legitimate", "valid and real")
        val saysTest = listOf("test", "placeholder", "dummy", "example", "sample",
            "fake", "not a real", "not genuine", "fictional", "synthetic")
        val assertsReal = saysReal.any { r.contains(it) }
        val assertsTest = saysTest.any { r.contains(it) }
        return when {
            judged == AIAssessment.LIKELY_TEST && assertsReal && !assertsTest -> AIAssessment.UNSURE
            judged == AIAssessment.HIGH_RISK && assertsTest && !assertsReal -> AIAssessment.UNSURE
            else -> judged
        }
    }
}
