// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * Settings → Appearance → Theme: a row of cards, each drawn in its own theme's colors
 * (background, accent bar, and the High / Medium / Low colors it uses), so the choice is
 * made by looking rather than by reading names. Follows the Light/Dark choice above it.
 */
@Composable
fun PalettePicker(selected: AppPalette, mode: ThemeMode, onSelect: (AppPalette) -> Unit) {
    val dark = when (mode) {
        ThemeMode.SYSTEM -> isSystemInDarkTheme()
        ThemeMode.LIGHT -> false
        ThemeMode.DARK -> true
    }
    val context = LocalContext.current
    Column(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
        Text("Theme", style = MaterialTheme.typography.labelLarge,
            modifier = Modifier.padding(horizontal = 16.dp))
        Text(selected.description, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 2.dp))
        LazyRow(
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(AppPalette.entries, key = { it.name }) { p ->
                val swatch = remember(p, dark) { paletteSwatch(p, dark, context) }
                PaletteCard(p, swatch, p == selected) { onSelect(p) }
            }
        }
    }
}

@Composable
private fun PaletteCard(palette: AppPalette, swatch: PaletteSwatch, selected: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(14.dp)
    Column(
        Modifier
            .width(104.dp)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onClick),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .size(width = 104.dp, height = 76.dp)
                .clip(shape)
                .background(swatch.background)
                .border(
                    width = if (selected) 3.dp else 1.dp,
                    color = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant,
                    shape = shape,
                ),
        ) {
            Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                // A miniature screen: a card, a line of text, the accent, the status colors.
                Box(Modifier.fillMaxWidth().height(14.dp).clip(RoundedCornerShape(4.dp))
                    .background(swatch.surface)) {
                    Box(Modifier.padding(start = 6.dp, top = 5.dp).size(width = 36.dp, height = 4.dp)
                        .clip(RoundedCornerShape(2.dp)).background(swatch.onSurface))
                }
                Box(Modifier.size(width = 52.dp, height = 6.dp).clip(RoundedCornerShape(3.dp))
                    .background(swatch.primary))
                Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    listOf(swatch.high, swatch.medium, swatch.low).forEach {
                        Box(Modifier.size(10.dp).clip(CircleShape).background(it))
                    }
                }
            }
            if (selected) {
                Icon(Icons.Default.CheckCircle, contentDescription = null,
                    tint = swatch.primary,
                    modifier = Modifier.align(Alignment.TopEnd).padding(6.dp).size(18.dp))
            }
        }
        Text(palette.label, style = MaterialTheme.typography.labelMedium,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
            maxLines = 1, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 6.dp))
    }
}
