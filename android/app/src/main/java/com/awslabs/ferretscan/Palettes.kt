// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp

/**
 * The app's color themes (Settings → Appearance → Theme).
 *
 * Five are built from the palettes of the Noctis VS Code themes by Liviu Schera
 * (https://github.com/liviuschera/noctis, MIT; attribution in THIRD-PARTY). They take the
 * colors, not the names: each has a name of its own for its mood. The surfaces and text
 * follow Noctis; the status and accent colors are adapted: more saturated than Noctis's
 * soft tones, so High reads red and success reads green at a glance, and the Twilight and
 * Merlot dark surfaces are a shade deeper so a true red still clears contrast on them.
 * `PaletteContrastTest` pins every text, status and accent role of every variant at WCAG
 * 4.5:1 or better.
 *
 * | Theme     | Dark from | Light from |
 * |-----------|-----------|------------|
 * | Tidewater | Noctis    | Lux        |
 * | Harbor    | Azureus   | Hibernus   |
 * | Twilight  | Viola     | Lilac      |
 * | Merlot    | Bordo     | Hibernus   |
 * | Slate     | Minimus   | Hibernus   |
 *
 * Signpost (the default) is this app's own high-contrast theme: true black (or white) with pure red,
 * yellow, green and blue, for bright light, low vision, or anyone who wants the levels to
 * shout. It takes nothing from Noctis.
 *
 * Wallpaper is Material You (the look before themes existed on Android 12+), and Classic is
 * the original teal brand palette.
 */
enum class AppPalette(val label: String, val description: String) {
    SIGNPOST("Signpost", "High contrast, bold colors"),
    TIDEWATER("Tidewater", "Deep teal, cyan accents"),
    HARBOR("Harbor", "Night blue, sky accents"),
    TWILIGHT("Twilight", "Dusk purple, violet accents"),
    MERLOT("Merlot", "Warm wine, rose accents"),
    SLATE("Slate", "Quiet blue-grey"),
    WALLPAPER("Wallpaper", "Colors from your wallpaper"),
    CLASSIC("Classic", "The original Ferret Scan teal");

    companion object {
        val DEFAULT = SIGNPOST

        /** A persisted name, or the default for an unknown or missing one. */
        fun from(name: String?): AppPalette = entries.firstOrNull { it.name == name } ?: DEFAULT
    }
}

/**
 * One light or dark variant: the handful of tones a theme is made of. [FerretScanTheme]
 * expands these into a Material color scheme; the surface containers are blends between
 * [background] and [surface], so no container is further from the text colors than
 * [surface], which is what the contrast test measures against.
 */
data class PaletteTones(
    val dark: Boolean,
    val background: Color,
    val surface: Color,
    val onSurface: Color,
    val onSurfaceVariant: Color,
    val primary: Color,
    val onPrimary: Color,
    val primaryContainer: Color,
    val onPrimaryContainer: Color,
    val secondary: Color,
    val onSecondary: Color,
    val tertiary: Color,
    val outline: Color,
    val status: FerretStatusColors,
) {
    /** The container tones, from lowest to highest. */
    fun container(step: Float): Color = lerp(background, surface, step.coerceIn(0f, 1f))
}

object Palettes {

    private val darkOnLight = Color(0xFFFFFFFF)

    // Status colors shared by every light variant: deep enough for text on a pale surface.
    private val lightStatus = FerretStatusColors(
        high = Color(0xFFB81D0D), medium = Color(0xFF875000),
        low = Color(0xFF525D5E), success = Color(0xFF006E42),
    )

    private fun light(
        background: Long, surface: Long, onSurface: Long, onSurfaceVariant: Long,
        primary: Long, primaryContainer: Long, onPrimaryContainer: Long, outline: Long,
    ) = PaletteTones(
        dark = false,
        background = Color(background), surface = Color(surface),
        onSurface = Color(onSurface), onSurfaceVariant = Color(onSurfaceVariant),
        primary = Color(primary), onPrimary = darkOnLight,
        primaryContainer = Color(primaryContainer), onPrimaryContainer = Color(onPrimaryContainer),
        secondary = Color(0xFF006E42), onSecondary = darkOnLight,
        tertiary = Color(0xFFA8125C), outline = Color(outline),
        status = lightStatus,
    )

