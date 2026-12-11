// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/**
 * One line of the Licenses page: what it is, which version ships, who holds the
 * copyright, and under which license.
 *
 * [goModule] is the module path for the Go modules linked into the engine binding, so
 * `LicensesTest` can hold this list to THIRD-PARTY (which `scripts/check-third-party.sh`
 * holds to go.mod). [gradle] is the `group:artifact` for a Gradle dependency with its own
 * version, which the test holds to `build.gradle.kts`.
 */
data class LicensedComponent(
    val name: String,
    val version: String?,
    val copyright: String,
    val license: String,
    val goModule: String? = null,
    val gradle: String? = null,
)

/**
 * The Licenses page content: a brief form of THIRD-PARTY, all on one page. The full
 * license texts stay in THIRD-PARTY in the repo; the page says where.
 *
 * Where THIRD-PARTY reproduces a component's license without naming a copyright holder,
 * the entry credits "the <project> authors" rather than guessing at a name.
 */
object Licenses {
    /** The project root: THIRD-PARTY (the full license texts), LICENSE and the docs. */
    const val REPO_URL = "https://github.com/awslabs/ferret-scan-mobile"

    private const val AMAZON = "Amazon.com, Inc. or its affiliates"

    /** This app. The app is Ferret Scan Mobile; Ferret Scan is the engine. */
    val app = LicensedComponent(
        "Ferret Scan Mobile", BuildConfig.VERSION_NAME, AMAZON, "Apache-2.0",
    )

    /** The detection engine, linked into the app through the gomobile binding. */
    val engine = LicensedComponent(
        "Ferret Scan (detection engine)", BuildConfig.ENGINE_SHA_SHORT, AMAZON, "Apache-2.0",
    )

    /** Linked into the engine binding (mobile.aar), as listed in THIRD-PARTY. */
    val goModules = listOf(
        go("pdfcpu", "github.com/pdfcpu/pdfcpu", "v0.16.4", "the pdfcpu authors", "Apache-2.0"),
        go("mscfb", "github.com/richardlehane/mscfb", "v1.0.10", "the mscfb authors", "Apache-2.0"),
        go("msoleps", "github.com/richardlehane/msoleps", "v1.0.6", "the msoleps authors", "Apache-2.0"),
        go("stringprep", "github.com/xdg-go/stringprep", "v1.0.5", "the stringprep authors", "Apache-2.0"),
        go("yaml.v3", "gopkg.in/yaml.v3", "v3.0.1", "Canonical Ltd; Kirill Simonov", "Apache-2.0 and MIT"),
        go("go-yaml v3", "go.yaml.in/yaml/v3", "v3.0.6", "Canonical Ltd; Kirill Simonov", "Apache-2.0 and MIT"),
        go("uax29", "github.com/clipperhouse/uax29/v2", "v2.7.0", "Matt Sherman", "MIT"),
        go("color", "github.com/fatih/color", "v1.19.0", "Fatih Arslan", "MIT"),
        go("go-isatty", "github.com/mattn/go-isatty", "v0.0.24", "Yasuhiro Matsumoto", "MIT"),
        go("go-colorable", "github.com/mattn/go-colorable", "v0.1.16", "Yasuhiro Matsumoto", "MIT"),
        go("go-runewidth", "github.com/mattn/go-runewidth", "v0.0.31", "Yasuhiro Matsumoto", "MIT"),
        go("Go crypto", "golang.org/x/crypto", "v0.59.0", "The Go Authors", "BSD-3-Clause"),
        go("Go image", "golang.org/x/image", "v0.48.0", "The Go Authors", "BSD-3-Clause"),
        go("Go sys", "golang.org/x/sys", "v0.50.0", "The Go Authors", "BSD-3-Clause"),
        go("Go text", "golang.org/x/text", "v0.44.0", "The Go Authors", "BSD-3-Clause"),
        go("tiff", "github.com/hhrutter/tiff", "v1.0.8", "The Go Authors", "BSD-3-Clause"),
        go("pdf", "github.com/ledongthuc/pdf", "v0.0.0-20250511090121-5959a4027728", "The Go Authors", "BSD-3-Clause"),
        go("goexif", "github.com/rwcarlsen/goexif", "v0.0.0-20190401172101-9e8deecbddbd", "Robert Carlsen & Contributors", "BSD-2-Clause"),
    )

