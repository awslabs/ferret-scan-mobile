// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan


/**
 * Coarse confidence band shared with the CLI/engine (HIGH ≥90, MEDIUM ≥60).
 * Display color lives in Theme.kt (`Confidence.color`, theme-aware) so this model
 * stays pure and status colors meet contrast on both light and dark.
 */
enum class Confidence(val raw: String, val label: String, val sortRank: Int) {
    HIGH("HIGH", "High", 0),
    MEDIUM("MEDIUM", "Medium", 1),
    LOW("LOW", "Low", 2);

    companion object {
        fun from(raw: String?): Confidence =
            entries.firstOrNull { it.raw == raw } ?: LOW
    }
}

/**
 * How much the app reports — the single source of truth for which confidence bands reach
 * the user. Mirrors iOS `FindingSensitivity`.
 *
 * Replaces the old "hide low-confidence findings" toggle, which could only express two of
 * the three useful answers. One level means the app never holds two overlapping opinions
 * about what to show.
 *
 * Persisted BY NAME, never by ordinal, so reordering these cases cannot silently
 * reinterpret stored data (iOS persists the `rawValue` string for the same reason).
 */
enum class FindingSensitivity {
    /**
     * High-confidence only. A first scan that returns dozens of maybes reads as noise,
     * and the high band is what a non-expert can act on.
     */
    HIGH_ONLY,

    /** High + medium. */
    BALANCED,

    /** Everything, including low. */
    EVERYTHING;

    val title: String
        get() = when (this) {
            HIGH_ONLY -> "High risk only"
            BALANCED -> "Balanced"
            EVERYTHING -> "Everything"
        }

    val blurb: String
        get() = when (this) {
            HIGH_ONLY -> "Only findings we're confident about. Fewest false alarms."
            BALANCED -> "Adds likely findings that are worth a look."
            EVERYTHING -> "Every possible match, including weak guesses."
        }

    /**
     * What a ZERO-findings result may honestly claim.
     *
     * "No sensitive data found" is only true at [EVERYTHING]. At the narrower levels the
     * scan withheld whole confidence bands, so the same words assert something the app
     * did not check — a file full of medium-confidence PII reported as "No sensitive data
     * found". That is the one sentence a scanner must never get wrong.
     */
    val cleanHeadline: String
        get() = when (this) {
            EVERYTHING -> "No sensitive data found"
            BALANCED -> "No findings above low confidence"
            HIGH_ONLY -> "No high-risk findings"
        }

    /**
     * Per-FILE wording for a zero-findings file. Separate from [cleanHeadline], which is
     * phrased about a whole scan; same rule, because at the narrower levels
     * [FileFindings.filtering] has already removed findings from the count the file
     * detail reads.
     */
    val perFileCleanHeadline: String
        get() = when (this) {
            EVERYTHING -> "No sensitive data detected in this file."
            BALANCED -> "Nothing above low confidence in this file."
            HIGH_ONLY -> "No high-risk findings in this file."
        }

    /** Names what was not looked at, for beside [cleanHeadline] where there is room. */
    val cleanCaveat: String?
        get() = when (this) {
            EVERYTHING -> null
            BALANCED -> "Low-confidence matches weren't included."
            HIGH_ONLY -> "Medium and low-confidence matches weren't included."
        }

    /** Is a finding at this confidence reported? */
    fun includes(confidence: Confidence): Boolean = when (this) {
        HIGH_ONLY -> confidence == Confidence.HIGH
        BALANCED -> confidence != Confidence.LOW
        EVERYTHING -> true
    }
}

