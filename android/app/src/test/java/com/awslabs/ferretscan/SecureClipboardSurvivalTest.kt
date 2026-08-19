// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pins the clipboard auto-clear against the platform rule that makes the obvious
 * implementations wrong: **clearing the clipboard requires window focus.**
 * `ClipboardService.clearPrimaryClip` gates on `clipboardAccessAllowed` and otherwise
 * returns silently, so a clear attempted from the background is a no-op that looks
 * like success.
 *
 * Structural, like [ManifestPermissionsTest] and [MaskedByDefaultUiTest], and for the
 * same reason: the defect being guarded is a *rewrite* of this mechanism into a shape
 * that no behavioural test would catch. `ClipboardManager` is a non-functional stub
 * under JVM unit tests, so a test that called `copy()` would prove nothing about
 * clearing — while a background clear silently doing nothing is precisely the
 * regression to prevent. So these read the source and assert its shape.
 *
 * Verified against AOSP
 * `services/core/java/com/android/server/clipboard/ClipboardService.java`: both
 * `clearPrimaryClip` and the `setPrimaryClip` path check
 * `clipboardAccessAllowed(OP_WRITE_CLIPBOARD, …)`, which permits only the default IME
 * or the focused app.
 */
class SecureClipboardSurvivalTest {

    private fun read(name: String): String {
        val candidates = listOf(
            File("src/main/java/com/awslabs/ferretscan/$name"),
            File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        )
        val found = candidates.firstOrNull { it.isFile }
        requireNotNull(found) { "$name not found (looked in: $candidates)" }
        return found.readText()
    }

    private val clipboard: String by lazy { read("SecureClipboard.kt") }
    private val activity: String by lazy { read("MainActivity.kt") }

    @Test
    fun theDeadlineRidesInTheClipSoItSurvivesProcessDeath() {
        // The in-memory `counter` resets when the process does, so a restarted process
        // cannot recognise its own clip by token. The durable marker and deadline have
        // to live in the clip's own extras, which the system clipboard service keeps.
        assertTrue(
            "SecureClipboard must write a durable sensitivity marker into the clip extras",
            clipboard.contains("clip_sensitive"),
        )
        assertTrue(
            "SecureClipboard must write the clear deadline into the clip extras",
            clipboard.contains("clip_clear_at"),
        )
        assertTrue(
            "the deadline must be an absolute wall-clock time, so another process can " +
                "compare against it",
            Regex("""CLEAR_AT_KEY,\s*System\.currentTimeMillis\(\)""").containsMatchIn(clipboard),
        )
    }

    @Test
    fun theDurableMarkerIsOnlyWrittenWhenAnAutoClearWasRequested() {
        // A mask copy is safe to leave, and clearAfterSeconds = 0 means "keep until
        // overwritten" — reaping either would be a bug, not extra safety. Both are
        // folded into one `autoClear` predicate so the marker cannot drift away from
        // the timer that honours it.
        assertTrue(
            "copy() must derive a single autoClear predicate from isSensitive and " +
                "clearAfterSeconds",
            Regex("""val autoClear\s*=\s*isSensitive\s*&&\s*clearAfterSeconds\s*>\s*0""")
                .containsMatchIn(clipboard),
        )
        val markerBlock = clipboard.substringAfter("if (autoClear) {").substringBefore("}")
        assertTrue(
            "the durable marker must be written only inside the autoClear branch",
            markerBlock.contains("SENSITIVE_KEY") && markerBlock.contains("CLEAR_AT_KEY"),
        )
    }

    @Test
    fun theReaperRunsOnlyWhereThePlatformPermitsAClipboardWrite() {
        assertTrue(
            "SecureClipboard must expose a reaper for a clip whose clear never landed",
            clipboard.contains("fun reapIfDue("),
        )
        // onWindowFocusChanged is the callback that reports the one state in which the
        // platform allows the write. onCreate/onResume do not guarantee focus, so a
        // reaper called from either would silently fail to clear.
        val focusHook = activity.substringAfter("override fun onWindowFocusChanged(")
            .substringBefore("\n    }")
        assertTrue(
            "MainActivity must reap from onWindowFocusChanged — clipboard writes need " +
                "window focus on Android 10+",
            focusHook.contains("SecureClipboard.reapIfDue"),
        )
        assertTrue(
            "the reap must be guarded on actually having focus",
            Regex("""if\s*\(hasFocus\)""").containsMatchIn(focusHook),
        )
    }

    @Test
    fun theClearIsNotDelegatedToBackgroundWork() {
        // WorkManager is the obvious way to outlive process death, and this repo already
        // uses it for ScanReminder — which is exactly why this needs pinning. A worker
        // runs without focus, so its clear would be the silent no-op above: protection
        // in appearance only. If this assertion ever fails, read SecureClipboard's class
        // comment before "fixing" it.
        // Asserted on USE, not on the word: the class comment names WorkManager to
        // explain why it was rejected, and a test that forbade the mention would forbid
        // the explanation — which is the part that stops the next person reaching for it.
        assertFalse(
            "clipboard clearing must not be moved to WorkManager — a background worker " +
                "has no window focus, so clearPrimaryClip silently does nothing",
            clipboard.contains("import androidx.work") ||
                clipboard.contains("WorkManager.getInstance"),
        )
        // Clearing when the app merely stops would break the feature's main use: leaving
        // the app is how a copied value gets pasted somewhere.
        assertFalse(
            "SecureClipboard must not clear on stop — the user leaves the app to paste",
            Regex("""fun onStop|override fun onPause""").containsMatchIn(clipboard),
        )
    }

    @Test
    fun clearingNeverMaterialisesTheSecretAgain() {
        // primaryClipDescription carries the extras the token check needs; primaryClip
        // would pull the copied value itself back into the process for no reason.
        assertFalse(
            "read the clip DESCRIPTION for the token check, not the clip itself",
            clipboard.contains("cm.primaryClip?."),
        )
        assertTrue(
            "the token check must read primaryClipDescription",
            clipboard.contains("cm.primaryClipDescription?."),
        )
    }
}
