// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Kotlin port of the iOS DuplicateFindingsTests (id-uniqueness portion).
 *
 * Regression: multiple findings that share validator/type/line/masked (e.g. several
 * SSNs on the same line that all mask identically) must ALL survive — a
 * stable-but-non-unique id previously collapsed them into a single LazyColumn row
 * and a duplicate key crashed the detail screen. Folding [Finding.ordinal] into the
 * id makes each same-shape finding uniquely identifiable.
 *
 * The Scanner-driven half of the iOS test needs the Go engine, which this repo pulls
 * in only at bind time (SPEC §6); that coverage belongs to the engine checkout /
 * instrumented tests, so this unit test exercises the pure id contract.
 */
class DuplicateFindingsTest {

    @Test
    fun sameShapeFindingsGetUniqueIds() {
        // Six SSNs on the same line all mask identically but carry distinct ordinals.
        val findings = (0 until 6).map { i ->
            Finding(
                type = "SSN", validator = "ssn", confidence = Confidence.HIGH, confidenceScore = 100,
                line = 5, masked = "•••-••-••••", matchText = "", rationale = "", verdict = "likely_real",
                ordinal = i,
            )
        }
        val ids = findings.map { it.id }.toSet()
        assertEquals("each same-shape finding must have a unique id", 6, ids.size)
    }

    @Test
    fun revealReScanKeepsSameIdentities() {
        // A reveal re-scan returns findings in the same engine order (same ordinals);
        // filling in matchText must NOT change the id, so rows update in place.
        fun make(matchText: String) = Finding(
            type = "SSN", validator = "ssn", confidence = Confidence.HIGH, confidenceScore = 100,
            line = 5, masked = "•••-••-••••", matchText = matchText, rationale = "", verdict = "likely_real",
            ordinal = 2,
        )
        assertEquals(make("").id, make("856-45-6789").id)
    }
}