/** One thing the engine detected inside a file. */
data class Finding(
    val type: String,            // e.g. "SSN", "VISA", "EMAIL"
    val validator: String,
    val confidence: Confidence,
    val confidenceScore: Int,    // 0–100
    val line: Int,
    val masked: String,          // shape-preserving mask, always safe to show
    val matchText: String,       // raw value; empty unless reveal was requested
    val rationale: String,       // plain-language "why flagged"
    val verdict: String,         // likely_real | likely_test | uncertain
    // Raw file text immediately before/after the match. Same sensitivity as
    // matchText — the engine only emits these when showMatch=true (i.e. on a
    // reveal re-scan), so they're empty by default. They let an on-device consumer
    // (the future AI second opinion) judge a match in context. Never persisted.
    val contextBefore: String = "",
    val contextAfter: String = "",
    /**
     * Ordinal position of this finding within its file's result list. The engine
     * returns findings in a deterministic order, so this is stable across a reveal
     * re-scan (which only fills in matchText). Assigned in [Bridge]'s decode.
     */
    val ordinal: Int = 0,
) {
    /**
     * Stable AND unique identity. Includes [ordinal] so that multiple findings
     * that share validator/type/line/masked (e.g. one AWS key matched twice on the
     * same line, or six SSNs on one line that all mask to •••-••-••••) each get a
     * distinct id — otherwise a LazyColumn key would collide and crash. Derived
     * from the finding's shape (NOT random), so a reveal re-scan that only fills in
     * matchText keeps the same row identity — rows stay expanded and update in
     * place instead of churning. Mirrors iOS `Finding.id`.
     */
    val id: String get() = "$ordinal|$validator|$type|$line|$masked"

    /**
     * [id] qualified by the file it was found in — the key for anything that spans more
     * than one file. Mirrors iOS `qualifiedID(inFileAt:)`.
     *
     * [id] is deliberately file-LOCAL: it exists so a LazyColumn inside one file's list
     * has stable, unique row keys. It is built from the finding's shape
     * (ordinal|validator|type|line|masked) and `masked` is a SHAPE, not a value, so two
     * findings in DIFFERENT files collide as soon as those five agree — which for a
     * masked SSN on line 1 of two documents is ordinary, not contrived. Note
     * `confidence` is not part of it, so the colliding pair can hold different bands.
     *
     * Anything keyed across files (the AI-verdict overlay) must therefore use this, or
     * one file's verdict lands on another file's finding.
     */
    fun qualifiedId(filePath: String): String = "$filePath#$id"

    /** A friendly, human title for the finding type (singular form). */
    val typeTitle: String
        get() = ValidatorLabels.singular(type)

    val verdictLabel: String
        get() = when (verdict) {
            "likely_real" -> "Likely real"
            "likely_test" -> "Likely test / placeholder"
            "uncertain" -> "Uncertain"
            else -> verdict
        }
}

/**
 * Why the engine did not fully examine a file, per file. Engine v2.4.0's
 * `scan.NotExamined` (upstream #391/#482), forwarded by `mobile-shared/scan.go`.
 *
 * Strictly better than [FileFindings.incompleteReason], which is one prose line for the
 * whole run: it degrades to "2 of 3 files" the moment more than one file is affected,
 * naming none of them, and — measured, not assumed — it embeds the absolute path of the
 * app's own scratch copy plus engine-internal vocabulary. The real string for the
 * deflated-`.docx` fixture is:
 *
 *     cannot parse: /data/…/no_backup/scan-import/<uuid>/payroll.docx: Text Extractor: no
 *     text extracted from .docx: no document body part was found in the archive, so
 *     document content was NOT scanned
 *
 * which the detail screen rendered verbatim.
 */
