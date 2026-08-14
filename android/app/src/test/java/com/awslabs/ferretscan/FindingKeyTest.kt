// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

/**
 * Guards the LazyColumn key contract for the findings list.
 *
 * The scan engine can return two findings with an identical *shape*
 * (validator/type/line/masked) — e.g. one AWS key that matches the same validator
 * twice on one line, or several SSNs on a line that all mask alike. The detail
 * screen keys its LazyColumn on [Finding.id], so those must be UNIQUE or Compose
 * throws on a duplicate key. [Finding.id] folds in [Finding.ordinal] (assigned from
 * the engine's deterministic order in Bridge.decode) to guarantee that — while
 * staying stable across a reveal re-scan (which only fills in matchText).
 */
class FindingKeyTest {

    private fun finding(ordinal: Int) = Finding(
        type = "AWS_ACCESS_KEY",
        validator = "secrets",
        confidence = Confidence.HIGH,
        confidenceScore = 95,
        line = 1,
        masked = "••••••••••••••••••••",
        matchText = "",
        rationale = "",
        verdict = "",
        ordinal = ordinal,
    )

    @Test
    fun sameShapeDifferentOrdinalsGetDistinctIds() {
        // The real-world crash condition: same shape, distinct engine positions.
        assertNotEquals("distinct ordinals must yield distinct ids", finding(0).id, finding(1).id)
    }

    @Test
    fun idKeysAreUniqueForSameShapeFindings() {
        // Mirror the FindingViews LazyColumn key: `it.id`.
        val findings = listOf(finding(0), finding(1), finding(2))
        val keys = findings.map { it.id }
        assertEquals("every row must have a distinct key", keys.size, keys.toSet().size)
    }

    @Test
    fun sameOrdinalSameShapeIsStable() {
        // Stability: an identical finding at the same ordinal keeps the same id, so a
        // reveal re-scan updates the row in place rather than churning it.
        assertEquals(finding(3).id, finding(3).id)
    }
}
