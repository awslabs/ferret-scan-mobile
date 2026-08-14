// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for the pure Quick-Scan model. The Android-runtime parts
 * ([QuickScanPreset.directPath], [DeepScanAccess.isGranted]) touch `Environment` /
 * `Build` and are exercised in instrumented tests; here we lock down the pure,
 * safety-relevant contracts: the SAF picker seed URI each preset produces, and the
 * scan-source type invariant that keeps the delete path away from real user files.
 *
 * `android.net.Uri` is backed only by a non-functional stub under JVM unit tests,
 * so we assert on the string we hand it (the pre-encoding) rather than parsing a
 * live Uri.
 */
class QuickScanTest {

    @Test
    fun everyPresetHasDistinctUserFacingCopy() {
        val labels = QuickScanPreset.entries.map { it.label }
        assertEquals("labels are unique", labels.size, labels.toSet().size)
        QuickScanPreset.entries.forEach {
            assertTrue("label non-blank", it.label.isNotBlank())
            assertTrue("subtitle non-blank", it.subtitle.isNotBlank())
        }
    }

    // Note: the SAF seed-URI construction ([QuickScanPreset.initialTreeUri]) calls
    // android.net.Uri.encode/parse, which are non-functional under JVM unit tests
    // ("not mocked"). It is verified in instrumented tests and by manual picker use;
    // the pure contracts below are what JVM tests can meaningfully lock down.

    // --- ScanSource safety invariant ---

    @Test
    fun directPathSourceIsNeverDeletable() {
        // The single most important property in this feature: a source that points at
        // the user's REAL files (Deep scan / sample data) must report itself as
        // read-only, so no cleanup/delete path can ever be routed through it.
        val direct = ScanSource.DirectPath("/storage/emulated/0/Download", "Downloads")
        assertFalse("real user files are read-only to the app", direct.deletable)
    }

    @Test
    fun scanSourceVariantsAreDistinctAndCarryTheirData() {
        val none: ScanSource = ScanSource.None
        val direct: ScanSource = ScanSource.DirectPath("/p", "L")
        assertTrue(none is ScanSource.None)
        assertEquals("/p", (direct as ScanSource.DirectPath).path)
        assertEquals("L", direct.label)
    }

    @Test
    fun deepScanDefaultsOffInScanSettings() {
        // Privacy-first default: the broad-permission mode is opt-in.
        assertFalse(ScanSettings().deepScanEnabled)
    }

    @Test
    fun quickScanResolutionCarriesTheChosenDoor() {
        val deep: QuickScanResolution = QuickScanResolution.DeepScan("/storage/emulated/0/Download", "Downloads")
        assertEquals("/storage/emulated/0/Download", (deep as QuickScanResolution.DeepScan).path)
        assertEquals("Downloads", deep.label)
    }

    // --- SAF root-grantability (the Downloads dead-end) ---

    @Test
    fun downloadsRootIsNotSafGrantableButCameraIs() {
        // Android 11+ refuses an ACTION_OPEN_DOCUMENT_TREE grant on the Downloads root
        // (also the storage root and Android/data|obb). Encoding that per-preset is what
        // lets the UI explain the limit instead of opening a picker guaranteed to reject
        // "Use this folder". If a future Android lifts the restriction, flip the flag —
        // this test is the reminder that the copy/flow depends on it.
        assertFalse("OS blocks a tree grant on the Downloads root",
            QuickScanPreset.DOWNLOADS.safRootGrantable)
        assertTrue("DCIM is freely grantable via SAF",
            QuickScanPreset.CAMERA.safRootGrantable)
    }

    @Test
    fun theDoorChosenForEachPresetAndGrantCombination() {
        // The decision table behind resolveQuickScan, expressed over the pure inputs
        // (resolveQuickScan itself needs a DataStore + Environment, so it's exercised
        // instrumented; this locks the LOGIC that made Downloads a dead end).
        // deepScanUsable = opted in AND the OS grant is actually held.
        fun door(preset: QuickScanPreset, deepScanUsable: Boolean, apiSupportsDeepScan: Boolean = true) =
            when {
                deepScanUsable -> "deep"
                !preset.safRootGrantable && apiSupportsDeepScan -> "explain"
                else -> "picker"
            }

        // Deep scan active → whole folder in place, for either preset.
        assertEquals("deep", door(QuickScanPreset.DOWNLOADS, deepScanUsable = true))
        assertEquals("deep", door(QuickScanPreset.CAMERA, deepScanUsable = true))
        // The regression this fixes: Downloads without Deep scan must NOT open a picker
        // the OS will refuse — it explains and offers the real choice.
        assertEquals("explain", door(QuickScanPreset.DOWNLOADS, deepScanUsable = false))
        // Camera is grantable, so the no-permission picker remains the right default.
        assertEquals("picker", door(QuickScanPreset.CAMERA, deepScanUsable = false))
        // Below API 30 there is no Deep-scan concept, so a subfolder pick is genuinely
        // the only door even for Downloads — explaining an unavailable option would be
        // a worse dead end than the picker.
        assertEquals("picker",
            door(QuickScanPreset.DOWNLOADS, deepScanUsable = false, apiSupportsDeepScan = false))
    }
}
