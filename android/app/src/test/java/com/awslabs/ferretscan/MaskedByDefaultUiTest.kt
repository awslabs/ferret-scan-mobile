// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the masked-by-default rendering contract at the two places a raw value
 * may legitimately appear on screen, by reading the composable sources as text.
 *
 * Why a source test rather than a Compose UI test: both rows are `private`
 * composables and the assertions here are about which FIELD is bound to the
 * value line, not about layout. A UI test can prove "dots are visible" for one
 * fixture; only this can prove `matchText` is *unreachable* from the aggregated
 * list at all. It is the same reasoning as [ManifestPermissionsTest] — the
 * defect being guarded changes no Kotlin API and would fail no other test.
 *
 * The contract:
 *  - `Sheets.kt` `FlatFindingRow` (the aggregated "All Results → Findings" list)
 *    has NO reveal affordance — reveal is per-finding inside a file, where the
 *    re-scan that fetches raw values happens. So that row must bind `masked`
 *    and must never reference `matchText`. Mirrors iOS's All Findings row, which
 *    shows the shape-preserving mask under each finding title.
 *  - `FindingViews.kt` `FindingRow` (inside a file) is the ONE row allowed to
 *    show `matchText`, and only behind the `revealed` flag.
 */
class MaskedByDefaultUiTest {

    private fun source(name: String): String {
        // Gradle runs unit tests with app/ as the working dir; fall back to the
        // repo-root-relative path so the test is location-robust.
        val candidates = listOf(
            File("src/main/java/com/awslabs/ferretscan/$name"),
            File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        )
        val found = candidates.firstOrNull { it.isFile }
        requireNotNull(found) { "$name not found (looked in: $candidates)" }
        return found.readText()
    }

    /**
     * The body of a composable, from its signature up to the next top-level function.
     * Matches `fun Name(` with any leading modifiers so it doesn't break when a
     * composable's visibility changes (e.g. `private fun` → `fun`).
     */
    private fun bodyOf(src: String, composableName: String): String {
        val signature = Regex("""\bfun\s+$composableName\s*\(""").find(src)
        requireNotNull(signature) { "composable not found: $composableName" }
        val rest = src.substring(signature.range.last + 1)
        // The next top-level declaration ends this body (column-0 `fun`, with or
        // without modifiers, or a column-0 annotation introducing one).
        val end = Regex("""\n(?:@|(?:internal |private |public )?fun )""")
            .find(rest)?.range?.first ?: rest.length
        return rest.substring(0, end)
    }

    @Test
    fun aggregatedFindingsRowShowsTheMaskedShapeAndNeverTheRawValue() {
        val body = bodyOf(source("Sheets.kt"), "FlatFindingRow")

        // It must render the mask: this is what makes "masked by default" visible at
        // the top level instead of only after drilling into a file (the regression —
        // the row showed type + file/line only, while iOS showed the masked value).
        assertTrue(
            "FlatFindingRow must render the masked value (f.masked) — iOS shows it " +
                "and it is what demonstrates masked-by-default in the findings list",
            body.contains("f.masked"),
        )
        // And it must never reach for the raw value. There is no reveal in this list,
        // so a `matchText` reference here could only leak an unmasked value.
        assertFalse(
            "FlatFindingRow must NEVER reference matchText — the aggregated list has " +
                "no reveal affordance, so a raw value here would be an unguarded leak",
            body.contains("matchText"),
        )
    }

    @Test
    fun perFileFindingRowOnlyShowsTheRawValueWhenRevealed() {
        val body = bodyOf(source("FindingViews.kt"), "FindingRow")

        // This row IS allowed to show the raw value — it is where reveal lives — but
        // every *rendering* use must be gated on `revealed`. Two non-rendering uses are
        // legitimate and excluded: the definition of `revealed` itself (which tests
        // whether a raw value was even fetched) and prose in comments.
        val code = body.lines()
            .map { it.substringBefore("//") }
            .filter { it.contains("finding.matchText") }
        assertTrue("expected FindingRow to reference finding.matchText at all", code.isNotEmpty())

        val ungated = code.filterNot { line ->
            // The `revealed` guard: `reveal && finding.matchText.isNotEmpty()`.
            line.contains("finding.matchText.isNotEmpty()") ||
                // A rendering use, correctly gated: `if (revealed) finding.matchText else ...`.
                Regex("""if\s*\(revealed\)\s*finding\.matchText""").containsMatchIn(line)
        }
        assertTrue(
            "every rendering use of finding.matchText in FindingRow must be gated on " +
                "`revealed` — ungated: $ungated",
            ungated.isEmpty(),
        )
        // And the masked shape must remain the else-branch, i.e. the default.
        assertTrue(
            "the un-revealed branch must render finding.masked",
            body.contains("else finding.masked"),
        )
    }
}
