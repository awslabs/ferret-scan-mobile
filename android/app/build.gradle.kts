// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import java.util.Properties

plugins {
    id("com.android.application")
    // No org.jetbrains.kotlin.android — AGP 9's built-in Kotlin compiles our
    // Kotlin sources (android.builtInKotlin defaults to true). The Compose
    // compiler plugin is still required whenever Compose is enabled.
    id("org.jetbrains.kotlin.plugin.compose")
}

// The ferret-scan engine version this app builds against, read from the repo-root
// go.mod — the engine is an ordinary Go module dependency now, so go.mod is the
// single source of truth and the About screen can never disagree with what was
// actually linked. (This used to read the retired engine.lock.)
//
// Falls back to "unknown" if go.mod or the requirement is missing, so a configure
// never hard-fails on provenance display.
val engineVersion: String = run {
    val goMod = rootProject.projectDir.parentFile?.resolve("go.mod")
    goMod?.takeIf { it.isFile }
        ?.readLines()
        ?.firstOrNull { it.contains("github.com/awslabs/ferret-scan/v2 v") }
        ?.trim()
        ?.substringAfterLast(' ')
        ?: "unknown"
}
// Split the requirement into a HUMAN-READABLE version and a commit SHA, matching the
// iOS "Inject Engine SHA" phase so both About screens name the engine identically.
//
// A Go pseudo-version (v2.3.1-0.20260812030445-aed06783cae7) is machine detail: 37
// characters, and its v2.3.1 prefix is a version that was never released (Go's
// convention is <next-patch>-0.<timestamp>-<sha>, so the released tag is one patch
// BELOW the prefix). Displaying it raw would put an unreleased version number on the
// About screen. So a pseudo-version becomes "<base release>+<short sha>"
// (v2.3.0+aed0678 — "after v2.3.0, at this commit") and a real tag is shown verbatim.
// The build number (versionCode): one more for every pull request merged into main,
// counted from git so no PR ever edits it. `versionName` stays put until a release
// changes it by hand; the build number is what moves.
//
// The count is main's first-parent history: each merge adds one commit to it, and so
// does a commit pushed straight to main (a changelog promotion), which only ever moves
// the number up, as Google Play requires. A PR's own CI build runs on the PR's merge
// commit, so it shows the number it will get if it merges next.
//
// It needs the whole history. A shallow clone would count a handful of commits and
// silently go BACKWARDS, so a shallow clone, a tarball with no .git, or a machine with
// no git falls back to FALLBACK_VERSION_CODE with a warning, rather than a wrong
// number. The release and test-build CI jobs fetch full history for that reason. An
// explicit `-PversionCode=N` wins over both.
val fallbackVersionCode = 2
val appVersionCode: Int = run {
    providers.gradleProperty("versionCode").orNull?.toIntOrNull()?.let { return@run it }
    val repo = rootProject.projectDir.parentFile
    fun git(vararg args: String): String? = runCatching {
        providers.exec {
            workingDir = repo
            commandLine("git", *args)
            isIgnoreExitValue = true
        }.standardOutput.asText.get().trim()
    }.getOrNull()
    val counted = if (git("rev-parse", "--is-shallow-repository") == "false") {
        git("rev-list", "--count", "--first-parent", "HEAD")?.toIntOrNull()
    } else null
    counted ?: fallbackVersionCode.also {
        logger.warn("versionCode: no full git history here (shallow clone or no .git); " +
            "using $it. Fetch full history, or pass -PversionCode=N.")
    }
}

val engineSha: String = Regex("""[0-9a-f]{12}$""").find(engineVersion)?.value ?: engineVersion
val engineShaShort: String = run {
    val isPseudo = engineSha != engineVersion && engineSha.length >= 7
    if (!isPseudo) return@run engineVersion   // a real tag: show it as-is
    val short = engineSha.substring(0, 7)
    // Decrement the patch to name the tag the pseudo-version actually builds on.
    val base = Regex("""^(v\d+\.\d+)\.(\d+)-0\..*""").find(engineVersion)?.let { m ->
        val majMin = m.groupValues[1]
        val patch = m.groupValues[2].toIntOrNull() ?: 0
        "$majMin.${(patch - 1).coerceAtLeast(0)}"
    }
    if (base != null) "$base+$short" else short
}

