// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the property that makes telemetry acceptable in a tool that reads people's
 * private files: **scan content cannot be expressed** by the telemetry API, so a
 * leak would have to be a deliberate API change rather than a careless call site.
 *
 * Two complementary halves:
 *
 * 1. **Behavioral** — everything [Telemetry.Param] can produce is a closed enum's
 *    label, a bucketed count, or "true"/"false". Verified by construction below.
 * 2. **Structural** — [Telemetry]'s source declares no String-carrying parameter,
 *    and the SDK is only ever started behind the App-ID gate. Verified by reading
 *    the source, for the same reason as [ManifestPermissionsTest] and
 *    [MaskedByDefaultUiTest]: the defect being guarded is the *addition* of an API
 *    that no existing test would exercise, so nothing else can fail on it.
 */
class TelemetryContentSafetyTest {

    private val source: String by lazy {
        val candidates = listOf(
            File("src/main/java/com/awslabs/ferretscan/Telemetry.kt"),
            File("android/app/src/main/java/com/awslabs/ferretscan/Telemetry.kt"),
        )
        val found = candidates.firstOrNull { it.isFile }
        requireNotNull(found) { "Telemetry.kt not found (looked in: $candidates)" }
        found.readText()
    }

    private val manifest: String by lazy {
        val candidates = listOf(
            File("src/main/AndroidManifest.xml"),
            File("android/app/src/main/AndroidManifest.xml"),
        )
        requireNotNull(candidates.firstOrNull { it.isFile }).readText()
    }

    // --- 1. Behavioral: every producible value is closed ---

    /**
     * The complete set of strings the whole API can put on the wire, enumerated by
     * construction. If a future change lets a caller-supplied string through, it
     * cannot appear here — and the assertions below would not constrain it — so this
     * pairs with the structural half.
     */
    private fun allProducibleValues(): List<String> = buildList {
        val probes = listOf(Int.MIN_VALUE, -1, 0, 1, 3, 42, 1_000, Int.MAX_VALUE)
        for (k in Telemetry.CountKey.entries) {
            for (n in probes) add(Telemetry.Param.Count(k, n).keyValue.second)
        }
        for (k in Telemetry.FlagKey.entries) {
            add(Telemetry.Param.Flag(k, true).keyValue.second)
            add(Telemetry.Param.Flag(k, false).keyValue.second)
        }
        for (c in Telemetry.AICap.entries) {
            add(Telemetry.Param.Choose(Telemetry.Choice.AiCapability(c)).keyValue.second)
        }
        for (d in Telemetry.DurationBucket.entries) {
            add(Telemetry.Param.Choose(Telemetry.Choice.ScanDuration(d)).keyValue.second)
        }
        for (b in Telemetry.Band.entries) {
            add(Telemetry.Param.Choose(Telemetry.Choice.TopBand(b)).keyValue.second)
        }
        for (f in Telemetry.FractionBucket.entries) {
            add(Telemetry.Param.Choose(Telemetry.Choice.DetectorsEnabled(f)).keyValue.second)
        }
    }

    @Test
    fun theEntireValueSpaceIsSmallAndClosed() {
        val distinct = allProducibleValues().toSet()
        // A closed vocabulary is necessarily tiny. A file name, path or secret could
        // never be a member of a set this size.
        assertTrue(
            "the producible value set grew to ${distinct.size}; telemetry values must " +
                "stay a small closed vocabulary",
            distinct.size < 60,
        )
        // Nothing that looks like a path, a file, an email, or a key can be produced.
        val forbidden = listOf("/", "\\", ".txt", ".csv", ".pdf", "@", "AKIA", "•", ":")
        distinct.forEach { v ->
            forbidden.forEach { bad ->
                assertFalse("producible value \"$v\" contains \"$bad\"", v.contains(bad))
            }
        }
    }

