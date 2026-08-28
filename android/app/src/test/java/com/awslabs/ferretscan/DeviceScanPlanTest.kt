// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What the Home device-scan button is allowed to say about itself.
 *
 * The card has one prominent button, which is the whole point of the iOS shape it mirrors — and
 * it is also how a security app most easily lies. "Scan My Device" over a scan that reads one
 * folder is the same class of defect as a clean verdict over files that were never opened, and
 * it is harder to notice because nothing on screen contradicts it.
 *
 * So every word the card renders is DERIVED from the sources the scan will actually read. There
 * is no second copy of the claim to drift: widening coverage widens the wording automatically,
 * and the label cannot become the device-wide one until the scan genuinely spans more than one
 * place. These tests are that property, not the strings.
 *
 * Pure by construction — `directPathFor` is injected precisely so `Environment` (a
 * non-functional stub under JVM tests) never loads.
 */
class DeviceScanPlanTest {

    private val allPresent: (QuickScanPreset) -> String? = { "/storage/emulated/0/${it.label}" }
    private val nonePresent: (QuickScanPreset) -> String? = { null }

    private fun plan(
        deepScan: Boolean,
        paths: (QuickScanPreset) -> String? = allPresent,
        remembered: String? = null,
        photos: Boolean = false,
    ) = DeviceScanPlanner.plan(deepScan, paths, remembered, photos)

    // --- the label can never outrun the scan ------------------------------------

    @Test
    fun oneSourceIsNamed_neverCalledTheWholeDevice() {
        // THE property. A session reads one source today, so the plan resolves to one, so the
        // button says which one. If this ever reads "Scan My Device" while `sources` holds a
        // single entry, the button is overclaiming.
        val p = plan(deepScan = true)
        assertEquals(1, p.sources.size)
        assertEquals("Scan Downloads", p.buttonLabel)
        assertFalse(p.buttonLabel.contains("My Device"))
    }

    @Test
    fun theDeviceWideLabelAppearsOnlyWhenTheScanReallySpansTheDevice() {
        // Constructed directly rather than through the planner: this asserts the LABEL RULE,
        // which is what the multi-source session will rely on. When the planner stops
        // truncating to one source, the label upgrades itself with no other change.
        val many = DeviceScanPlan(
            sources = listOf(
                DeviceScanSource("Downloads", "/d"),
                DeviceScanSource("Camera", "/c"),
                DeviceScanSource("Pictures", "/p"),
            ),
            notCovered = emptyList(),
        )
        assertEquals("Scan My Device", many.buttonLabel)
        assertEquals("Covers Downloads, Camera and Pictures", many.coverageLine)
        assertNull("nothing withheld means no gap line", many.gapLine)
        assertTrue(many.isComplete)
    }

    @Test
    fun noSourcesOffersSetupRatherThanAScanThatCannotRun() {
        // A prominent button that does nothing is worse than one that admits it needs setting
        // up — and the card routes this label to the folder picker, not to a scan.
        val p = plan(deepScan = false, remembered = null)
        assertFalse(p.hasAnySource)
        assertEquals("Choose what to scan", p.buttonLabel)
        assertNull("there is no coverage to claim", p.coverageLine)
    }

    // --- what it admits it is missing -------------------------------------------

    @Test
    fun everySourceItSkipsIsNamed() {
        val p = plan(deepScan = true)
        // Camera and Pictures exist and are deliberately deferred; photos are not reachable yet.
        assertTrue(p.notCovered.contains("Camera"))
        assertTrue(p.notCovered.contains("Pictures"))
        assertTrue(p.notCovered.contains("your photo library"))
        assertEquals(
            "Not included: Camera, Pictures and your photo library",
            p.gapLine,
        )
        assertFalse("a plan with gaps is not complete", p.isComplete)
    }

    @Test
    fun theGapCarriesOneActionableHintNotAReasonPerItem() {
        // The first spelling repeated the reason per entry and produced "Camera (scan it from
        // the tiles below), Pictures (scan it from the tiles below) and your photo library" —
        // accurate and unreadable. One list, one instruction.
        val p = plan(deepScan = true)
        val hint = requireNotNull(p.gapHint)
        assertEquals("Scan Camera and Pictures from the tiles below.", hint)
        p.notCovered.forEach {
            assertFalse("a gap name must not carry its own reason: $it", it.contains("("))
        }
    }

    @Test
    fun withoutAllFilesAccessTheUnreachableFoldersAreNamedWithWhatWouldChangeIt() {
        // Android 11+ refuses a SAF tree grant on the Downloads root, so without All-files
        // access there is NO door to it. Saying nothing would leave a user believing a device
        // scan covered their downloads; saying "not included" without the remedy leaves them
        // stuck.
        val p = plan(deepScan = false, remembered = "Documents")
        assertEquals(listOf("Documents"), p.sources.map { it.label })
        assertEquals("Scan Documents", p.buttonLabel)
        assertTrue(p.notCovered.containsAll(listOf("Downloads", "Camera", "Pictures")))
        assertEquals(
            "Turn on All-files access in Settings to include Downloads, Camera and Pictures.",
            p.gapHint,
        )
    }