data class NotExaminedInfo(
    /**
     * One of the engine's documented cause strings. Deliberately NOT re-modelled as a
     * Kotlin enum: the CLI renders these identical strings, so a phrase shown in the app
     * and a line read in a terminal agree with no mapping table to drift. Empty means the
     * engine stated no cause, which is "unknown" — not any particular cause.
     */
    val cause: String,
) {
    /**
     * The user-facing sentence for this cause.
     *
     * Mapped, never passed through. [NotExaminedInfo] deliberately does not even carry the
     * engine's `detail` or `path`: `detail` is engine-internal vocabulary ("Text Extractor:
     * no text extracted from .docx…" — measured) and `path` is the scratch-copy path, so
     * both are fields we could only ever get wrong by rendering. Not decoding them at all
     * is a stronger guarantee than remembering not to show them.
     *
     * One case needs the OPPOSITE of the generic caveat — see below.
     */
    val sentence: String
        get() = when (cause) {
            "cannot read" ->
                "This file could not be opened, so nothing in it was checked."
            "cannot parse" ->
                "This file's contents could not be read, so nothing inside it was checked."
            // The one that must NOT say "nothing was checked". The engine states that
            // metadata WAS scanned and may already have produced the findings listed on the
            // same screen, so the generic caveat would contradict them — and with only the
            // old `incomplete` bool there was no way to tell this case apart.
            "no body text (metadata still scanned)" ->
                "No body text was found. Its file details were checked — anything found is " +
                    "listed above — but the document contents were not."
            "coverage cut short" ->
                "The scan stopped early on this file, so there may be more that was not checked."
            "symlink not followed" ->
                "This is a shortcut to another file, which was not followed. Scan the " +
                    "original to check it."
            "file too large to scan" ->
                "This file is larger than the scan limit, so it was not opened."
            // Present in the engine's documented taxonomy at v2.4.1 but NOT mapped by iOS
            // (ScanModels.swift's `sentence` switch), where it falls through to the generic
            // fallback. Mapped here; the iOS side needs the same entry.
            "not a regular file" ->
                "This isn't an ordinary file — it may be a device, pipe or shortcut — so it " +
                    "was not opened."
            // Empty or unrecognized. The engine documents empty as "unknown", and a cause
            // added upstream later must not render as a blank line.
            else -> "This file was not fully examined."
        }

    companion object {
        /**
         * Every cause the engine documents at v2.4.1. Not used at runtime — [sentence]
         * matches on the strings directly — but pinned by a test, so a cause added upstream
         * shows up as a failure here rather than as a silent generic sentence in the app.
         */
        val DOCUMENTED_CAUSES = listOf(
            "cannot read",
            "cannot parse",
            "no body text (metadata still scanned)",
            "coverage cut short",
            "symlink not followed",
            "file too large to scan",
            "not a regular file",
        )
    }
}