    @Test
    fun everyProducibleValueIsShortAndPlain() {
        // Bounded length + a restricted alphabet: no room for content, and no
        // separator that could smuggle a structured payload. The bound is generous
        // enough for the longest legitimate enum label ("appleIntelligenceNotEnabled"
        // on iOS, "deviceNotEligible" here) while still far too small to hold a path,
        // a file name, or a secret.
        val allowed = Regex("""^[A-Za-z0-9<>+\-]+$""")
        allProducibleValues().toSet().forEach { v ->
            assertTrue("value \"$v\" is unexpectedly long", v.length <= 32)
            assertTrue("value \"$v\" uses characters outside the allowed alphabet", allowed.matches(v))
        }
    }

    @Test
    fun everyParameterKeyIsAlsoClosed() {
        // Keys are as fixed as values — a caller cannot invent one.
        val keys = buildList {
            Telemetry.CountKey.entries.forEach { add(it.wire) }
            Telemetry.FlagKey.entries.forEach { add(it.wire) }
            add(Telemetry.Choice.AiCapability(Telemetry.AICap.AVAILABLE).keyValue.first)
            add(Telemetry.Choice.ScanDuration(Telemetry.DurationBucket.SUB_1S).keyValue.first)
            add(Telemetry.Choice.TopBand(Telemetry.Band.NONE).keyValue.first)
            add(Telemetry.Choice.DetectorsEnabled(Telemetry.FractionBucket.ALL).keyValue.first)
        }
        assertEquals("parameter keys must be unique", keys.size, keys.toSet().size)
        val identifier = Regex("""^[a-zA-Z][a-zA-Z0-9]*$""")
        keys.forEach { assertTrue("key \"$it\" is not a plain identifier", identifier.matches(it)) }
    }

    @Test
    fun everyEventNameIsClosedAndCarriesNoContent() {
        val signals = Telemetry.Event.entries.map { it.signal }
        assertEquals("event signals must be unique", signals.size, signals.toSet().size)
        // Namespaced dotted identifiers only ("Scan.folder.completed") — never a path.
        val shape = Regex("""^[A-Za-z]+(\.[A-Za-z]+)+$""")
        signals.forEach { assertTrue("event signal \"$it\" is not a plain dotted name", shape.matches(it)) }
    }

    @Test
    fun theEventSetMatchesTheDocumentedContract() {
        // SPEC §2.14 enumerates the complete event set and iOS pins the same strings.
        // Adding an event is a reviewable decision, so it must be made here too.
        assertEquals(
            setOf(
                "App.launched",
                "Scan.folder.completed",
                "Scan.photo.completed",
                "Findings.revealUsed",
                "AI.secondOpinionUsed",
                "Report.exported",
                "Scan.error",
                "Scan.cancelled",
            ),
            Telemetry.Event.entries.map { it.signal }.toSet(),
        )
    }

    // --- 2. Structural: the API shape and the dormancy gate ---

    @Test
    fun noParamSubclassCanCarryAFreeFormString() {
        // The load-bearing structural claim. `Param` is a sealed interface, so this
        // enumeration is complete: a new subclass must be declared in this file and
        // would change the source this test reads.
        val paramBlock = source.substringAfter("sealed interface Param").substringBefore("\n    /** Which bucket tier")
        // Every data class in the Param block must take only enum/primitive fields.
        val ctorArgs = Regex("""data class \w+\(([^)]*)\)""").findAll(paramBlock)
            .map { it.groupValues[1] }
            .toList()
        assertTrue("expected to find Param subclasses", ctorArgs.isNotEmpty())
        ctorArgs.forEach { args ->
            assertFalse(
                "a Param subclass declares a String field (`$args`) — telemetry must " +
                    "never accept a free-form string; see SPEC §2.14",
                Regex(""":\s*String\b""").containsMatchIn(args),
            )
        }
        // And the public send() takes only the closed Param type — no String overload.
        assertFalse(
            "Telemetry.send must not accept a raw String payload",
            Regex("""fun send\([^)]*:\s*String""").containsMatchIn(source),
        )
    }

