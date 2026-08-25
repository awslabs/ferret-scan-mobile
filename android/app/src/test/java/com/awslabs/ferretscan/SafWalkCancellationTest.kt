// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The SAF tree walk must be interruptible.
 *
 * `SafImporter.enumerate` needs a `Context` and `DocumentFile`, both Android framework
 * types with no JVM stand-in, so the walk itself cannot be driven here. What CAN be
 * pinned is the property that made it uninterruptible — a non-suspending recursion with
 * no cancellation point — and the reason there is deliberately no entry cap, since a
 * later reviewer reading the issue would otherwise reasonably add one.
 *
 * Structural, like [ManifestPermissionsTest] and [MaskedByDefaultUiTest].
 */
class SafWalkCancellationTest {

    private val src: String by lazy {
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/SafImporter.kt"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/SafImporter.kt"),
        ).firstOrNull { it.isFile }?.readText()
            ?: error("SafImporter.kt not found")
    }

    @Test
    fun theWalkIsSuspendingSoCancellationCanReachIt() {
        // Both halves have to be suspend: a suspend entry point calling a blocking
        // recursion would still be uninterruptible once inside it.
        assertTrue(
            "enumerate must be suspending",
            Regex("""suspend fun enumerate\(""").containsMatchIn(src),
        )
        assertTrue(
            "the recursive walk must be suspending too",
            Regex("""private suspend fun collect\(""").containsMatchIn(src),
        )
    }

    @Test
    fun thereIsACancellationCheckInsideTheChildLoop() {
        // Per CHILD, not per directory. One directory holding a very large number of
        // files is the ordinary shape, and a per-directory check would not interrupt
        // inside it — so the assertion is about WHERE the check sits.
        val loop = src.substringAfter("for (child in children) {").substringBefore("\n        }")
        assertTrue(
            "the child loop must have a cancellation point",
            loop.contains("ensureActive()"),
        )
    }

    @Test
    fun theWalkIsNotCappedByBreadthOrTotalEntries() {
        // Asserted as an explicit DECISION, not an oversight. Scanning a whole device is
        // a legitimate thing to ask for, and a cap would silently stop enumerating
        // partway — a false negative in a tool whose job is finding things. The
        // threat model accepts the unbounded walk (D-1) precisely because the user
        // chose the folder and can now stop it.
        assertFalse(
            "no total-entry cap: a cap would silently truncate a legitimate large scan",
            src.contains("MAX_TOTAL_ENTRIES") || src.contains("MAX_ENTRIES"),
        )
        assertFalse("no breadth cap either", src.contains("MAX_BREADTH") || src.contains("MAX_CHILDREN"))
        assertTrue(
            "and the reason is written down where someone would otherwise add one",
            src.contains("DELIBERATELY NOT CAPPED"),
        )
    }

    @Test
    fun theDepthCapIsKeptBecauseItGuardsSomethingElse() {
        // Depth is not the same control: a cyclic or maliciously deep provider tree
        // overflows the stack (CWE-674), which no amount of user patience makes safe.
        // Removing it along with "the caps" would be the wrong reading of this fix.
        assertTrue("the depth guard must remain", src.contains("MAX_TREE_DEPTH"))
        assertTrue(
            "and must still be enforced in the walk",
            Regex("""if \(depth >= MAX_TREE_DEPTH\) return""").containsMatchIn(src),
        )
    }

    @Test
    fun theCallerStillHoldsTheImportLockAcrossTheWalk() {
        // Why cancellability matters beyond responsiveness: enumerate runs inside
        // importLock.withLock, so an uninterruptible walk held the mutex for its whole
        // duration and the next scan queued behind it. If this ever stops being true the
        // reasoning in enumerate's KDoc needs revisiting.
        val vm = listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/ScanViewModel.kt"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/ScanViewModel.kt"),
        ).firstOrNull { it.isFile }?.readText() ?: error("ScanViewModel.kt not found")

        val locked = vm.substringAfter("importLock.withLock {").substringBefore("\n            }")
        assertTrue(
            "enumerate is still called under the import lock",
            locked.contains("importer.enumerate("),
        )
    }
}