/** The findings for a single scanned file. */
data class FileFindings(
    val path: String,
    val name: String,
    val findingCount: Int,
    val high: Int,
    val medium: Int,
    val low: Int,
    val incomplete: Boolean,
    /**
     * WHY the scan was partial, straight from the engine — "file too large", "no
     * document body part was found in the archive". Empty when the engine gave no
     * reason, or on an older facade.
     *
     * Untrusted display text: the engine builds it by interpolating the scanned
     * path, so it is neutralized at [Bridge]'s decode like any other engine string.
     */
    val incompleteReason: String = "",
    /**
     * Structured, per-file coverage disclosure (engine v2.4.0+). Defaulted so the many
     * existing construction sites keep compiling; empty when the file was fully examined,
     * or when the engine stated no cause.
     */
    val notExamined: List<NotExaminedInfo> = emptyList(),
    val error: String,
    val findings: List<Finding>,
) {
    val id: String get() = path

    /**
     * The coverage caveat's headline, aware of the cause.
     *
     * One cause inverts the default: "no body text (metadata still scanned)" means the
     * file's details WERE examined and may have produced the findings shown alongside this
     * banner, so a blanket "did not fully complete" reads as contradicting them.
     */
    val coverageHeadline: String
        get() = if (notExamined.any { it.cause == "no body text (metadata still scanned)" }) {
            "Only this file's details were checked — not its contents."
        } else {
            "Scan did not fully complete — results may be partial."
        }

    /**
     * The explanation, in the user's terms, or null when there is nothing honest to say —
     * better no line than an empty or unintelligible one.
     *
     * Prefers the engine's structured cause mapped to a sentence. Falls back to the
     * whole-run prose line, which is all an older engine gave and which the current one
     * still omits for some partial scans (the single-file path sets `incomplete` from
     * validator conditions that produce no cause). The fallback is what used to be
     * rendered unconditionally, absolute scratch path and all.
     */
    val coverageExplanation: String?
        get() = notExamined.firstOrNull()?.sentence
            ?: incompleteReason.ifBlank { null }

    /**
     * The engine did not read all of this file, so its zero findings prove nothing.
     *
     * A file the engine could not read comes back with **zero findings and an empty
     * error**, so nothing but these two flags distinguishes it from a genuinely clean
     * one. That is the false-clean defect, and this is the single definition of it —
     * the file list, the detail screen, the Dashboard tiers, the Clean-only filter and
     * the exported report each used to spell it out inline, which is how surfaces
     * drifted apart from one another.
     *
     * [notExamined] is consulted as well as `incomplete`, and that is not redundancy: the
     * engine sets the two independently, so a file could in principle arrive with a stated
     * cause and `incomplete = false` — and then zero findings would read as a clean bill of
     * health for a file the engine says it did not examine. Cheap, and only ever
     * conservative. (iOS's equivalent checks `incomplete` alone.)
     */
    val notFullyExamined: Boolean
        get() = incomplete || error.isNotEmpty() || notExamined.isNotEmpty()

    /**
     * Zero findings AND the whole file was actually read. The only state that may wear
     * a green seal.
     *
     * Note this says nothing about which confidence bands were reported — it is the
     * COVERAGE half of a clean claim. [FindingSensitivity.perFileCleanHeadline] supplies
     * the other half, and a surface needs both: "no findings, fully read, at this level".
     */
    val isVerifiedClean: Boolean get() = findingCount == 0 && !notFullyExamined

    /** The strongest band present, used to color the file row. */
    val topConfidence: Confidence
        get() = when {
            high > 0 -> Confidence.HIGH
            medium > 0 -> Confidence.MEDIUM
            else -> Confidence.LOW
        }

    /**
     * A copy holding only the findings [sensitivity] reports, with all three counts
     * recomputed. A no-op filter at [FindingSensitivity.EVERYTHING].
     *
     * `low` is COUNTED, not zeroed. The two-state predecessor hardcoded `low = 0`, which
     * was true only because the filter ran exclusively to remove lows; with a third level
     * that keeps them, zeroing would make EVERYTHING under-report its own low band. iOS
     * hit exactly this bug (ScanModels.swift:421-424).
     *
     * `copy()` carries [incompleteReason] and every other field through, so unlike iOS
     * this needs no companion "rebuild with these findings" helper.
     */
    fun filtering(sensitivity: FindingSensitivity): FileFindings {
        val kept = findings.filter { sensitivity.includes(it.confidence) }
        if (kept.size == findings.size) return this
        return copy(
            findingCount = kept.size,
            high = kept.count { it.confidence == Confidence.HIGH },
            medium = kept.count { it.confidence == Confidence.MEDIUM },
            low = kept.count { it.confidence == Confidence.LOW },
            findings = kept,
        )
    }
}

/**
 * Deterministic FNV-1a 64-bit hash of a string, as lowercase hex with no leading zeros.
 *
 * Stable ACROSS LAUNCHES, which `hashCode()` is not — that is the whole point, because both
 * callers persist or compare the result over time: a photo's content identity
 * ([PhotoScanner.fnv1a]) and a scan's coverage fingerprint ([InsightsMath.coverageKey]).
 *
 * `ULong` so the offset basis and prime read as their true unsigned values and the multiply
 * wraps mod 2^64, byte-for-byte identical to Swift's `UInt64` version and to
 * `String(h, radix: 16)`. Shared rather than duplicated so the two uses can never drift
 * apart — a photo id that changed shape would silently re-scan every image.
 */
internal fun stableHash(s: String): String {
    var h = 14695981039346656037uL       // FNV-1a 64-bit offset basis
    val prime = 1099511628211uL          // FNV-1a 64-bit prime
    for (b in s.toByteArray(Charsets.UTF_8)) {
        h = (h xor (b.toUByte().toULong())) * prime   // ULong multiply wraps mod 2^64
    }
    return h.toString(16)
}

