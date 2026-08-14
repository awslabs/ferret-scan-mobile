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
 * native pasteboard expiry, so this schedules a delayed clear itself.
 *
 * On Android 13+ (API 33) the clip is also flagged **sensitive** so the system
 * clipboard preview redacts it and it's excluded from clipboard history.
 */
object SecureClipboard {

    private const val LABEL = "Ferret Scan value"
    // A private marker so the delayed clear only wipes OUR clip — never something
    // the user copied elsewhere in between.
    private const val TOKEN_KEY = "com.awslabs.ferretscan.clip_token"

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
        val clip = ClipData.newPlainText(LABEL, value).apply {
            description.extras = PersistableBundle().apply {
                putLong(TOKEN_KEY, token)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && isSensitive) {
                    putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                }
            }
        }
        cm.setPrimaryClip(clip)

        // Cancel any prior scheduled clear; only the latest copy owns the timer.
        pendingClear?.let(mainHandler::removeCallbacks)
        pendingClear = null

        if (isSensitive && clearAfterSeconds > 0) {
            val scheduledToken = token
            val clear = Runnable { clearIfOurs(context, scheduledToken) }
            pendingClear = clear
            mainHandler.postDelayed(clear, clearAfterSeconds * 1000L)
        }
    }

    /**
     * Clear the clipboard only if the current clip is still the one we scheduled —
     * so a value the user copied from another app in the interim is left untouched.
     */
    private fun clearIfOurs(context: Context, expectedToken: Long) {
        val cm = context.applicationContext.getSystemService<ClipboardManager>() ?: return
        val current = cm.primaryClip?.description?.extras?.getLong(TOKEN_KEY, 0L) ?: 0L
        if (current == expectedToken && expectedToken != 0L) {
            // API 28+: clearPrimaryClip empties it; older APIs get an empty clip.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                cm.clearPrimaryClip()
            } else {
                cm.setPrimaryClip(ClipData.newPlainText("", ""))
            }
        }
        pendingClear = null
    }
}
