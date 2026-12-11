// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The in-app Licenses page lists what the app really ships. THIRD-PARTY is held to the
 * linked Go closure by scripts/check-third-party.sh; this holds the page to THIRD-PARTY
 * and to build.gradle.kts, so an engine or library bump that forgets the page fails here.
 */
class LicensesTest {

    private fun repoFile(name: String): File =
        generateSequence(File("").absoluteFile) { it.parentFile }
            .map { File(it, name) }.first { it.isFile }

    @Test
    fun everyGoModuleInThirdPartyIsOnThePageAtTheSameVersion() {
        val entry = Regex("""^\*\* (\S+) \((v[^)]+)\) - https://""")
        val listed = repoFile("THIRD-PARTY").readLines()
            .takeWhile { !it.startsWith("Build-time dependencies") }
            .mapNotNull { entry.find(it)?.destructured?.let { (m, v) -> m to v } }
            .toMap()
        val onPage = Licenses.goModules.associate { it.goModule!! to it.version!! }
        assertTrue("THIRD-PARTY lists no modules: parser out of date", listed.isNotEmpty())
        assertEquals(listed.toSortedMap(), onPage.toSortedMap())
    }

    @Test
    fun everyVersionedAndroidLibraryMatchesTheBuild() {
        val gradle = repoFile("android/app/build.gradle.kts").readText()
        for (c in Licenses.androidLibraries.filter { it.gradle != null }) {
            assertTrue("${c.gradle}:${c.version} not in build.gradle.kts",
                gradle.contains("\"${c.gradle}:${c.version}\""))
        }
    }

    @Test
    fun theAppIsFerretScanMobileAndTheEngineIsFerretScan() {
        assertEquals("Ferret Scan Mobile", Licenses.app.name)
        assertTrue(Licenses.engine.name.startsWith("Ferret Scan "))
    }

    @Test
    fun theArtworkAndThemeCreditsAreShownAndInThirdParty() {
        val thirdParty = repoFile("THIRD-PARTY").readText()
        val artwork = Licenses.credits.toMap().getValue("Artwork")
        assertEquals("Original logo artwork by Olivia Myers McMullin", artwork)
        assertTrue(thirdParty.contains(artwork))
        assertTrue(Licenses.credits.toMap().getValue("Color themes").contains("Liviu Schera"))
        assertTrue(thirdParty.contains("Copyright (c) 2018 Liviu Schera"))
    }

    @Test
    fun theLinkOpensTheRootOfThisRepo() {
        // The root, not THIRD-PARTY alone: from there the user reaches every license
        // text and the documentation.
        assertEquals("https://github.com/awslabs/ferret-scan-mobile", Licenses.REPO_URL)
    }
}
