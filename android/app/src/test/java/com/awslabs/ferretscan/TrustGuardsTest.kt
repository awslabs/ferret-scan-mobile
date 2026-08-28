// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the "displayed state equals actual behavior" trust fixes from the UX
 * audit (docs/android-ux-audit-2026-07.md, Theme B):
 *
 * - B1: all-detectors-disabled must be detectable (an empty checks list means
 *   "run ALL" to the engine — the opposite of what the UI shows).
 * - B5: clean verdicts carry their coverage scope (CoverageInfo.caveat).
 * - B6: hide-low-confidence filters at DISPLAY time (visibleFindingsByPath), so
 *   the underlying findings stay complete and toggling never needs a rescan.
 */
class TrustGuardsTest {

    private val allChecks = listOf("SSN", "EMAIL", "CREDIT_CARD")

    // --- B1: allDetectorsDisabled ---

    @Test
    fun allDisabledIsDetected() {
        val s = ScanSettings(disabledChecks = allChecks.toSet())
        assertTrue(s.allDetectorsDisabled(allChecks))
        // And the trap it guards: checksFor would return empty = engine-runs-all.
        assertTrue(s.checksFor(allChecks).isEmpty())
    }

    @Test
    fun partialOrNoneDisabledIsNotFlagged() {
        assertFalse(ScanSettings().allDetectorsDisabled(allChecks))
        assertFalse(ScanSettings(disabledChecks = setOf("SSN")).allDetectorsDisabled(allChecks))
        // Unknown engine list (empty) must not flag — there is nothing to disable.
        assertFalse(ScanSettings(disabledChecks = allChecks.toSet()).allDetectorsDisabled(emptyList()))
    }

    // --- B6: display-time low-confidence filtering ---

    private fun finding(conf: Confidence) = Finding(
        type = "SSN", validator = "ssn", confidence = conf, confidenceScore = 50,
        line = 1, masked = "•••", matchText = "", rationale = "", verdict = "",
    )

    private fun file(path: String, findings: List<Finding>) = FileFindings(
        path = path, name = path.substringAfterLast('/'),
        findingCount = findings.size,
        high = findings.count { it.confidence == Confidence.HIGH },
        medium = findings.count { it.confidence == Confidence.MEDIUM },
        low = findings.count { it.confidence == Confidence.LOW },
        incomplete = false, error = "", findings = findings,
    )

    @Test
    fun aNarrowerLevelFiltersDisplayButKeepsUnderlyingFindings() {
        val state = ScanUiState(
            findingsByPath = mapOf(
                "/a" to file("/a", listOf(finding(Confidence.HIGH), finding(Confidence.LOW))),
            ),
            sensitivity = FindingSensitivity.BALANCED,
        )
        // Displayed: LOW dropped, counts recomputed.
        assertEquals(1, state.visibleFindingsByPath.getValue("/a").findingCount)
        assertEquals(0, state.visibleFindingsByPath.getValue("/a").low)
        assertEquals(1, state.totalFindings)
        // Underlying data intact — toggling the setting back needs no rescan.
        assertEquals(2, state.findingsByPath.getValue("/a").findingCount)
    }

    @Test
    fun everythingShowsEveryBand() {
        val state = ScanUiState(
            findingsByPath = mapOf("/a" to file("/a", listOf(finding(Confidence.LOW)))),
            sensitivity = FindingSensitivity.EVERYTHING,
        )
        assertEquals(1, state.totalFindings)
        assertEquals(1, state.totalLow)
    }

    @Test
    fun cleanFilesReflectsDisplayedFindings() {
        // A file with ONLY low findings counts as clean at BALANCED — consistent with
        // every other displayed total.
        val state = ScanUiState(
            documents = listOf(FoundDocument("/a", "a.txt", ".txt", 1, "1 B")),
            findingsByPath = mapOf("/a" to file("/a", listOf(finding(Confidence.LOW)))),
            sensitivity = FindingSensitivity.BALANCED,
        )
        assertEquals(0, state.filesWithHits)
        assertEquals(1, state.cleanFiles)
    }

    // --- B5: coverage caveat on clean verdicts ---

    @Test
    fun fullCoverageHasNoCaveat() {
        assertNull(coverage(12, 12, FindingSensitivity.EVERYTHING).caveat)
    }

    @Test
    fun narrowedDetectorsProduceCaveat() {
        assertEquals("9 of 12 detectors", coverage(9, 12, FindingSensitivity.EVERYTHING).caveat)
    }

    @Test
    fun eachNarrowerLevelNamesTheBandsItWithheld() {
        // The wording is the honesty contract, not chrome: a flat "low-confidence hidden"
        // at HIGH_ONLY would claim only lows were withheld while the MEDIUM band was gone
        // too — a disclosure that reads complete while being wrong.
        assertEquals("low-confidence hidden", coverage(12, 12, FindingSensitivity.BALANCED).caveat)
        assertEquals("high-risk findings only", coverage(12, 12, FindingSensitivity.HIGH_ONLY).caveat)
    }

    @Test
    fun bothNarrowingsCombine() {
        assertEquals(
            "9 of 12 detectors · high-risk findings only",
            coverage(9, 12, FindingSensitivity.HIGH_ONLY).caveat,
        )
    }

    @Test
    fun unknownDetectorListYieldsNoDetectorCaveat() {
        // Engine list not loaded (0 total): don't claim narrowed coverage we can't prove.
        assertNull(coverage(0, 0, FindingSensitivity.EVERYTHING).caveat)
    }

    private fun coverage(enabled: Int, total: Int, sensitivity: FindingSensitivity) =
        CoverageInfo(enabledDetectors = enabled, totalDetectors = total, sensitivity = sensitivity)

    // --- E3: scan-history persistence is on by default but opt-out-able ---

    @Test
    fun saveScanHistoryDefaultsOn() {
        // Default preserves existing behavior (Insights records every scan)…
        assertTrue(ScanSettings().saveScanHistory)
    }

    @Test
    fun saveScanHistoryIsIndependentlyToggleable() {
        // …and can be turned off without disturbing other settings (recordCompletedScan
        // gates on this flag; the pure contract is that it's a standalone opt-out).
        val off = ScanSettings(
            recursive = false, includeHidden = true, sensitivity = FindingSensitivity.BALANCED,
            rememberLastFolder = true, disabledChecks = setOf("SSN"),
        ).copy(saveScanHistory = false)
        assertFalse(off.saveScanHistory)
        assertFalse(off.recursive)
        assertTrue(off.includeHidden)
        assertTrue(off.rememberLastFolder)
        assertEquals(setOf("SSN"), off.disabledChecks)
    }
}
