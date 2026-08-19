// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import androidx.core.content.getSystemService

/**
 * Copies a finding value to the clipboard with privacy hardening, and — for a raw
 * (revealed) value — auto-clears it after the user's configured interval so a
 * copied secret doesn't linger where other apps, a clipboard-history UI, or
 * Universal-Clipboard-style sync could read it. The Android analog of iOS
 * `SecureClipboard` (which uses `UIPasteboard.expirationDate`); Android has no
 * native pasteboard expiry, so this schedules the clear itself.
 *
 * On Android 13+ (API 33) the clip is also flagged **sensitive** so the system
 * clipboard preview redacts it and it's excluded from clipboard history.
 *
 * ## Why the clear is armed twice
 *
 * The platform constraint that shapes this whole file: **clearing the clipboard
 * requires window focus.** `ClipboardService.clearPrimaryClip` gates on
 * `clipboardAccessAllowed(OP_WRITE_CLIPBOARD, …)`, which permits only the default IME
 * or the app that currently holds focus, and otherwise `return`s — a silent no-op, not
 * an exception (AOSP `services/core/java/com/android/server/clipboard/ClipboardService.java`,
 * Android 10+).
 *
 * A single in-process timer therefore under-delivers in the two commonest cases:
 *
 *  - the user copies a secret and switches to another app to paste it — which is the
 *    entire point of copying — so the timer fires unfocused and clears nothing;
 *  - the process is killed (swipe-away, low-memory) and the timer dies with it.
 *
 * Either way the raw value stays on the clipboard. So the deadline is written **into
 * the clip's own extras**, which live in the system clipboard service and are readable
 * by a later process, and [reapIfDue] settles up the moment the app next holds focus.
 * The guarantee is: cleared on time while the app is in front, and otherwise no later
 * than the next time Ferret Scan comes to the front.
 *
 * ## Two approaches deliberately not taken
 *
 *  - **WorkManager** (as [ScanReminder] uses) would survive process death, but a
 *    worker runs without focus, so its clear would be the silent no-op above. It would
 *    look like protection while providing none — worse than not having it.
 *  - **Clearing in `onStop`** is what the desktop build does at terminate, and it is
 *    wrong here: leaving the app is the normal way to paste, so it would break the
 *    feature for its main use.
 *
 * ## Residual exposure, stated plainly
 *
 * If the user never reopens the app, the value stays until the platform's own sweep —
 * AOSP clears the clipboard after `DEFAULT_CLIPBOARD_TIMEOUT_MILLIS` (3,600,000 ms),
 * where the device enables that. No app can do better: clearing from the background is
 * not permitted on Android 10+, by design.
 */
object SecureClipboard {

    private const val LABEL = "Ferret Scan value"
    // A private marker so the delayed clear only wipes OUR clip — never something
    // the user copied elsewhere in between.
    private const val TOKEN_KEY = "com.awslabs.ferretscan.clip_token"
    // Durable across process death, unlike TOKEN_KEY's in-memory `counter`: these ride
    // in the clip itself, so a restarted process can recognise a clip it left behind
    // and know when it was due to go. Written ONLY when an auto-clear was actually
    // requested, so a "keep until overwritten" copy (clearAfterSeconds = 0) and a
    // non-sensitive mask copy are never reaped.
    private const val SENSITIVE_KEY = "com.awslabs.ferretscan.clip_sensitive"
    private const val CLEAR_AT_KEY = "com.awslabs.ferretscan.clip_clear_at"

    // Ceiling on a re-armed delay. The deadline is wall-clock, so a backwards clock
    // change could otherwise yield an absurd remaining interval; clamping errs toward
    // clearing sooner, which is the safe direction for a secret.
    private const val MAX_REARM_MS = 10L * 60L * 1000L

    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingClear: Runnable? = null
    // Monotonic per-copy id so a scheduled clear only wipes the clip it was
    // scheduled for (not something the user copied elsewhere in between).
    private var counter: Long = 0L

