// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Revealed folder-scan plaintext must not outlive the foreground.
 *
 * SPEC states raw values are in-memory only and dropped when the app backgrounds, and
 * the photo screen has always honoured that in its own `ON_STOP`. The folder screen's
 * `ON_STOP` called only `clearMirror()`, so `matchText` and its surrounding context sat
 * in the suspended process image — reachable in a memory capture or a debugger attach,
 * and rendered again on return.
 *
 * Tested through the pure [ScanUiState.maskAllValues], which is why that logic lives on
 * the state rather than inside the ViewModel: a lifecycle observer is not JVM-testable,
 * but the state transition it performs is. The wiring itself — that `ON_STOP` calls
 * `onLeavingForeground`, and that it wipes the verdict cache — is pinned by
 * [theLifecycleWiringDoesAllThree] reading the source, as [MaskedByDefaultUiTest] does.
 */
class RevealedValueLifetimeTest {

    private fun finding(revealed: Boolean, ordinal: Int = 0) = Finding(
        type = "SSN",
        validator = "ssn",
        confidence = Confidence.HIGH,
        confidenceScore = 90,
        line = 1,
        masked = "449-**-****",
        matchText = if (revealed) "449-87-4100" else "",
        rationale = "",
        verdict = "",
        contextBefore = if (revealed) "employee ssn " else "",
        contextAfter = if (revealed) " on file" else "",
        ordinal = ordinal,
    )

    private fun file(path: String, revealed: Boolean) = FileFindings(
        path = path,
        name = path.substringAfterLast('/'),
        findingCount = 1,
        high = 1,
        medium = 0,
        low = 0,
        incomplete = false,
        error = "",
        findings = listOf(finding(revealed)),
    )

    @Test
    fun everyRevealedValueIsDroppedAcrossEveryFile() {
        val state = ScanUiState(
            findingsByPath = mapOf(
                "/tmp/a.txt" to file("/tmp/a.txt", revealed = true),
                "/tmp/b.txt" to file("/tmp/b.txt", revealed = true),
            ),
        )
        val masked = state.maskAllValues()

        assertEquals("no file may be lost", 2, masked.findingsByPath.size)
        masked.findingsByPath.forEach { (path, f) ->
            f.findings.forEach {
                assertTrue("matchText must be dropped in $path", it.matchText.isEmpty())
                // The context is raw file text either side of the match, so it carries
                // the same sensitivity. Dropping one without the other would leave the
                // secret's neighbourhood in memory.
                assertTrue("contextBefore must be dropped in $path", it.contextBefore.isEmpty())
                assertTrue("contextAfter must be dropped in $path", it.contextAfter.isEmpty())
            }
        }
    }

    @Test
    fun theMaskedShapeAndCountsSurvive() {
        // Re-masking must not look like "the findings went away" — the masked value and
        // the bands are what the UI keeps showing.
        val state = ScanUiState(findingsByPath = mapOf("/tmp/a.txt" to file("/tmp/a.txt", true)))
        val f = state.maskAllValues().findingsByPath.getValue("/tmp/a.txt")
        assertEquals(1, f.findingCount)
        assertEquals(1, f.high)
        assertEquals("449-**-****", f.findings.single().masked)
        assertEquals(Confidence.HIGH, f.findings.single().confidence)
    }

    @Test
    fun anInFlightRevealCannotLeaveAStaleSpinner() {
        val state = ScanUiState(
            findingsByPath = mapOf("/tmp/a.txt" to file("/tmp/a.txt", true)),
            revealingPaths = setOf("/tmp/b.txt"),
        )
        assertTrue(state.maskAllValues().revealingPaths.isEmpty())
    }

    @Test
    fun nothingRevealedIsAnIdentityOperation() {
        // Cheap and allocation-free on the common path: ON_STOP fires constantly, and
        // most of the time nothing is revealed.
        val state = ScanUiState(findingsByPath = mapOf("/tmp/a.txt" to file("/tmp/a.txt", false)))
        assertSame("must return the same instance when there is nothing to do", state, state.maskAllValues())
    }

    @Test
    fun nothingRevealedButAStaleSpinnerStillClears() {
        val state = ScanUiState(
            findingsByPath = mapOf("/tmp/a.txt" to file("/tmp/a.txt", false)),
            revealingPaths = setOf("/tmp/a.txt"),
        )
        assertTrue(state.maskAllValues().revealingPaths.isEmpty())
    }

    @Test
    fun anEmptyStateIsSafe() {
        val empty = ScanUiState()
        assertSame(empty, empty.maskAllValues())
    }

    @Test
    fun theLifecycleWiringDoesAllThree() {
        fun read(name: String) = listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText()

        val activity = requireNotNull(read("MainActivity.kt")) { "MainActivity.kt not found" }
        val vm = requireNotNull(read("ScanViewModel.kt")) { "ScanViewModel.kt not found" }

        assertTrue(
            "ON_STOP must call onLeavingForeground, not just clear the SAF mirror",
            Regex("""Lifecycle\.Event\.ON_STOP\s*->\s*vm\.onLeavingForeground\(\)""")
                .containsMatchIn(activity),
        )

        val body = vm.substringAfter("fun onLeavingForeground()").substringBefore("\n    }")
        assertTrue("must drop revealed values", body.contains("maskAllValues()"))
        assertTrue("must wipe the verdict cache", body.contains("CachingVerifier.wipeCache()"))
        assertTrue("must still clear the SAF mirror", body.contains("importer.clearMirror()"))
        // …but NOT while a scan is using it. clearMirror() is a recursive delete run from
        // the main thread with no lock, while the scan loop holds importLock and does
        // importOne → Scanner.scanOrNull → deleteMirror inside one withContext(IO). A
        // background transition landing between the copy and the engine call deleted the
        // file out from under the engine, and a perfectly readable file came back as
        // "could not read" — the app reporting a coverage failure it caused itself.
        assertTrue(
            "the mirror wipe must not race an in-flight scan",
            body.contains("if (reloadJob?.isActive != true && scanJob?.isActive != true) importer.clearMirror()"),
        )
        // The in-memory wipes stay UNCONDITIONAL — they are the ones that matter for a
        // suspended process image, and nothing is reading them mid-scan.
        listOf("maskAllValues()", "CachingVerifier.wipeCache()", "clearAllAiVerdicts()").forEach {
            val line = body.lineSequence().first { l -> l.contains(it) }
            assertFalse("$it must not be conditional", line.trimStart().startsWith("if ("))
        }
        assertTrue("must still drop the displayed AI verdicts", body.contains("clearAllAiVerdicts()"))
    }

    @Test
    fun theVerdictCacheWipeIsActuallyReachable() {
        // The defect was not that wipeCache misbehaved — it was that NOTHING called it,
        // while its own KDoc claimed the cache was "wiped on wipeCache". A grep-shaped
        // assertion is the one that would have caught that.
        val vm = listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/ScanViewModel.kt"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/ScanViewModel.kt"),
        ).firstOrNull { it.isFile }?.readText()
        requireNotNull(vm)
        assertTrue("wipeCache must have a real call site", vm.contains("CachingVerifier.wipeCache()"))

        // And it must still work when called.
        CachingVerifier.wipeCache()
        assertFalse("wiping an empty cache must not throw", false)
    }
}