// TelemetryDeck App ID — the dormancy gate for anonymous usage telemetry
// (SPEC §2.14). EMPTY by default, so a plain `./gradlew assemble*`, CI, and every
// fork build produce an app whose telemetry never initializes and never opens a
// connection. A real ID is never committed.
//
// Resolution order (first match wins):
//   1. -PtelemetryDeckAppId=<uuid>            — one-off / CI
//   2. ~/.gradle/gradle.properties            — user-global, outside the repo
//   3. android/telemetry.properties           — gitignored; see the .example template
//   4. nothing                                → dormant
//
// NOTE: deliberately NOT android/gradle.properties — that file IS tracked, so a key
// placed there would be committed. telemetry.properties is gitignored for that reason
// and is the Android counterpart of ios/Config/Local.xcconfig.
//
// The value reaches the app as a manifest meta-data entry that Telemetry.kt reads;
// a blank value is treated as "absent" there. Deliberately NOT a buildConfigField:
// meta-data keeps it inspectable in the built APK (`aapt2 dump xmltree`), so
// "is telemetry live in this artifact?" is verifiable without decompiling.
val telemetryDeckAppId: String = run {
    // The template's placeholder means "not configured" — treat it as unset so a
    // copied-but-unedited file leaves the build dormant instead of pointing the app
    // at a TelemetryDeck app that doesn't exist.
    val placeholder = "00000000-0000-0000-0000-000000000000"
    val fromProperty = (project.findProperty("telemetryDeckAppId") as String?)?.trim()
    val resolved = if (!fromProperty.isNullOrEmpty()) {
        fromProperty
    } else {
        val local = rootProject.file("telemetry.properties")
        if (local.isFile) {
            val props = Properties()
            local.inputStream().use { stream -> props.load(stream) }
            props.getProperty("telemetryDeckAppId")?.trim().orEmpty()
        } else {
            ""
        }
    }
    if (resolved == placeholder) "" else resolved
}
// Whether a DEBUG build may carry the App ID. OFF unless explicitly asked for — see
// the buildTypes.debug block for why debug is dormant by default, and why this exists
// anyway. Accepts -PtelemetryInDebug=true or ORG_GRADLE_PROJECT_telemetryInDebug=true.
val telemetryInDebug: Boolean =
    (project.findProperty("telemetryInDebug") as String?)?.trim()
        .equals("true", ignoreCase = true)

// Say out loud whether the artifact will phone home. Silence here would make an
// accidental release-with-telemetry (or a config that quietly failed to load)
// indistinguishable from a dormant build in the log.
if (telemetryDeckAppId.isEmpty()) {
    logger.lifecycle("Telemetry: DORMANT (no App ID configured — see android/telemetry.properties.example)")
} else {
    // Keep the literal "App ID ends " prefix: the release/test workflows redact from
    // it, because Actions masks only exact matches of the whole secret and these four
    // characters would otherwise survive masking.
    val scope = if (telemetryInDebug) {
        "RELEASE and DEBUG builds — debug opted in via telemetryInDebug, and its " +
            "signals go to TelemetryDeck TEST mode"
    } else {
        "RELEASE builds only; debug builds stay dormant"
    }
    logger.lifecycle(
        "Telemetry: ENABLED for $scope (App ID ends …${telemetryDeckAppId.takeLast(4)})",
    )
}