    /** Android libraries the app is built with (THIRD-PARTY "Build-time dependencies"). */
    val androidLibraries = listOf(
        LicensedComponent("AndroidX (Jetpack: Compose, Glance, Lifecycle, Navigation, WorkManager and others)",
            null, "The Android Open Source Project", "Apache-2.0"),
        LicensedComponent("Kotlin coroutines", "1.8.1", "JetBrains s.r.o. and contributors", "Apache-2.0",
            gradle = "org.jetbrains.kotlinx:kotlinx-coroutines-android"),
        LicensedComponent("ML Kit text recognition", "16.0.1", "Google LLC", "Apache-2.0",
            gradle = "com.google.mlkit:text-recognition"),
        LicensedComponent("ML Kit GenAI prompt", "1.0.0-beta2", "Google LLC", "Apache-2.0",
            gradle = "com.google.mlkit:genai-prompt"),
        LicensedComponent("Ktor client (via TelemetryDeck)", null, "JetBrains s.r.o. and contributors", "Apache-2.0"),
        LicensedComponent("TelemetryDeck Kotlin SDK", "7.1.0", "TelemetryDeck and contributors", "MIT",
            gradle = "com.telemetrydeck:kotlin-sdk"),
    )

    /** Credits that are not code. */
    val credits = listOf(
        "Artwork" to "Original logo artwork by Olivia Myers McMullin",
        "Color themes" to "Tidewater, Harbor, Twilight, Merlot and Slate are adapted from the " +
            "Noctis themes by Liviu Schera (© 2018 Liviu Schera, MIT).",
    )

    private fun go(name: String, module: String, version: String, copyright: String, license: String) =
        LicensedComponent(name, version, copyright, license, goModule = module)

    /** "Apache-2.0 · © Amazon.com, Inc. or its affiliates", the line under a name. */
    fun detail(c: LicensedComponent): String = "${c.license} · © ${c.copyright}"
}

/**
 * Settings → Licenses: every product and license the app ships, briefly, on one page
 * (the iOS page lists only the app and engine; SPEC §5). The full texts are in
 * THIRD-PARTY; the project on GitHub is linked at the bottom; the link opens the browser, as the iOS About
 * page's GitHub link does. It is the only outbound link on the page, and it carries
 * nothing from the app.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LicensesScreen(onBack: () -> Unit) {
    BackHandler(onBack = onBack)
    val context = LocalContext.current
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Licenses") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(
            Modifier.padding(padding).fillMaxSize(),
            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item { SectionHeader("This app") }
            item { ComponentRow(Licenses.app) }
            item { SectionHeader("Engine") }
            item { ComponentRow(Licenses.engine) }
            item { SectionHeader("Linked into the engine") }
            items(Licenses.goModules, key = { it.goModule!! }) { ComponentRow(it) }
            item { SectionHeader("Android libraries") }
            items(Licenses.androidLibraries, key = { it.name }) { ComponentRow(it) }
            item { SectionHeader("Credits") }
            items(Licenses.credits, key = { it.first }) { (title, text) ->
                Column(Modifier.fillMaxWidth()) {
                    Text(title, style = MaterialTheme.typography.bodyLarge)
                    Text(text, style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            item {
                Column(Modifier.fillMaxWidth().padding(top = 8.dp)) {
                    Text(
                        "The full license texts are in the THIRD-PARTY file, alongside the " +
                            "project's documentation, on GitHub:",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Text(Licenses.REPO_URL, style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    TextButton(onClick = {
                        try {
                            context.startActivity(
                                Intent(Intent.ACTION_VIEW, Uri.parse(Licenses.REPO_URL))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                        } catch (_: ActivityNotFoundException) {
                            // No browser: the URL is printed above to type in elsewhere.
                        }
                    }) {
                        Text("Open on GitHub")
                        Icon(Icons.AutoMirrored.Filled.OpenInNew, contentDescription = null,
                            modifier = Modifier.padding(start = 6.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun SectionHeader(text: String) {
    Text(
        text, style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(top = 8.dp).semantics { heading() },
    )
}

@Composable
private fun ComponentRow(c: LicensedComponent) {
    Column(Modifier.fillMaxWidth()) {
        Text(
            if (c.version != null) "${c.name} ${c.version}" else c.name,
            style = MaterialTheme.typography.bodyLarge,
        )
        Text(Licenses.detail(c), style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
