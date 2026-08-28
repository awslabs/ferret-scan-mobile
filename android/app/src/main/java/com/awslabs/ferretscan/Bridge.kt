// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import com.awslabs.ferretscan.gomobile.mobile.Mobile
import org.json.JSONArray
import org.json.JSONObject

/**
 * Kotlin facade over the gomobile-generated `Mobile` class.
 *
 * gomobile bind emits, from the Go `mobile` package, a Java class `mobile.Mobile`
 * whose static methods mirror the exported Go funcs (Go's `FindDocuments` becomes
 * `Mobile.findDocuments`, etc.). The signatures are string-in/string-out — the
 * request and response are JSON — exactly as documented in mobile/finder.go and
 * consumed by the iOS DocumentFinder/Scanner facades. This file is the Android
 * counterpart to those Swift facades.
 *
 * The Go side is pure logic: given a directory *path* it decides which files
 * ferret-scan can scan and what they contain. WHICH files to hand it — copied
 * out of Storage-Access-Framework selections into the app cache — is an Android
 * sandbox concern handled by SafImporter, not by Go.
 */
object DocumentFinder {

    /**
     * Walk [rootPath] and return the scannable documents ferret-scan recognizes.
     *
     * [rootPath] must be a real filesystem path the process can read (e.g. a
     * directory under the app cache that SafImporter populated).
     */
    fun find(rootPath: String, recursive: Boolean, includeHidden: Boolean = false): FindResult {
        val req = JSONObject().apply {
            put("root", rootPath)
            put("recursive", recursive)
            put("includeHidden", includeHidden)
        }
        // Cross the language boundary. findDocuments never throws; errors come
        // back inside the JSON response.
        val respJSON = Mobile.findDocuments(req.toString())
        return decode(respJSON)
    }

    /**
     * Classify a single already-materialized file: the engine reads its bytes to
     * decide whether it is a scannable document or an unsupported skip. Used by
     * the per-file scan loop so the whole tree is never mirrored at once.
     *
     * [cachePath] is the file's real cache path; [displayName] is the original
     * filename to show. Returns the file bucketed as a document or a skip.
     */
    fun classifyOne(cachePath: String, displayName: String): FindResult {
        // A single-file root: the Go finder reports just that file (finder.go).
        val result = find(cachePath, recursive = false, includeHidden = true)
        return result.copy(
            documents = result.documents.map { it.copy(name = displayName) },
            skippedFiles = result.skippedFiles.map { it.copy(name = displayName) },
        )
    }

    private fun decode(json: String): FindResult {
        val obj = runCatching { JSONObject(json) }.getOrNull()
            ?: return FindResult(fatalError = "Could not decode finder response.")

        val fatal = obj.safeString("error").ifBlank { null }
        return FindResult(
            documents = obj.optJSONArray("documents").mapObjects { d ->
                FoundDocument(
                    // path stays RAW — see safeString's note.
                    path = d.optString("path"),
                    name = d.safeString("name"),
                    ext = d.safeString("ext"),
                    size = d.optLong("size"),
                    sizeHuman = d.safeString("sizeHuman"),
                )
            },
            skippedFiles = obj.optJSONArray("skippedFiles").mapObjects { s ->
                SkippedFile(
                    path = s.optString("path"),
                    name = s.safeString("name"),
                    ext = s.safeString("ext"),
                    size = s.optLong("size"),
                    sizeHuman = s.safeString("sizeHuman"),
                    reason = s.safeString("reason").ifBlank { "Unsupported" },
                )
            },
            totalFiles = obj.optInt("totalFiles"),
            skipped = obj.optInt("skipped"),
            errors = obj.optJSONArray("errors").mapStrings(),
            fatalError = fatal,
        )
    }
}

/** Kotlin facade over `Mobile.scanDocuments` / `Mobile.checkNames`. */
object Scanner {

    /**
     * Scan [paths], returning null when the engine response could not be decoded
     * (empty string, malformed JSON, or missing `results` array) — as opposed to a
     * successful scan that simply found nothing, which returns an empty list. For a
     * security tool this distinction matters: an undecodable response is an engine
     * failure and MUST NOT read as "clean" (A-3, false-negative). The paired Go fix
     * now returns a JSON error object on panic rather than "", but the Android
     * decoder still refuses to treat any empty/garbage input as a clean result.
     * Callers that don't need the distinction use [scan].
     */
    fun scanOrNull(paths: List<String>, checks: List<String> = emptyList(), showMatch: Boolean = false): List<FileFindings>? {
        val req = JSONObject().apply {
            put("paths", JSONArray(paths))
            put("checks", JSONArray(checks))
            put("showMatch", showMatch)
        }
        val resp = Mobile.scanDocuments(req.toString())
        return decode(resp)
    }