android {
    namespace = "com.awslabs.ferretscan"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.awslabs.ferretscan"
        minSdk = 26            // Android 8.0 — matches the "modern only" posture of iOS 16 target
        targetSdk = 36
        // Android versioning is independent of iOS (the two apps are developed
        // separately; feature parity is a goal, not a shared version line).
        // versionCode counts merged PRs (see appVersionCode); never edit it by hand.
        versionCode = appVersionCode
        versionName = "0.2.0"
        // Engine provenance for the About screen: the pinned engine commit this
        // binary was built against (short + full SHA from engine.lock).
        buildConfigField("String", "ENGINE_SHA_SHORT", "\"$engineShaShort\"")
        buildConfigField("String", "ENGINE_SHA", "\"$engineSha\"")
        // Substituted into the manifest's telemetry meta-data. Empty here so the
        // DEFAULT for every build type is dormant; only `release` opts in below.
        manifestPlaceholders["telemetryDeckAppId"] = ""
    }

    buildTypes {
        debug {
            // Telemetry stays DORMANT in debug BY DEFAULT, even when an App ID is
            // configured.
            //
            // The placeholder resolves per-build-type, and defaultConfig applies to
            // all of them — so a configured ID previously landed in the debug APK
            // too, meaning every local run, every emulator smoke test and every
            // screenshot session emitted real signals into the production dataset.
            // (Telemetry.configure sets TelemetryDeck's testMode in DEBUG, which
            // segregates them in the dashboard but still transmits.)
            //
            // Empty by default: developing the app is not usage data, and a beta's
            // numbers should not be diluted by whoever happened to be building it.
            //
            // THE ONE EXCEPTION, opt-in only. That blanket rule also blocks the one
            // build you would actively want — a signed, installable APK whose PURPOSE
            // is proving the telemetry path works end to end. Verifying the pipeline
            // is not "developing the app", and refusing to allow it means the only way
            // to test telemetry is to ship a release and hope.
            //
            // So: dormant unless telemetryInDebug is passed. Nothing changes for an
            // ordinary `./gradlew assembleDebug`, an IDE run, or a CI compile — none
            // of them set it, so none of them transmit. When it IS set, signals land
            // in TelemetryDeck's TEST mode rather than the production dataset,
            // because Telemetry.configure ties testMode to BuildConfig.DEBUG.
            manifestPlaceholders["telemetryDeckAppId"] =
                if (telemetryInDebug) telemetryDeckAppId else ""
        }
        release {
            // The only build type that may phone home. Empty unless this build
            // injected an App ID (see the resolution order above), so an
            // unconfigured release is still dormant.
            manifestPlaceholders["telemetryDeckAppId"] = telemetryDeckAppId
            // R8 code + resource shrinking. Keep rules for the JNI-reached gomobile
            // engine live in proguard-rules.pro (R8 can't see native references, so
            // without them the bridge classes would be stripped/renamed and crash).
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // No kotlinOptions {} block — AGP 9 removed it. With built-in Kotlin the
    // jvmTarget defaults to compileOptions.targetCompatibility (17 above), so no
    // explicit kotlin { compilerOptions { jvmTarget } } is needed.

    buildFeatures {
        compose = true
        buildConfig = true   // VERSION_NAME / ENGINE_SHA_SHORT for About, DEBUG for telemetry test mode
    }
    // The Compose compiler is supplied by the org.jetbrains.kotlin.plugin.compose
    // plugin (applied above), matched to the Kotlin version. No composeOptions
    // version pin is needed with Kotlin 2.0+.
    packaging {
        resources.excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }
}

dependencies {
    // The gomobile-generated AAR (built by ../Makefile.android -> libs/mobile.aar).
    // gomobile bind emits mobile.aar; it needs go's support runtime too.
    implementation(files("$rootDir/libs/mobile.aar"))

    // Keep this BOM on the Compose line the RUNTIME classpath resolves to. TelemetryDeck's
    // kotlin-sdk 7.1.0 pulls lifecycle 2.10, whose lifecycle-viewmodel-compose depends on
    // Compose 1.9 — but only at runtime, so with an older BOM the app COMPILED against 1.7.3
    // and RAN on 1.9.0. 1.9 dropped the FlowRow overload the 1.7 compiler emitted calls to,
    // and the Dashboard crashed with NoSuchMethodError as soon as File Health came on
    // screen. `verifyComposeAlignment` below fails the build if the two drift apart again.
    val composeBom = platform("androidx.compose:compose-bom:2025.08.00")
    implementation(composeBom)
    androidTestImplementation(composeBom)

    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.datastore:datastore-preferences:1.1.1")
    // Home-screen widget (Jetpack Glance): a separate-process AppWidget that reads
    // the app-private Insights snapshot and renders the current exposure. Glance
    // brings its own Compose-for-widgets runtime (not the app's Material3 Compose).
    implementation("androidx.glance:glance-appwidget:1.1.1")
    implementation("androidx.glance:glance-material3:1.1.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.6")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.6")
    implementation("androidx.activity:activity-compose:1.9.2")
    // Single-activity navigation: one real back stack so system/predictive back
    // pops in-app hierarchy, and every destination keeps its own saved state.
    implementation("androidx.navigation:navigation-compose:2.8.2")
    implementation("androidx.documentfile:documentfile:1.0.1")
    // Background scan reminder (WorkManager one-shot). Required by ScanReminder.kt,
    // which imports androidx.work.*. This line was present on the reminder feature
    // branch but got dropped from main during a later dependency-block merge (the
    // widget/photo merges), leaving main unable to compile. Restored here.
    implementation("androidx.work:work-runtime-ktx:2.9.1")
    // Photo/OCR scan: ML Kit Text Recognition v2, BUNDLED Latin model — the model
    // is linked into the APK, so OCR runs fully on-device with NO network and NO
    // INTERNET permission (the unbundled play-services variant downloads the model
    // at runtime, which would break the on-device-only invariant). ~4 MB/ABI.
    implementation("com.google.mlkit:text-recognition:16.0.1")
    // On-device AI second opinion (SPEC §2.13): ML Kit GenAI Prompt API → Gemini Nano
    // via the AICore system service. INFERENCE is on-device/offline; the ONLY network
    // event is a one-time, user-initiated model provisioning performed by AICore (not
    // this app). Beta API, gated at runtime on checkStatus() — available on a small
    // minority of 2024+ flagship devices; everywhere else the feature is hidden.
    implementation("com.google.mlkit:genai-prompt:1.0.0-beta2")
    // Anonymous usage telemetry (SPEC §2.14) — the iOS app's TelemetryDeck SwiftSDK
    // counterpart. This is the ONE sanctioned network exception, and it is dormant
    // unless telemetryDeckAppId is injected at build time (see above). The AAR
    // declares INTERNET and ships an auto-start ContentProvider; the provider is
    // REMOVED in AndroidManifest.xml so the SDK can only ever start through
    // Telemetry.configure(), i.e. only when an App ID exists.
    implementation("com.telemetrydeck:kotlin-sdk:7.1.0")

    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.material3:material3")

    testImplementation("junit:junit:4.13.2")
    // Real org.json for JVM unit tests: the android.jar org.json is a non-functional
    // stub under unit tests, so InsightsJson's encode/decode round-trip needs the
    // actual implementation on the test classpath. (Matches the platform's org.json.)
    testImplementation("org.json:json:20260814")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-tooling")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}

// Compose must be the same version at compile time and at runtime. A library can raise Compose
// on the runtime classpath alone (see the BOM comment above); the app then calls methods that
// no longer exist, which compiles, passes every unit test, and crashes on a device. This makes
// that drift a build failure. Runs before every build, for both build types.
val verifyComposeAlignment by tasks.registering {
    group = "verification"
    description = "Fails when Compose resolves to different versions at compile time and runtime."
    val pairs = listOf("debug", "release").map { variant ->
        Triple(
            variant,
            configurations.named("${variant}CompileClasspath")
                .flatMap { it.incoming.artifacts.resolvedArtifacts },
            configurations.named("${variant}RuntimeClasspath")
                .flatMap { it.incoming.artifacts.resolvedArtifacts },
        )
    }
    pairs.forEach { (_, compile, runtime) -> inputs.files(compile.map { a -> a.map { it.file } }); inputs.files(runtime.map { a -> a.map { it.file } }) }
    doLast {
        fun composeVersions(artifacts: Set<org.gradle.api.artifacts.result.ResolvedArtifactResult>) =
            artifacts.mapNotNull { it.id.componentIdentifier as? org.gradle.api.artifacts.component.ModuleComponentIdentifier }
                .filter { it.group.startsWith("androidx.compose.") }
                .associate { "${it.group}:${it.module}" to it.version }
        val problems = pairs.flatMap { (variant, compile, runtime) ->
            val c = composeVersions(compile.get())
            val r = composeVersions(runtime.get())
            c.keys.intersect(r.keys).filter { c[it] != r[it] }
                .map { "$variant: $it compiles against ${c[it]} but runs on ${r[it]}" }
        }
        if (problems.isNotEmpty()) {
            throw GradleException(
                "Compose versions drifted between compile and runtime classpaths — raise the " +
                    "compose-bom to the runtime line:\n  " + problems.joinToString("\n  "),
            )
        }
    }
}
tasks.named("preBuild") { dependsOn(verifyComposeAlignment) }
