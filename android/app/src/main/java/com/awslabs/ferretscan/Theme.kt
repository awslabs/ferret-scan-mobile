// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.unit.sp

/** How the app resolves light vs. dark. Persisted; defaults to [SYSTEM]. */
enum class ThemeMode { SYSTEM, LIGHT, DARK }

// Ferret Scan brand palette — used when Material You dynamic color is unavailable
// (Android < 12) or when a fixed brand look is wanted. Seeded from the app's teal
// accent so the Android app has its own identity rather than a stock purple.
private val BrandPrimary = Color(0xFF00897B)      // teal 600
private val BrandPrimaryDark = Color(0xFF4DB6AC)  // teal 300 (reads on dark bg)
private val BrandSecondary = Color(0xFF00695C)    // teal 800

/**
 * Theme-aware status colors (confidence traffic light + success green). One value
 * per band per theme so status text meets WCAG contrast on BOTH light and dark
 * backgrounds (design guide §3/§4) — the old single hardcoded values washed out on
 * dark and the orange failed contrast as text on light.
 */
@Immutable
data class FerretStatusColors(
    val high: Color,
    val medium: Color,
    val low: Color,
    val success: Color,
)

private val LightStatusColors = FerretStatusColors(
    high = Color(0xFFC62828),    // red 800 — 5.0:1 on white
    medium = Color(0xFFB45309), // deep amber — readable as text on light
    low = Color(0xFF616161),    // gray 700
    success = Color(0xFF2E7D32), // green 800
)

private val DarkStatusColors = FerretStatusColors(
    high = Color(0xFFEF9A9A),    // red 200
    medium = Color(0xFFFFB74D), // orange 300
    low = Color(0xFFBDBDBD),    // gray 400
    success = Color(0xFF81C784), // green 300
)

/** Provided by [FerretScanTheme]; defaults to light so previews render sanely. */
val LocalFerretStatusColors = staticCompositionLocalOf { LightStatusColors }

/** "Clean / no sensitive data" success green, adapted to the active theme. */
val BrandSuccess: Color
    @Composable get() = LocalFerretStatusColors.current.success

/**
 * Traffic-light color for a confidence band, adapted to the active theme:
 * red = act now, orange = review, gray = probably noise. (Color is never the only
 * carrier of meaning — bands always pair with a label; design guide §4.)
 */
val Confidence.color: Color
    @Composable get() = when (this) {
        Confidence.HIGH -> LocalFerretStatusColors.current.high
        Confidence.MEDIUM -> LocalFerretStatusColors.current.medium
        Confidence.LOW -> LocalFerretStatusColors.current.low
    }

private val LightBrand = lightColorScheme(
    primary = BrandPrimary,
    secondary = BrandSecondary,
)

private val DarkBrand = darkColorScheme(
    primary = BrandPrimaryDark,
    secondary = BrandPrimaryDark,
)

/**
 * The app theme. On Android 12+ it uses Material You dynamic color (tinted from
 * the user's wallpaper); on older devices it falls back to the Ferret Scan brand
 * palette. [mode] forces light/dark or follows the system.
 */
@Composable
fun FerretScanTheme(mode: ThemeMode, content: @Composable () -> Unit) {
    val dark = when (mode) {
        ThemeMode.SYSTEM -> isSystemInDarkTheme()
        ThemeMode.LIGHT -> false
        ThemeMode.DARK -> true
    }

    val context = LocalContext.current
    val colors: ColorScheme = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S ->
            if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        dark -> DarkBrand
        else -> LightBrand
    }

    CompositionLocalProvider(
        LocalFerretStatusColors provides if (dark) DarkStatusColors else LightStatusColors,
    ) {
        MaterialTheme(
            colorScheme = colors,
            typography = FerretTypography,
            content = content,
        )
    }
}

// Typography: start from Material 3 defaults but relax line breaking and give
// body/label text a touch more line height so it reads cleanly, closer to the
// airy feel of the iOS layout. (Font stays the platform default so text renders
// crisply with the system's own hinting.)
private val base = Typography()
val FerretTypography = base.copy(
    bodyLarge = base.bodyLarge.copy(lineHeight = 24.sp, lineBreak = LineBreak.Paragraph),
    bodyMedium = base.bodyMedium.copy(lineHeight = 22.sp, lineBreak = LineBreak.Paragraph),
    titleMedium = base.titleMedium.copy(lineHeight = 26.sp),
)
