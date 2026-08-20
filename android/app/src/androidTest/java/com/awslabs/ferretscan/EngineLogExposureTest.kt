// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Measures threat-model **I-9** on Android: does the engine's failed-extraction message
 * — which embeds the FULL PATH of the scanned file, and so any PII in its name — reach
 * logcat from a real app process?
 *
 * ## Why this has to be an instrumented test
 *
 * The write happens in native code inside the gomobile `.so`, on fd 2. Nothing about
 * that is reproducible on the JVM: `mobile-shared/leak_surface_test.go` already proves
 * the engine *makes* the write and on which fd, but where that fd GOES is a property of
 * the Android runtime hosting it. iOS measured its own answer (14,664 unified-log lines,
 * zero occurrences) and that result is scoped to a gomobile framework's wiring on
 * Darwin — it does not transfer to Android's JNI/bionic binding by inspection. So this
 * runs the real engine, in the real app process, on a real device.
 *
 * ## Why it asserts rather than just prints
 *
 * The answer can change under us without anyone touching this repo: the leaking write
 * already MOVED from stdout to stderr between engine pins (v2.3.2), and a future
 * Android release or an OEM build could redirect app stdio. A measurement recorded in a
 * doc goes stale silently; a test fails.
 *
 * Not run by CI — GitHub's runners have no device. Run it against an emulator or a
 * phone with `make -f Makefile.android test`, and re-run it after an engine bump.
 */
@RunWith(AndroidJUnit4::class)
class EngineLogExposureTest {

    /**
     * A filename carrying PII, which is the actual payload of this leak — the engine
     * interpolates the whole path into its message, so the NAME is what escapes.
     */
    private val piiName = "i9probe-SSN-449-87-4100-jane.doe@example.com.jpg"

    /** The engine's message, from `internal/preprocessors/error_handling.go`. */
    private val engineMarker = "media processing failed"

    @Test
    fun theEngineFailedExtractionMessageDoesNotReachLogcat() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val ctx = instrumentation.targetContext

        // Clear first, so anything found afterwards was produced by THIS scan and not
        // by an earlier run still sitting in the ring buffer.
        shell("logcat -c")

        val probe = File(ctx.cacheDir, piiName)
        try {
            // A JPEG header with no EXIF segment: the engine accepts the file as an
            // image, then fails extraction — the exact path that logs. The Go tripwire
            // uses the same shape.
            probe.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xD9.toByte()))

            val results = Scanner.scan(listOf(probe.absolutePath))
            // Guard the measurement itself: if the engine never ran, an empty logcat
            // would be a false reassurance rather than a result.
            assertTrue(
                "the engine must actually have been invoked for this measurement to mean " +
                    "anything (got no results at all)",
                results.isNotEmpty(),
            )
        } finally {
            probe.delete()
        }

        val log = shell("logcat -d")

        // The two things that would constitute exposure, checked separately so a
        // failure says which one happened.
        assertFalse(
            "the engine's failed-extraction message reached logcat — I-9 is LIVE on " +
                "Android and needs the EngineStdoutGuard equivalent (dup2 fd 1+2 " +
                "around every engine call, serialized)",
            log.contains(engineMarker),
        )
        assertFalse(
            "the scanned file's PII-carrying NAME reached logcat — I-9 is LIVE on Android",
            log.contains("SSN-449-87-4100"),
        )
    }

    /**
     * Runs a shell command as the *instrumentation* (shell) identity, which can read
     * the log; the app's own uid cannot. Returns the whole output.
     */
    private fun shell(command: String): String =
        InstrumentationRegistry.getInstrumentation().uiAutomation
            .executeShellCommand(command)
            .let { fd ->
                java.io.FileInputStream(fd.fileDescriptor).use { it.readBytes() }
                    .toString(Charsets.UTF_8)
            }
}
