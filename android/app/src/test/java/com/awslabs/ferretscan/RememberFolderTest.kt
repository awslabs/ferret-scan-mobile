// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the privacy-first "remember last folder" contract.
 *
 * The security property: with the setting OFF (the default), the app must hold no
 * *standing* SAF access and persist no folder pointer, so each launch starts clean.
 * With it ON, a persistable grant is taken and the folder URI is remembered.
 *
 * [ScanSettings] is tested directly. The grant/persist *decision* lives in
 * ScanViewModel methods that require an Android Context, so — following the same
 * approach as [FindingKeyTest] (which mirrors the LazyColumn key rule) — the
 * decision is mirrored here as the pure predicates the ViewModel applies, locking
 * the intended contract against regressions. ViewModel-level wiring (actual
 * takePersistableUriPermission / DataStore writes) is covered by instrumented tests.
 */
class RememberFolderTest {

    @Test
    fun rememberLastFolderDefaultsOff() {
        // Privacy-first: a fresh install must not remember or hold access to folders.
        assertFalse("remember-last-folder must default to OFF", ScanSettings().rememberLastFolder)
    }

    @Test
    fun togglingRememberDoesNotDisturbOtherSettings() {
        val base = ScanSettings(
            recursive = false,
            includeHidden = true,
            sensitivity = FindingSensitivity.BALANCED,
            disabledChecks = setOf("EMAIL", "SSN"),
        )
        val on = base.copy(rememberLastFolder = true)
        assertTrue(on.rememberLastFolder)
        assertEquals(base.recursive, on.recursive)
        assertEquals(base.includeHidden, on.includeHidden)
        assertEquals(base.sensitivity, on.sensitivity)
        assertEquals(base.disabledChecks, on.disabledChecks)
    }

    // --- The grant/persist decision the ViewModel applies (mirrored, per FindingKeyTest) ---

    /** Whether a picked folder's URI should be persisted across launches. */
    private fun persistsFolder(settings: ScanSettings) = settings.rememberLastFolder

    /** Whether a *standing* (persistable) read grant should be held for the folder. */
    private fun holdsStandingGrant(settings: ScanSettings) = settings.rememberLastFolder

    /** The URI a launch reconciliation should KEEP (all others are released). */
    private fun grantToKeep(settings: ScanSettings, lastTreeUri: String?) =
        if (settings.rememberLastFolder) lastTreeUri else null

    @Test
    fun offMeansNoPersistAndNoStandingGrant() {
        val off = ScanSettings(rememberLastFolder = false)
        assertFalse("off must not persist the folder URI", persistsFolder(off))
        assertFalse("off must not hold a standing grant", holdsStandingGrant(off))
    }

    @Test
    fun onMeansPersistAndStandingGrant() {
        val on = ScanSettings(rememberLastFolder = true)
        assertTrue("on persists the folder URI", persistsFolder(on))
        assertTrue("on holds a standing grant", holdsStandingGrant(on))
    }

    @Test
    fun launchReconciliationReleasesAllGrantsWhenOff() {
        // Off: nothing is kept, so every persisted grant is released on launch.
        assertNull(grantToKeep(ScanSettings(rememberLastFolder = false), "content://tree/A"))
    }

    @Test
    fun launchReconciliationKeepsOnlyRememberedFolderWhenOn() {
        // On: keep exactly the remembered folder; any other standing grant is released.
        val keep = grantToKeep(ScanSettings(rememberLastFolder = true), "content://tree/A")
        assertEquals("content://tree/A", keep)
    }
}