/** One scannable document returned by the Go finder. */
data class FoundDocument(
    val path: String,
    val name: String,
    val ext: String,
    val size: Long,
    val sizeHuman: String,
) {
    val id: String get() = path
}

/** One regular file the engine cannot scan, and the reason why. */
data class SkippedFile(
    val path: String,
    val name: String,
    val ext: String,
    val size: Long,
    val sizeHuman: String,
    val reason: String,
) {
    val id: String get() = path
}

/** Result of a finder run: the documents plus scan summary counts. */
data class FindResult(
    val documents: List<FoundDocument> = emptyList(),
    val skippedFiles: List<SkippedFile> = emptyList(),
    val totalFiles: Int = 0,
    val skipped: Int = 0,
    val errors: List<String> = emptyList(),
    val fatalError: String? = null,
)

/**
 * The single source of friendly labels for validator/finding-type IDs, in both
 * singular (a finding's type, e.g. "Social Security Number") and plural (a
 * detector toggle, e.g. "Social Security Numbers") forms. Several labels
 * pluralize irregularly, so both forms are stored explicitly rather than derived.
 * Unknown IDs fall back to Title Case from the SCREAMING_SNAKE id.
 */
object ValidatorLabels {
    // A short one-line explanation of what each detector finds, shown as the
    // subtitle under its toggle in Settings. Mirrors the iOS CheckInfo.friendly
    // subtitles so the two apps describe detectors identically.
    private data class Label(val singular: String, val plural: String, val description: String)

    private val labels = mapOf(
        "SSN" to Label("Social Security Number", "Social Security Numbers", "US SSNs like 123-45-6789"),
        "CREDIT_CARD" to Label("Credit Card", "Credit Cards", "Visa, Mastercard, Amex, and more"),
        "EMAIL" to Label("Email Address", "Email Addresses", "name@example.com"),
        "PHONE" to Label("Phone Number", "Phone Numbers", "US and international formats"),
        "IP_ADDRESS" to Label("IP Address", "IP Addresses", "IPv4 and IPv6"),
        "SECRETS" to Label("Secret / API Key", "Secrets & API Keys", "AWS keys, tokens, passwords"),
        "CLOUD_RESOURCES" to Label("Cloud Resource", "Cloud Resources", "ARNs, bucket names, resource IDs"),
        "PERSON_NAME" to Label("Person Name", "Person Names", "Detected personal names"),
        "SOCIAL_MEDIA" to Label("Social Media Handle", "Social Media", "Handles and profile URLs"),
        "INTELLECTUAL_PROPERTY" to Label("Intellectual Property", "Intellectual Property", "Confidential / proprietary markers"),
        "VIN" to Label("Vehicle ID Number", "Vehicle IDs", "Vehicle identification numbers"),
        "PASSPORT" to Label("Passport Number", "Passport Numbers", "International passport formats"),
        "BUSINESS" to Label("Business Contact", "Business Contacts", "Business names and contact details"),
        "METADATA" to Label("File Metadata", "File Metadata", "EXIF, author, and document metadata"),
    )

    fun singular(id: String): String = labels[id]?.singular ?: id.toTitleCaseFromSnake()
    fun plural(id: String): String = labels[id]?.plural ?: id.toTitleCaseFromSnake()

    /** A short description of what the detector finds, or "" for unknown ids. */
    fun description(id: String): String = labels[id]?.description ?: ""
}

/** "SOCIAL_MEDIA" -> "Social Media". Fallback humanization for unknown ids. */
fun String.toTitleCaseFromSnake(): String =
    replace("_", " ").split(" ").joinToString(" ") { it.lowercase().replaceFirstChar(Char::uppercase) }

/** "1 file" / "2 files" — shared English pluralization for count labels. */
fun pluralize(count: Int, noun: String): String = "$count $noun${if (count == 1) "" else "s"}"