    @Test
    fun theChoiceCarrierOnlyHoldsClosedEnums() {
        val choiceBlock = source.substringAfter("sealed interface Choice").substringBefore("* Fixed salt")
        val ctorArgs = Regex("""data class \w+\(([^)]*)\)""").findAll(choiceBlock)
            .map { it.groupValues[1] }
            .toList()
        assertTrue("expected to find Choice subclasses", ctorArgs.isNotEmpty())
        ctorArgs.forEach { args ->
            assertFalse(
                "a Choice subclass declares a String field (`$args`) — the categorical " +
                    "carrier must hold only closed enums",
                Regex(""":\s*String\b""").containsMatchIn(args),
            )
        }
    }

    @Test
    fun theSdkIsOnlyEverStartedBehindTheAppIdGate() {
        // Dormancy is the promise that a default build never opens a connection. It
        // rests on exactly one call to TelemetryDeck.start(), guarded by a non-blank
        // App ID resolved from the manifest.
        val starts = Regex("""TelemetryDeck\.start\(""").findAll(source).count()
        assertEquals("TelemetryDeck.start() must be called from exactly one place", 1, starts)

        val configureBody = source.substringAfter("fun configure(context: Context)")
            .substringBefore("\n    /**")
        assertTrue(
            "configure() must return early when no App ID is present",
            configureBody.contains("appIdFrom(context) ?: return"),
        )
        // The gate treats blank as absent, so the committed empty default means "off".
        assertTrue(
            "a blank App ID must be treated as absent",
            source.contains("takeIf { it.isNotBlank() }"),
        )
        // Every send path is inert until configure() succeeded.
        val sendBody = source.substringAfter("fun send(event: Event").substringBefore("\n    //")
        assertTrue("send() must no-op while inactive", sendBody.contains("if (!isActive) return"))
    }

    @Test
    fun theManifestKeepsTheSdkFromStartingItself() {
        // The AAR ships a ContentProvider that would start the SDK at process creation,
        // bypassing configure() entirely and breaking the dormancy guarantee.
        assertTrue(
            "the TelemetryDeck auto-start ContentProvider must stay removed, or " +
                "\"no App ID\" would no longer mean \"no SDK\"",
            Regex(
                """<provider[^>]*com\.telemetrydeck\.sdk\.TelemetryDeckInitProvider[\s\S]*?tools:node="remove"""",
            ).containsMatchIn(manifest),
        )
    }

    @Test
    fun theManifestShipsAnEmptyAppIdPlaceholder() {
        // The App ID must arrive from a build-time placeholder, never a committed
        // literal — so no real ID can be in version control and the default is off.
        assertTrue(
            "the telemetry meta-data must be a build-time placeholder",
            Regex(
                """android:name="com\.awslabs\.ferretscan\.TelemetryDeckAppID"\s+""" +
                    """android:value="\$\{telemetryDeckAppId\}"""",
            ).containsMatchIn(manifest),
        )
        // The key the manifest declares must be the key the code reads.
        assertEquals("com.awslabs.ferretscan.TelemetryDeckAppID", Telemetry.APP_ID_META_KEY)
    }

