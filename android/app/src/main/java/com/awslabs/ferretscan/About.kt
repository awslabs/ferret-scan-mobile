// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/**
 * The Settings "About" + "More" content: legal text, licenses, version, and share —
 * the Android counterpart to iOS `AboutView` / `AboutContent`. Kept as plain text
 * (no Markdown dependency); the copy is ported verbatim from iOS so the two apps
 * make the same promises. Everything here is static — no network, no data access.
 */
object AboutContent {
    /** "0.2.0 (2)" — from BuildConfig so it can't drift from the manifest. */
    val versionString: String = "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})"

    /**
     * The pinned ferret-scan engine this build was compiled against, e.g.
     * "Ferret Scan engine · 17d68e0". The engine is pinned by commit SHA in
     * engine.lock (there is no semantic engine release), so the short SHA is the
     * honest, reproducible identity injected via BuildConfig at build time.
     */
    val engineVersionString: String = "Ferret Scan engine · ${BuildConfig.ENGINE_SHA_SHORT}"

    const val shareText =
        "Ferret Scan — find sensitive data (PII, secrets, credit cards, SSNs) in " +
            "your files and photos, entirely on-device. No account, no network, " +
            "nothing leaves your phone."

    const val terms = """Ferret Scan — Terms & Conditions

Ferret Scan is provided "as is", without warranty of any kind, express or implied. It is a tool to help you find potentially sensitive data on your own device; it does not guarantee that it will find every instance of sensitive data, and you remain responsible for how you handle your files.

On-device only. Scanning runs entirely on your device. The app has no account, no backend, and does not transmit the contents of your files, photos, or scan results anywhere.

Your responsibility. You are responsible for the files you choose to scan and for any action you take based on the results.

License. The app is open source under the Apache License 2.0. See the Licenses screen for details.

By using Ferret Scan you acknowledge these terms."""

    // MUST stay factually true of the SHIPPED build, and in step with the iOS text
    // in AboutView.swift. This previously said "your data never leaves your device"
    // and "there is no personal data for us to access" — written when the app had no
    // network capability at all. Anonymous usage telemetry (SPEC §2.14) made both
    // sentences false for a build with a TelemetryDeck App ID injected, so the
    // scanning promise is now stated precisely (nothing a scan touches leaves) and
    // the one exception is disclosed rather than contradicted.
    const val privacy = """Ferret Scan — Privacy Policy

The short version: nothing a scan touches ever leaves your device.

• On-device scanning. All detection runs locally on your phone. File contents, photos, file names, folder paths, and findings are never uploaded or sent off-device.

• No account, no backend. The app has no login, and no server holds your data.

• What's stored on your device. Your scan history (masked findings and the folders you scanned) and your settings are stored locally, protected at rest, and excluded from device backups. You can clear the history at any time from the Insights screen.

• Revealed values. A raw value is only shown when you explicitly tap Reveal, is kept in memory only, and is cleared when you leave or background the app. Copied values can be auto-cleared from the clipboard (see Privacy settings).

• Anonymous usage statistics. This build may send anonymous, aggregated usage statistics (TelemetryDeck) so we can see which features are used and where errors happen: event names, coarse count ranges (for example "11-25 files"), and yes/no flags. It can never include file names, folder paths, photo content, or anything a scan finds — the app has no way to put that data into a statistic. No IP addresses are stored and there is no cross-app tracking. Settings ▸ Privacy & security shows whether this build has it active.

Beyond those anonymous statistics, there is no personal data for us to access, sell, or share."""

    const val licenses = """This app

Ferret Scan
© Amazon.com, Inc. or its affiliates.
Licensed under the Apache License, Version 2.0.

Engine

The detection engine (ferret-scan) is Apache-2.0, © Amazon.com, Inc."""
}

/** Which full-screen About page is currently showing (null = the settings list). */
enum class AboutPage(val title: String, val body: String) {
    TERMS("Terms & Conditions", AboutContent.terms),
    PRIVACY("Privacy Policy", AboutContent.privacy),
    LICENSES("Licenses", AboutContent.licenses),
}

/**
 * A simple scrollable legal/licenses text page, shown in place of the Settings list
 * (mirrors iOS pushing `LegalTextView` / `LicensesView`). Its own back arrow — and
 * the system back gesture, via [onBack] — returns to the settings list rather than
 * popping Settings entirely.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AboutPageScreen(page: AboutPage, onBack: () -> Unit) {
    BackHandler(onBack = onBack)
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(page.title) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        // Render paragraph-by-paragraph. The first paragraph is the page title
        // (bold); bullet paragraphs (starting "•") read as list items; the rest are
        // body copy. Blank lines in the source separate paragraphs.
        val paragraphs = page.body.split("\n").map { it.trim() }.filter { it.isNotEmpty() }
        Column(
            Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            paragraphs.forEachIndexed { i, para ->
                if (i == 0) {
                    Text(para, style = MaterialTheme.typography.titleMedium)
                } else {
                    Text(
                        para, style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}