    @Test
    fun anAbsentFolderIsReportedAsAbsentNotAsAMissingPermission() {
        // A fresh emulator has no DCIM. Telling that user to grant something sends them to fix
        // a problem they do not have — the app would be blaming its own permissions for the
        // absence of a folder.
        val p = plan(deepScan = true, paths = { if (it == QuickScanPreset.DOWNLOADS) "/d" else null })
        assertEquals(listOf("Downloads"), p.sources.map { it.label })
        assertTrue(p.notCovered.any { it == "Camera (not on this device)" })
        assertTrue(p.notCovered.any { it == "Pictures (not on this device)" })
        assertFalse(
            "an absent folder must not be blamed on access",
            p.gapHint.orEmpty().contains("All-files"),
        )
    }

    @Test
    fun noFoldersAtAllWithAllFilesAccessStillOffersSetup() {
        // Grant held, nothing on the volume — the button must not claim a scan it cannot run.
        val p = plan(deepScan = true, paths = nonePresent)
        assertFalse(p.hasAnySource)
        assertEquals("Choose what to scan", p.buttonLabel)
    }

    @Test
    fun photosAreOnlyReportedAsAGapWhileTheyAreOne() {
        val without = plan(deepScan = true, photos = false)
        assertTrue(without.notCovered.contains("your photo library"))
        // When the photo-permission work lands, passing true removes the claim with no other
        // change — the card has no separate copy of it to update.
        val with = plan(deepScan = true, photos = true)
        assertFalse(with.notCovered.contains("your photo library"))
    }

    @Test
    fun theStorageHintWinsOverThePhotoHintBecauseItIsTheOneStepFix() {
        // Only one hint line, so it has to be the most useful one. Turning on All-files access
        // covers three folders at once; the photo route is a tile tap away either way.
        val p = plan(deepScan = false, remembered = "Docs", photos = false)
        assertTrue(p.gapHint!!.contains("All-files access"))
        // …and with storage sorted, the photo hint gets the line.
        val q = plan(deepScan = true, paths = { if (it == QuickScanPreset.DOWNLOADS) "/d" else null })
        assertNotNull(q.gapHint)
    }

    // --- the wiring -------------------------------------------------------------

    private fun source(name: String) = requireNotNull(
        listOf(
            java.io.File("src/main/java/com/awslabs/ferretscan/$name"),
            java.io.File("android/app/src/main/java/com/awslabs/ferretscan/$name"),
        ).firstOrNull { it.isFile }?.readText(),
    ) { "$name not found" }

    @Test
    fun theCardRendersOnlyDerivedWordingNoHardcodedClaim() {
        // If any of these strings were literals in the composable, the card could say something
        // the plan does not support — which is the entire failure mode this design prevents.
        val card = source("HomeLandingScreen.kt")
            .substringAfter("private fun DeviceScanCard(").substringBefore("\n// MARK:")
        assertTrue(card.contains("plan.buttonLabel"))
        assertTrue(card.contains("plan.coverageLine"))
        assertTrue(card.contains("plan.gapLine"))
        assertTrue(card.contains("plan.gapHint"))
        assertFalse("no hardcoded device-wide claim", card.contains("\"Scan My Device\""))
        assertFalse("no hardcoded coverage claim", card.contains("\"Covers "))
    }

    @Test
    fun theScanRePlansRatherThanTrustingThePlanTheCardWasComposedWith() {
        // All-files access is toggled in the SYSTEM SETTINGS APP, so the grant can change while
        // the card is on screen. Acting on the composed plan could scan a path the app no
        // longer has permission to read, or skip one it now does.
        val vm = source("ScanViewModel.kt")
        val fn = vm.substringAfter("fun scanDevice()").substringBefore("\n    }")
        assertTrue("must re-plan inside the scan", fn.contains("DeviceScanPlanner.plan("))
        assertFalse("must not take a plan as a parameter", vm.contains("fun scanDevice(plan:"))
        // And it must route through the existing, tested entry points rather than a second
        // scan implementation written for the card.
        assertTrue(fn.contains("selectDirectPath("))
        assertTrue(fn.contains("reload("))
    }

    @Test
    fun thePicturesHintPointsAtATileThatExists() {
        // The hint says "from the tiles below". A hint pointing at a control that does not exist
        // is worse than no hint, so the preset and the tile have to arrive together.
        val home = source("HomeLandingScreen.kt")
        assertTrue(home.contains("QuickScanPreset.PICTURES"))
        assertTrue(
            "the tile must actually launch the preset",
            home.contains("onScanPreset(QuickScanPreset.PICTURES)"),
        )
        assertTrue("and the preset must exist", source("QuickScan.kt").contains("PICTURES("))
    }

    @Test
    fun theCardIsFirstAndTheLaunchPadIsBelowTheResults() {
        // The ordering IS the fix for "there is no primary action": four equal tiles made the
        // user choose a strategy before they had any findings to reason about.
        val body = source("HomeLandingScreen.kt")
            .substringAfter("verticalArrangement = Arrangement.spacedBy(20.dp),")
            .substringBefore("private fun RiskCard")
        val card = body.indexOf("DeviceScanCard(")
        val risk = body.indexOf("RiskCard(")
        val recent = body.indexOf("RecentScans(")
        val pad = body.indexOf("LaunchPad(")
        assertTrue("the card must come first", card in 0 until risk)
        assertTrue("the launch pad must sit below the results", pad > recent && recent > risk)
        assertTrue(
            "and it must be retitled so it does not compete with the primary action",
            body.contains("Scan something specific") ||
                source("HomeLandingScreen.kt").contains("Scan something specific"),
        )
    }
}