    @Test
    fun noRealAppIdIsCommittedInTheBuildScript() {
        val gradle = listOf(
            File("build.gradle.kts"),
            File("android/app/build.gradle.kts"),
        ).firstOrNull { it.isFile }?.readText()
        requireNotNull(gradle) { "app/build.gradle.kts not found" }
        // The ID must be resolved at build time, never hardcoded.
        assertTrue(
            "telemetryDeckAppId must be resolved from a Gradle property",
            gradle.contains("""findProperty("telemetryDeckAppId")"""),
        )
        // The ONLY UUID-shaped literal allowed in the build script is the template's
        // placeholder, which the resolver maps to "" (so a copied-but-unedited
        // telemetry.properties leaves the build dormant). Any OTHER UUID would mean a
        // real App ID had been committed.
        val placeholder = "00000000-0000-0000-0000-000000000000"
        val uuids = Regex("""[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}""")
            .findAll(gradle).map { it.value }.toSet()
        assertEquals(
            "a real TelemetryDeck App ID must never be committed to the build script " +
                "(found: ${uuids - placeholder})",
            emptySet<String>(), uuids - placeholder,
        )
        // And that placeholder must actually be neutralized, not merely present.
        assertTrue(
            "the template placeholder must resolve to empty, so a copied-but-unedited " +
                "telemetry.properties keeps the build dormant",
            Regex("""if\s*\(resolved\s*==\s*placeholder\)\s*""""").containsMatchIn(gradle),
        )
    }

    @Test
    fun theLocalAppIdFileIsGitignoredAndOnlyTheTemplateIsCommitted() {
        // The whole point of android/telemetry.properties is that a developer's real
        // App ID lives there and never reaches the remote. That rests entirely on the
        // .gitignore entry, which nothing else in the suite would notice losing.
        val gitignore = listOf(File("../../.gitignore"), File(".gitignore"))
            .firstOrNull { it.isFile }?.readText()
        requireNotNull(gitignore) { ".gitignore not found" }
        assertTrue(
            "android/telemetry.properties MUST stay gitignored — it holds a developer's " +
                "TelemetryDeck App ID and must never be committed",
            gitignore.lineSequence().any { it.trim() == "android/telemetry.properties" },
        )
        // The template must NOT be ignored: it is the committed documentation of the
        // expected shape (mirrors ios/Config/Local.xcconfig.example).
        assertFalse(
            "the .example template should stay committed",
            gitignore.lineSequence().any { it.trim() == "android/telemetry.properties.example" },
        )
        // A real key must never sit in the tracked gradle.properties. Guard the file
        // itself rather than trusting convention.
        val trackedProps = listOf(File("../gradle.properties"), File("android/gradle.properties"))
            .firstOrNull { it.isFile }?.readText()
        if (trackedProps != null) {
            assertFalse(
                "android/gradle.properties is TRACKED — a telemetryDeckAppId here would be " +
                    "committed; put it in the gitignored android/telemetry.properties instead",
                trackedProps.contains("telemetryDeckAppId"),
            )
        }
    }