    /** [scanOrNull] with a decode failure flattened to an empty list, for callers
     *  that don't distinguish "engine failed" from "found nothing" (e.g. a reveal
     *  re-scan of an already-classified file, or the app-owned sample data). */
    fun scan(paths: List<String>, checks: List<String> = emptyList(), showMatch: Boolean = false): List<FileFindings> =
        scanOrNull(paths, checks, showMatch).orEmpty()

    fun availableChecks(): List<String> =
        runCatching { JSONArray(Mobile.checkNames()) }
            .getOrNull()
            .mapStrings()
            .sorted()

    /** Returns null on an undecodable response (empty/malformed/no `results`), so a
     *  genuine empty scan (a real, parseable `{"results":[]}`) stays distinguishable
     *  from an engine failure. See [scanOrNull]. `internal` for unit tests, which
     *  can't reach the JNI-backed `Mobile` AAR but can exercise this pure decode. */
    internal fun decode(json: String): List<FileFindings>? {
        val obj = runCatching { JSONObject(json) }.getOrNull() ?: return null
        val results = obj.optJSONArray("results") ?: return null

        return results.mapObjects { r ->
            // Assign `ordinal` from the engine's own (deterministic) order BEFORE
            // sorting for display, so it is stable across a reveal re-scan and makes
            // same-shape findings uniquely identifiable (see Finding.id). Mirrors the
            // iOS decode, which folds the enumeration index into the id.
            val findings = r.optJSONArray("findings").mapObjectsIndexed { idx, f ->
                Finding(
                    type = f.optString("type"),
                    validator = f.optString("validator"),
                    confidence = Confidence.from(f.optString("confidence")),
                    confidenceScore = f.optInt("confidenceScore"),
                    line = f.optInt("line"),
                    // Everything below is lifted verbatim out of file CONTENTS, so it
                    // is the other half of the untrusted-text surface alongside names.
                    masked = f.safeString("masked"),
                    matchText = f.safeString("matchText"),
                    rationale = f.safeString("rationale"),
                    verdict = f.optString("verdict"),
                    // Present only on a showMatch (reveal) scan; empty otherwise.
                    contextBefore = f.safeString("contextBefore"),
                    contextAfter = f.safeString("contextAfter"),
                    ordinal = idx,
                )
            }.sortedWith(
                compareBy<Finding> { it.confidence.sortRank }
                    .thenByDescending { it.confidenceScore }
            )

            FileFindings(
                path = r.optString("path"),
                name = r.safeString("name"),
                findingCount = r.optInt("findingCount"),
                high = r.optInt("high"),
                medium = r.optInt("medium"),
                low = r.optInt("low"),
                incomplete = r.optBoolean("incomplete"),
                // Forwarded by the shared facade (mobile-shared/scan.go). safeString,
                // not optString: the engine builds this by interpolating the scanned
                // path, so it is untrusted display text.
                incompleteReason = r.safeString("incompleteReason"),
                // Structured coverage disclosure (engine v2.4.0+). Only `cause` is
                // decoded: the engine's `detail` is internal vocabulary and its `path` is
                // the scratch-copy path, so both are fields we could only ever get wrong
                // by rendering. Not decoding them is a stronger guarantee than remembering
                // not to show them. `cause` still goes through safeString — it is engine
                // text like every other string crossing this boundary.
                notExamined = r.optJSONArray("notExamined").mapObjects {
                    NotExaminedInfo(cause = it.safeString("cause"))
                },
                error = r.safeString("error"),
                findings = findings,
            )
        }
    }
}

// --- small JSON helpers so the decoders above read cleanly ---

/**
 * [JSONObject.optString] with the result neutralized for display — this decode is the
 * boundary where engine- and filesystem-derived text enters the app, so it is the one
 * place a bidi override or zero-width character can be removed once instead of at
 * every render site (see [displaySafe]).
 *
 * Deliberately NOT used for `path`. A path is a functional identifier here: the key
 * of `visibleFindingsByPath`, the argument to opening the file. Rewriting it would
 * break lookups and file access while protecting nothing, because no screen renders a
 * raw path — the ones that need a name from a path use [displaySafeFileName].
 */
private fun JSONObject.safeString(key: String): String = optString(key).displaySafe

private inline fun <T> JSONArray?.mapObjects(transform: (JSONObject) -> T): List<T> {
    if (this == null) return emptyList()
    return (0 until length()).mapNotNull { i -> optJSONObject(i)?.let(transform) }
}

/**
 * Like [mapObjects] but also passes the element's index. The index counts only the
 * objects actually decoded, so a non-object entry doesn't create a gap — keeping
 * ordinals contiguous (0, 1, 2, …) as the display keys expect.
 */
private inline fun <T> JSONArray?.mapObjectsIndexed(transform: (Int, JSONObject) -> T): List<T> {
    if (this == null) return emptyList()
    var index = 0
    return (0 until length()).mapNotNull { i -> optJSONObject(i)?.let { transform(index++, it) } }
}

private fun JSONArray?.mapStrings(): List<String> {
    if (this == null) return emptyList()
    return (0 until length()).map { optString(it) }.filter { it.isNotEmpty() }
}