    val tidewaterDark = PaletteTones(
        dark = true,
        background = Color(0xFF052529), surface = Color(0xFF073940),
        onSurface = Color(0xFFB2CACD), onSurfaceVariant = Color(0xFF87A8AB),
        primary = Color(0xFF40D4E7), onPrimary = Color(0xFF052529),
        primaryContainer = Color(0xFF0E6671), onPrimaryContainer = Color(0xFFEBFDFF),
        secondary = Color(0xFF2EE68A), onSecondary = Color(0xFF052529),
        tertiary = Color(0xFFFF85BC), outline = Color(0xFF4E6B6E),
        status = FerretStatusColors(
            high = Color(0xFFFF705C), medium = Color(0xFFFFB020),
            low = Color(0xFF9FB6B9), success = Color(0xFF2EE68A),
        ),
    )
    val tidewaterLight = light(0xFFFEF8EC, 0xFFF2EADB, 0xFF005661, 0xFF4D6F73,
        0xFF00707F, 0xFFB6E1E7, 0xFF003A42, 0xFFA0ABAC)

    val harborDark = PaletteTones(
        dark = true,
        background = Color(0xFF07273B), surface = Color(0xFF0C3F5F),
        onSurface = Color(0xFFC8D7E1), onSurfaceVariant = Color(0xFF9DB5C5),
        primary = Color(0xFF62BBF0), onPrimary = Color(0xFF07273B),
        primaryContainer = Color(0xFF15507A), onPrimaryContainer = Color(0xFFE6F4FF),
        secondary = Color(0xFF2EE68A), onSecondary = Color(0xFF07273B),
        tertiary = Color(0xFFFF85BC), outline = Color(0xFF4D6C80),
        status = FerretStatusColors(
            high = Color(0xFFFF826F), medium = Color(0xFFFFB020),
            low = Color(0xFFA3B4BF), success = Color(0xFF2EE68A),
        ),
    )
    val harborLight = light(0xFFF4F6F6, 0xFFE7EEF0, 0xFF0B3C5D, 0xFF4B6577,
        0xFF0A6BA8, 0xFFC9E3F5, 0xFF06304D, 0xFFA0ABAC)

    val twilightDark = PaletteTones(
        dark = true,
        background = Color(0xFF271C36), surface = Color(0xFF36284B),
        onSurface = Color(0xFFD6CAE2), onSurfaceVariant = Color(0xFFB7A8C8),
        primary = Color(0xFFC69BF3), onPrimary = Color(0xFF271C36),
        primaryContainer = Color(0xFF553873), onPrimaryContainer = Color(0xFFF3E9FF),
        secondary = Color(0xFF2EE68A), onSecondary = Color(0xFF271C36),
        tertiary = Color(0xFFFF85BC), outline = Color(0xFF665973),
        status = FerretStatusColors(
            high = Color(0xFFFF6450), medium = Color(0xFFFFB020),
            low = Color(0xFFB9ADC6), success = Color(0xFF2EE68A),
        ),
    )
    val twilightLight = light(0xFFF2F1F8, 0xFFE6E3F3, 0xFF0C006B, 0xFF5A5480,
        0xFF5B49D6, 0xFFDDD8F7, 0xFF1D0F73, 0xFF9D9AB1)

    val merlotDark = PaletteTones(
        dark = true,
        background = Color(0xFF2A2125), surface = Color(0xFF382A30),
        onSurface = Color(0xFFDCD0D4), onSurfaceVariant = Color(0xFFBBA9AF),
        primary = Color(0xFFF49CBB), onPrimary = Color(0xFF2A2125),
        primaryContainer = Color(0xFF5C2E3E), onPrimaryContainer = Color(0xFFFFE8F0),
        secondary = Color(0xFF2EE68A), onSecondary = Color(0xFF2A2125),
        tertiary = Color(0xFFFFB020), outline = Color(0xFF715B63),
        status = FerretStatusColors(
            high = Color(0xFFFF6450), medium = Color(0xFFFFB020),
            low = Color(0xFFBDB0B5), success = Color(0xFF2EE68A),
        ),
    )
    val merlotLight = light(0xFFF8F2F4, 0xFFEFE4E8, 0xFF4A1F2E, 0xFF735A63,
        0xFFA8325D, 0xFFF5D5E1, 0xFF3D0A1D, 0xFFB4A3A9)