    /**
     * Copy [value] to the clipboard. [isSensitive] is true for a revealed raw value
     * (mask copies are not sensitive). [clearAfterSeconds] auto-clears a sensitive
     * copy after N seconds; 0 = keep until overwritten. Mask copies are never
     * auto-cleared (they're already safe to leave).
     */
    fun copy(context: Context, value: String, isSensitive: Boolean, clearAfterSeconds: Int) {
        val cm = context.applicationContext.getSystemService<ClipboardManager>() ?: return
        val token = ++counter
        val autoClear = isSensitive && clearAfterSeconds > 0
        val clip = ClipData.newPlainText(LABEL, value).apply {
            description.extras = PersistableBundle().apply {
                putLong(TOKEN_KEY, token)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && isSensitive) {
                    putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                }
                if (autoClear) {
                    putBoolean(SENSITIVE_KEY, true)
                    putLong(CLEAR_AT_KEY, System.currentTimeMillis() + clearAfterSeconds * 1000L)
                }
            }
        }
        cm.setPrimaryClip(clip)

        // Cancel any prior scheduled clear; only the latest copy owns the timer.
        pendingClear?.let(mainHandler::removeCallbacks)
        pendingClear = null

        if (autoClear) {
            val scheduledToken = token
            val clear = Runnable { clearIfOurs(context, scheduledToken) }
            pendingClear = clear
            mainHandler.postDelayed(clear, clearAfterSeconds * 1000L)
        }
    }

    /**
     * Settle up a clip left behind by a timer that never got to run — because the app
     * was in the background when it fired, or because the process died first. Call this
     * only where the app **holds window focus**, since that is the one state in which
     * the platform permits a clipboard write (see the class comment).
     *
     * Three outcomes, on our own auto-clear clip only:
     *  - deadline passed (or missing) → clear now;
     *  - deadline still ahead → re-arm in this process, since the timer that was going
     *    to honour it is gone;
     *  - not ours, not sensitive, or "keep until overwritten" → left alone, as is a
     *    value the user copied from another app.
     */
    fun reapIfDue(context: Context) {
        val cm = context.applicationContext.getSystemService<ClipboardManager>() ?: return
        // primaryClipDescription, not primaryClip: the description carries the extras we
        // need without materialising the copied secret back into this process.
        val extras = cm.primaryClipDescription?.extras ?: return
        if (!extras.getBoolean(SENSITIVE_KEY, false)) return

        val clearAt = extras.getLong(CLEAR_AT_KEY, 0L)
        val remaining = clearAt - System.currentTimeMillis()
        pendingClear?.let(mainHandler::removeCallbacks)
        pendingClear = null

        if (clearAt == 0L || remaining <= 0L) {
            clearNow(cm)
            return
        }
        // Re-arm against the token the CLIP carries, not `counter` — this process may
        // never have issued that token, so the in-memory counter is meaningless here.
        // Reading it back keeps the "only wipe our own clip" guarantee intact.
        val token = extras.getLong(TOKEN_KEY, 0L)
        val clear = Runnable { clearIfOurs(context, token) }
        pendingClear = clear
        mainHandler.postDelayed(clear, remaining.coerceAtMost(MAX_REARM_MS))
    }

    /**
     * Clear the clipboard only if the current clip is still the one we scheduled —
     * so a value the user copied from another app in the interim is left untouched.
     */
    private fun clearIfOurs(context: Context, expectedToken: Long) {
        val cm = context.applicationContext.getSystemService<ClipboardManager>() ?: return
        val current = cm.primaryClipDescription?.extras?.getLong(TOKEN_KEY, 0L) ?: 0L
        if (current == expectedToken && expectedToken != 0L) clearNow(cm)
        pendingClear = null
    }

    /** API 28+: clearPrimaryClip empties it; older APIs get an empty clip. */
    private fun clearNow(cm: ClipboardManager) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            cm.clearPrimaryClip()
        } else {
            cm.setPrimaryClip(ClipData.newPlainText("", ""))
        }
    }
}
