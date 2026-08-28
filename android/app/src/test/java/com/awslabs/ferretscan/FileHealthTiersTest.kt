// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Pins the File Health tier accessors on [ScanUiState] that drive the four-tier
 * Dashboard health bar (red high-risk / orange other-findings / green clean / gray
 * skipped). The load-bearing invariant is that the high-risk and other-findings
 * tiers partition the files-with-hits set exactly — no file double-counted, none
 * dropped — so the stacked bar's segments sum to the true total.
 */
class FileHealthTiersTest {

    private fun finding(conf: Confidence, line: Int) = Finding(
        type = "X", validator = "x", confidence = conf, confidenceScore = 80,
        line = line, masked = "•••", matchText = "", rationale = "", verdict = "uncertain",
    )

    private fun doc(name: String) = FoundDocument("/x/$name", name, ".txt", 10, "10 B")

    private fun ff(path: String, name: String, fs: List<Finding>) = FileFindings(
        path = path, name = name, findingCount = fs.size,
        high = fs.count { it.confidence == Confidence.HIGH },
        medium = fs.count { it.confidence == Confidence.MEDIUM },
        low = fs.count { it.confidence == Confidence.LOW },
        incomplete = false, error = "", findings = fs,
    )

    // hi.txt: 1 high + 1 medium (a high-risk file). mid.txt: 1 medium (findings, no
    // high). clean.txt: no findings. Plus 2 skipped files.
    private fun state() = ScanUiState(
        documents = listOf(doc("hi.txt"), doc("mid.txt"), doc("clean.txt")),
        findingsByPath = mapOf(
            "/x/hi.txt" to ff("/x/hi.txt", "hi.txt", listOf(
                finding(Confidence.HIGH, 1), finding(Confidence.MEDIUM, 2),
            )),
            "/x/mid.txt" to ff("/x/mid.txt", "mid.txt", listOf(finding(Confidence.MEDIUM, 5))),
            "/x/clean.txt" to ff("/x/clean.txt", "clean.txt", emptyList()),
        ),
        skipped = 2,
        contentScanCompleted = true,
    )

    @Test
    fun highRiskAndOtherFindingsPartitionTheFilesWithHits() {
        val s = state()
        assertEquals(1, s.filesWithHigh)              // hi.txt
        assertEquals(1, s.filesWithFindingsNoHigh)    // mid.txt
        assertEquals(2, s.filesWithHits)              // hi.txt + mid.txt
        // The invariant the four-tier bar depends on: the two finding tiers sum to
        // exactly filesWithHits (no double-count, no gap).
        assertEquals(s.filesWithHits, s.filesWithHigh + s.filesWithFindingsNoHigh)
        assertEquals(1, s.cleanFiles)                 // clean.txt
    }

    @Test
    fun allTiersAreZeroWhenNothingScanned() {
        val s = ScanUiState()
        assertEquals(0, s.filesWithHigh)
        assertEquals(0, s.filesWithFindingsNoHigh)
        assertEquals(0, s.filesWithHits)
        assertEquals(0, s.cleanFiles)
    }

    @Test
    fun aNarrowerLevelCanEmptyAFilesTierWithoutBreakingThePartition() {
        // A file whose only finding is low-confidence drops out of "with findings"
        // at BALANCED — but the partition invariant must still hold.
        val s = ScanUiState(
            documents = listOf(doc("low.txt")),
            findingsByPath = mapOf(
                "/x/low.txt" to ff("/x/low.txt", "low.txt", listOf(finding(Confidence.LOW, 1))),
            ),
            sensitivity = FindingSensitivity.BALANCED,
            contentScanCompleted = true,
        )
        assertEquals(0, s.filesWithHigh)
        assertEquals(0, s.filesWithFindingsNoHigh)
        assertEquals(0, s.filesWithHits)
        assertEquals(s.filesWithHits, s.filesWithHigh + s.filesWithFindingsNoHigh)
        assertEquals(1, s.cleanFiles)                 // now reads as clean
    }
}
