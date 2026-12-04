// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * "Where should Ferret Scan look?" — the places list (#78), as a screen of its own.
 *
 * Shown once on first launch (with Skip for now), and re-offered from Home's device-scan card
 * and from Settings. [intro] switches the copy and the bottom button between the first-launch
 * framing and plain management.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlacesScreen(
    places: List<ScanPlace>,
    intro: Boolean,
    onAction: (ScanPlace) -> Unit,
    onAddFolder: () -> Unit,
    onAllowEverything: () -> Unit,
    onDone: () -> Unit,
) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (intro) "Get started" else "Places") },
                navigationIcon = {
                    if (!intro) {
                        IconButton(onClick = onDone) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                        }
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                "Where should Ferret Scan look?",
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.semantics { heading() },
            )
            Text(
                "Allow each place once. Ferret Scan keeps the access, scans every allowed place " +
                    "with one button, and tells you if access to a place is lost. Files are " +
                    "only ever read, on this phone.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                PlaceStatusEngine.summary(places),
                style = MaterialTheme.typography.titleSmall,
            )
            Card { PlacesList(places, onAction, onAddFolder) }
            if (PlaceStatusEngine.allowEverythingQueue(places).size > 1) {
                OutlinedButton(onClick = onAllowEverything, modifier = Modifier.fillMaxWidth()) {
                    Text("Allow everything")
                }
            }
            Button(onClick = onDone, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(
                    when {
                        !intro -> "Done"
                        PlaceStatusEngine.noneAllowed(places) -> "Skip for now"
                        else -> "Continue"
                    },
                )
            }
        }
    }
}

/** Every place with its status and its one button, then "Add another folder". */
@Composable
fun PlacesList(
    places: List<ScanPlace>,
    onAction: (ScanPlace) -> Unit,
    onAddFolder: () -> Unit,
) {
    Column {
        places.forEachIndexed { i, place ->
            PlaceRow(place, onAction = { onAction(place) })
            if (i < places.size - 1) HorizontalDivider(Modifier.padding(start = 56.dp))
        }
        HorizontalDivider()
        TextButton(
            onClick = onAddFolder,
            modifier = Modifier.padding(start = 8.dp).heightIn(min = 48.dp),
        ) {
            Icon(Icons.Default.CreateNewFolder, contentDescription = null)
            Spacer(Modifier.width(8.dp))
            Text("Add another folder")
        }
    }
}

@Composable
private fun PlaceRow(place: ScanPlace, onAction: () -> Unit) {
    val attention = place.status.needsAttention
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            if (attention) Icons.Default.Warning else place.kind.icon,
            contentDescription = null,
            tint = if (attention) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.primary,
        )
        Spacer(Modifier.width(16.dp))
        Column(Modifier.weight(1f)) {
            Text(place.name, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                place.line,
                style = MaterialTheme.typography.bodySmall,
                color = if (attention) MaterialTheme.colorScheme.tertiary
                else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        when {
            place.action == PlaceAction.NONE -> Icon(
                Icons.Default.CheckCircle, contentDescription = place.status.label,
                tint = MaterialTheme.colorScheme.primary,
            )
            place.action == PlaceAction.REMOVE -> TextButton(onClick = onAction) {
                Text(place.action.label)
            }
            else -> FilledTonalButton(onClick = onAction) { Text(place.action.label) }
        }
    }
}

/**
 * The amber line Home shows for each place needing attention, with its one-tap fix. A device
 * scan skips such a place and reads as partial, so the user must see why before they scan.
 */
@Composable
fun PlaceAttentionBanner(place: ScanPlace, onAction: () -> Unit) {
    Surface(
        color = MaterialTheme.colorScheme.tertiaryContainer,
        contentColor = MaterialTheme.colorScheme.onTertiaryContainer,
        shape = MaterialTheme.shapes.medium,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            Modifier.padding(start = 12.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Default.Warning, contentDescription = null)
            Spacer(Modifier.width(8.dp))
            Text(
                "${place.name}: ${place.status.label.lowercase()}. It is skipped until it is allowed again.",
                style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.weight(1f),
            )
            TextButton(onClick = onAction) { Text(place.action.label) }
        }
    }
}

private val PlaceKind.icon: ImageVector
    get() = when (this) {
        PlaceKind.PHOTOS -> Icons.Default.PhotoLibrary
        PlaceKind.DOWNLOADS -> Icons.Default.Download
        PlaceKind.DOCUMENTS -> Icons.Default.Description
        PlaceKind.CAMERA -> Icons.Default.PhotoCamera
        PlaceKind.PICTURES -> Icons.Default.Image
        PlaceKind.CUSTOM -> Icons.Default.Folder
    }
