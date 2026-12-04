// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the "Remember folders" contract.
 *
 * On (the default, as on iOS): every folder the user picks keeps a persistable grant and joins
 * the list Scan My Device covers. Off: the app holds no standing SAF access and persists no
 * folder pointer, so each launch starts clean. Either way, a folder the app no longer
 * remembers must not keep its grant.
 *
 * The list rules live in [RememberedTrees], which is pure and tested directly here. The
 * ViewModel wiring is pinned by reading it, the same way DeviceScanPlanTest does.
 */
class RememberFolderTest {

    @Test
    fun rememberFoldersDefaultsOnLikeIos() {
        // Without it, Scan My Device on a phone without All-files access has no folder to read
        // until the user picks one — every time. iOS defaults this on for the same reason.
        assertTrue(ScanSettings().rememberLastFolder)
    }

    @Test
    fun togglingRememberDoesNotDisturbOtherSettings() {
        val base = ScanSettings(
            recursive = false,
            includeHidden = true,
            sensitivity = FindingSensitivity.BALANCED,
            disabledChecks = setOf("SSN"),
        )
        val off = base.copy(rememberLastFolder = false)
        assertFalse(off.rememberLastFolder)
        assertEquals(base.recursive, off.recursive)
        assertEquals(base.includeHidden, off.includeHidden)
        assertEquals(base.sensitivity, off.sensitivity)
        assertEquals(base.disabledChecks, off.disabledChecks)
    }

    // --- the list ---------------------------------------------------------------

    @Test
    fun foldersAreKeptOldestFirstAndAReAddedFolderMovesToTheEnd() {
        var list = RememberedTrees.adding(emptyList(), "content://tree/A")
        list = RememberedTrees.adding(list, "content://tree/B")
        assertEquals(listOf("content://tree/A", "content://tree/B"), list)
        // Picked again: still ONE folder, and now the most recent (the launch restore opens it).
        list = RememberedTrees.adding(list, "content://tree/A")
        assertEquals(listOf("content://tree/B", "content://tree/A"), list)
    }

    @Test
    fun theStoredFormatRoundTrips() {
        val uris = listOf(
            "content://com.android.externalstorage.documents/tree/primary%3ADocuments",
            "content://com.android.externalstorage.documents/tree/1234-ABCD%3ATaxes",
        )
        assertEquals(uris, RememberedTrees.decode(RememberedTrees.encode(uris)))
        assertEquals(emptyList<String>(), RememberedTrees.decode(""))
    }

    @Test
    fun anUpgradeMigratesTheOneRememberedFolder() {
        // Before the list, Android stored one URI under last_tree_uri. Read until the list is
        // first written (which drops the legacy key) — the same shape as iOS's migration.
        val store = source("SettingsStore.kt")
        assertTrue(store.contains("?: listOfNotNull(prefs[lastTreeUriKey])"))
        val write = store.substringAfter("suspend fun setRememberedTreeUris(").substringBefore("\n    }")
        assertTrue(write.contains("prefs.remove(lastTreeUriKey)"))
    }

    // --- standing grants ----------------------------------------------------------

    @Test
    fun offReleasesEveryStandingGrantOnLaunch() {
        val persisted = listOf("content://tree/A", "content://tree/B")
        assertEquals(
            persisted,
            RememberedTrees.grantsToRelease(persisted, remembered = persisted, rememberOn = false),
        )
    }

    @Test
    fun onKeepsExactlyTheRememberedFolders() {
        // A folder removed in Settings (or a grant a crash left behind) is reaped; the rest stay.
        val released = RememberedTrees.grantsToRelease(
            persisted = listOf("content://tree/A", "content://tree/Gone", "content://tree/B"),
            remembered = listOf("content://tree/A", "content://tree/B"),
            rememberOn = true,
        )
        assertEquals(listOf("content://tree/Gone"), released)
    }

    @Test
    fun turningItOffForgetsEveryFolderAndReleasesEveryGrant() {
        val fn = source("ScanViewModel.kt")
            .substringAfter("fun updateSettings(").substringBefore("\n    }")
        assertTrue(fn.contains("_rememberedFolders.value.forEach { releasePersistedGrant(Uri.parse(it.uri)) }"))
        assertTrue(fn.contains("store.setRememberedTreeUris(emptyList())"))
    }

    @Test
    fun removingOneFolderReleasesItsGrant() {
        val fn = source("ScanViewModel.kt")
            .substringAfter("fun forgetFolder(").substringBefore("\n    }")
        assertTrue(fn.contains("filterNot { it == uri }"))
        assertTrue(fn.contains("releasePersistedGrant(Uri.parse(uri))"))
    }

    @Test
    fun withRememberingOffSwitchingFoldersStillDropsThePreviousGrant() {
        val fn = source("ScanViewModel.kt")
            .substringAfter("fun selectTree(").substringBefore("\n    }")
        assertTrue(fn.contains("if (!settings.value.rememberLastFolder) {"))
        assertTrue(fn.contains("releasePersistedGrant(it)"))
    }

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }
}