    val slateDark = PaletteTones(
        dark = true,
        background = Color(0xFF1B2932), surface = Color(0xFF2A3C47),
        onSurface = Color(0xFFCDD5DA), onSurfaceVariant = Color(0xFFA7B5BE),
        primary = Color(0xFF86BBDC), onPrimary = Color(0xFF1B2932),
        primaryContainer = Color(0xFF34505F), onPrimaryContainer = Color(0xFFE3F0F8),
        secondary = Color(0xFF4FD99A), onSecondary = Color(0xFF1B2932),
        tertiary = Color(0xFFD79AAF), outline = Color(0xFF5D6E79),
        status = FerretStatusColors(
            high = Color(0xFFF7836A), medium = Color(0xFFEDB042),
            low = Color(0xFFAFB9C0), success = Color(0xFF4FD99A),
        ),
    )
    val slateLight = light(0xFFF4F6F7, 0xFFE6EBEE, 0xFF1B2932, 0xFF52616B,
        0xFF2E616B, 0xFFCFE3E8, 0xFF0F2E35, 0xFFA3AEB4)

    // High contrast: pure black and white, and the brightest red, yellow, green and blue
    // that still pass on the card surface. Its own status colors, not `lightStatus`: the
    // point of this theme is that High is unmistakably red.
    val signpostDark = PaletteTones(
        dark = true,
        background = Color(0xFF000000), surface = Color(0xFF161616),
        onSurface = Color(0xFFFFFFFF), onSurfaceVariant = Color(0xFFD4D4D4),
        primary = Color(0xFF4DA6FF), onPrimary = Color(0xFF000000),
        primaryContainer = Color(0xFF0047B3), onPrimaryContainer = Color(0xFFFFFFFF),
        secondary = Color(0xFF00E676), onSecondary = Color(0xFF000000),
        tertiary = Color(0xFFFFE500), outline = Color(0xFF8C8C8C),
        status = FerretStatusColors(
            high = Color(0xFFFF4136), medium = Color(0xFFFFD600),
            low = Color(0xFFBDBDBD), success = Color(0xFF00E676),
        ),
    )
    val signpostLight = PaletteTones(
        dark = false,
        background = Color(0xFFFFFFFF), surface = Color(0xFFF0F0F0),
        onSurface = Color(0xFF000000), onSurfaceVariant = Color(0xFF333333),
        primary = Color(0xFF0047CC), onPrimary = darkOnLight,
        primaryContainer = Color(0xFF0047CC), onPrimaryContainer = darkOnLight,
        secondary = Color(0xFF007A33), onSecondary = darkOnLight,
        tertiary = Color(0xFF7A00B8), outline = Color(0xFF6E6E6E),
        status = FerretStatusColors(
            high = Color(0xFFC80000), medium = Color(0xFFB34D00),
            low = Color(0xFF4A4A4A), success = Color(0xFF007A33),
            // Brighter for shapes: a true orange and green rather than the brown and
            // forest tones text needs on white. 3:1 on the card surface (WCAG 1.4.11).
            highFill = Color(0xFFE00000), mediumFill = Color(0xFFCC7000),
            lowFill = Color(0xFF757575), successFill = Color(0xFF009C4E),
        ),
    )

    /** The tones for [palette] in [dark] mode, or null for the two that are not tone-built. */
    fun tones(palette: AppPalette, dark: Boolean): PaletteTones? = when (palette) {
        AppPalette.TIDEWATER -> if (dark) tidewaterDark else tidewaterLight
        AppPalette.HARBOR -> if (dark) harborDark else harborLight
        AppPalette.TWILIGHT -> if (dark) twilightDark else twilightLight
        AppPalette.MERLOT -> if (dark) merlotDark else merlotLight
        AppPalette.SLATE -> if (dark) slateDark else slateLight
        AppPalette.SIGNPOST -> if (dark) signpostDark else signpostLight
        AppPalette.WALLPAPER, AppPalette.CLASSIC -> null
    }

    /** Every tone-built variant, for the contrast test. */
    val all: List<Pair<String, PaletteTones>> = AppPalette.entries.flatMap { p ->
        listOfNotNull(
            tones(p, true)?.let { "${p.label} dark" to it },
            tones(p, false)?.let { "${p.label} light" to it },
        )
    }
}
