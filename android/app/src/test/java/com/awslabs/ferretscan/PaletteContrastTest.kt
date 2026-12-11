// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Every color theme keeps text readable: WCAG 2.x 4.5:1 (AA, normal text) for every text,
 * status and accent role, against both the page background and the highest surface
 * container (cards), the two ends of what text is drawn on.
 *
 * Why it matters more here than in most apps: High / Medium / Low are colored text, and a
 * theme that washed out the red would make the most important word on a screen the
 * hardest to read (design guide §3/§4).
 */
class PaletteContrastTest {

    private fun contrast(a: Color, b: Color): Double {
        val la = a.luminance().toDouble()
        val lb = b.luminance().toDouble()
        return (maxOf(la, lb) + 0.05) / (minOf(la, lb) + 0.05)
    }

    @Test
    fun everyTextRoleOfEveryThemeMeetsAA() {
        val failures = mutableListOf<String>()
        for ((name, t) in Palettes.all) {
            val grounds = listOf("background" to t.background, "surface" to t.surface)
            val roles = listOf(
                "onSurface" to t.onSurface, "onSurfaceVariant" to t.onSurfaceVariant,
                "primary" to t.primary, "secondary" to t.secondary, "tertiary" to t.tertiary,
                "high" to t.status.high, "medium" to t.status.medium,
                "low" to t.status.low, "success" to t.status.success,
            )
            for ((role, fg) in roles) for ((ground, bg) in grounds) {
                val c = contrast(fg, bg)
                if (c < 4.5) failures += "$name $role on $ground = ${"%.2f".format(c)}"
            }
            // Shapes (donut, dots, File Health bar, row stripes): WCAG 1.4.11, 3:1.
            for ((role, fg) in listOf(
                "highFill" to t.status.highFill, "mediumFill" to t.status.mediumFill,
                "lowFill" to t.status.lowFill, "successFill" to t.status.successFill,
            )) for ((ground, bg) in grounds) {
                val c = contrast(fg, bg)
                if (c < 3.0) failures += "$name $role on $ground = ${"%.2f".format(c)}"
            }
            for ((label, pair) in listOf(
                "onPrimary on primary" to (t.onPrimary to t.primary),
                "onPrimaryContainer on primaryContainer" to (t.onPrimaryContainer to t.primaryContainer),
                "onSecondary on secondary" to (t.onSecondary to t.secondary),
            )) {
                val c = contrast(pair.first, pair.second)
                if (c < 4.5) failures += "$name $label = ${"%.2f".format(c)}"
            }
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    @Test
    fun containersSitBetweenBackgroundAndSurface() {
        // The scheme's card colors are blends, so nothing is further from the text colors
        // than `surface`, which the test above measures.
        for ((name, t) in Palettes.all) {
            val lo = minOf(t.background.luminance(), t.surface.luminance())
            val hi = maxOf(t.background.luminance(), t.surface.luminance())
            for (step in listOf(0f, 0.35f, 0.55f, 0.8f, 1f)) {
                val l = t.container(step).luminance()
                assertTrue("$name container($step)", l >= lo - 1e-4f && l <= hi + 1e-4f)
            }
        }
    }

    @Test
    fun darkVariantsAreDarkAndLightVariantsAreLight() {
        for ((name, t) in Palettes.all) {
            assertEquals(name, t.dark, t.background.luminance() < 0.2f)
        }
    }

    @Test
    fun anUnknownSavedThemeFallsBackToTheDefault() {
        assertEquals(AppPalette.SIGNPOST, AppPalette.DEFAULT)
        assertEquals(AppPalette.DEFAULT, AppPalette.from(null))
        assertEquals(AppPalette.DEFAULT, AppPalette.from("NOCTIS"))
        assertEquals(AppPalette.MERLOT, AppPalette.from("MERLOT"))
    }

    @Test
    fun noThemeIsNamedAfterItsInspiration() {
        val names = AppPalette.entries.map { it.label.lowercase() }
        // Nor after an app people would mistake it for.
        for (n in listOf("signal", "noctis", "azureus", "viola", "bordo", "minimus", "lux", "lilac", "hibernus")) {
            assertTrue("theme named $n", n !in names)
        }
    }
}