    /**
     * Renamed from `onlyReleaseBuildsCanCarryAnAppId`, because release is no longer the
     * only build type that MAY carry one — debug can too, but only when a build
     * explicitly asks via `telemetryInDebug`.
     *
     * The rule this enforces is narrower than "release only" but is the one that
     * actually protects the dataset: NO build type carries an App ID unless something
     * deliberately puts it there. Ordinary development — `./gradlew assembleDebug`, an
     * IDE run, the CodeQL compile — passes nothing, so it stays dormant, which is the
     * whole point of the original rule. What the opt-in buys is the build the blanket
     * version made impossible: an installable APK whose purpose is proving the
     * telemetry path works, whose signals go to TelemetryDeck's TEST mode because
     * Telemetry.configure ties testMode to BuildConfig.DEBUG.
     *
     * The old wording was assert-by-shape ("the placeholder must literally be `= \"\"`"),
     * which is why relaxing the rule broke it. This version asserts the same guarantee
     * against the new shape: the assignment is gated on the opt-in, and its ELSE branch
     * is empty — plus the opt-in itself only fires on a literal "true", so a stray or
     * set-but-empty property cannot switch telemetry on by accident.
     */
    @Test
    fun onlyReleaseCarriesAnAppIdUnlessDebugExplicitlyOptsIn() {
        val gradle = listOf(
            File("build.gradle.kts"),
            File("android/app/build.gradle.kts"),
        ).firstOrNull { it.isFile }?.readText()
        requireNotNull(gradle) { "app/build.gradle.kts not found" }

        // The manifest placeholder resolves PER BUILD TYPE, and defaultConfig applies
        // to all of them — so setting the real ID there put it in the debug APK too,
        // and every local run, emulator smoke test and screenshot session emitted real
        // signals. defaultConfig must therefore pin it EMPTY and only `release` opt in.
        val defaultConfigBlock = gradle.substringAfter("defaultConfig {").substringBefore("\n    }")
        assertTrue(
            "defaultConfig must set the telemetry placeholder to \"\" so every build " +
                "type is dormant by default",
            Regex("""manifestPlaceholders\["telemetryDeckAppId"\]\s*=\s*""""")
                .containsMatchIn(defaultConfigBlock),
        )
        assertFalse(
            "defaultConfig must NOT set the real App ID — that leaks telemetry into " +
                "debug builds",
            defaultConfigBlock.contains("manifestPlaceholders[\"telemetryDeckAppId\"] = telemetryDeckAppId"),
        )

        // debug must state its intent explicitly (not merely inherit), and that intent
        // must be "empty unless someone opted in". Whitespace is collapsed so the
        // assertion does not depend on where the assignment happens to wrap.
        val debugBlock = gradle.substringAfter("debug {").substringBefore("\n        }")
        val debugOneLine = debugBlock.replace(Regex("\\s+"), " ")
        assertTrue(
            "the debug build type must gate the App ID behind the telemetryInDebug " +
                "opt-in and fall back to an EMPTY placeholder, so an ordinary debug " +
                "build never transmits",
            debugOneLine.contains(
                "manifestPlaceholders[\"telemetryDeckAppId\"] = " +
                    "if (telemetryInDebug) telemetryDeckAppId else \"\"",
            ),
        )
        // The gate is only worth anything if it defaults closed: a property that is
        // absent, empty, or set to something other than "true" must NOT open it.
        assertTrue(
            "telemetryInDebug must be read from a Gradle property and require a " +
                "literal \"true\", so nothing switches telemetry on by accident",
            gradle.contains("findProperty(\"telemetryInDebug\")") &&
                gradle.contains(".equals(\"true\", ignoreCase = true)"),
        )

        // …and release is the one build type that carries it with no opt-in at all.
        val releaseBlock = gradle.substringAfter("release {").substringBefore("\n        }")
        assertTrue(
            "the release build type must be the one that carries the resolved App ID",
            releaseBlock.contains("manifestPlaceholders[\"telemetryDeckAppId\"] = telemetryDeckAppId"),
        )
    }

    @Test
    fun theTemplateDocumentsThePlaceholderItActuallyUses() {
        // If the template's value and the build script's neutralized placeholder ever
        // diverge, copying the template would silently produce an ENABLED build.
        val template = listOf(
            File("../telemetry.properties.example"),
            File("android/telemetry.properties.example"),
        ).firstOrNull { it.isFile }?.readText()
        requireNotNull(template) { "android/telemetry.properties.example not found" }
        assertTrue(
            "the template must ship the same placeholder the build script neutralizes",
            template.contains("telemetryDeckAppId=00000000-0000-0000-0000-000000000000"),
        )
    }

    @Test
    fun theSaltIsCommittedStableAndNotTheIosOne() {
        // The salt must be a fixed committed constant (stable per-device identity) and
        // must differ from iOS's, since the two platforms have separate install-id
        // spaces and a shared salt would buy nothing.
        val salt = Regex("""USER_SALT = "([^"]+)"""").find(source)?.groupValues?.get(1)
        requireNotNull(salt) { "USER_SALT not found — it must stay a committed constant" }
        assertTrue("the salt must be long enough to be meaningful", salt.length >= 32)
        assertFalse(
            "the Android salt must not be the iOS salt",
            salt == "TcO9ObJGe7OfJfoVoXRq2hBcDeVofh3MCmnJwtz3rRPYevj573LZ1gSFHnaycmRi",
        )
    }
}
