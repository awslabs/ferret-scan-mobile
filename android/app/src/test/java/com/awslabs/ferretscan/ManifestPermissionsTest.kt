// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the app's permission posture by reading the source manifest as text.
 *
 * This exists because permission declarations have now been silently lost in a merge
 * twice — `POST_NOTIFICATIONS` (leaving the reminder unable to fire on Android 13+,
 * since requesting an undeclared permission returns DENIED with no dialog) and, in
 * build.gradle.kts, the WorkManager dependency it depends on. Nothing else in the
 * test suite reads the manifest, so both breakages compiled, passed CI, and shipped
 * into a test build. A dropped line here changes no Kotlin and fails no other test —
 * so it needs its own assertion.
 *
 * The no-network assertions are the load-bearing ones: ZERO network access is this
 * app's central privacy claim, and ML Kit's transitive INTERNET / ACCESS_NETWORK_STATE
 * are stripped with `tools:node="remove"`. If someone deletes those removals (or adds
 * a network permission outright), that claim silently becomes false. Asserted against
 * the *merged* manifest in the built APK where possible; here we pin the source intent.
 */
class ManifestPermissionsTest {

    private val manifest: String by lazy {
        // Resolve from the module dir (Gradle runs tests with app/ as the working dir),
        // falling back to the repo-root-relative path so the test is location-robust.
        val candidates = listOf(
            File("src/main/AndroidManifest.xml"),
            File("android/app/src/main/AndroidManifest.xml"),
        )
        val found = candidates.firstOrNull { it.isFile }
        requireNotNull(found) { "AndroidManifest.xml not found (looked in: $candidates)" }
        found.readText()
    }

    private fun declares(permission: String): Boolean =
        Regex("""<uses-permission\s+android:name="android\.permission\.$permission"\s*/>""")
            .containsMatchIn(manifest)

    @Test
    fun postNotificationsIsDeclaredSoTheReminderCanActuallyFire() {
        // Requesting an UNDECLARED runtime permission never shows a dialog — the system
        // returns DENIED immediately. The reminder's "Allow notifications" affordance
        // would then be a dead button and an enabled reminder would never post.
        assertTrue(
            "POST_NOTIFICATIONS must stay declared or the scan reminder cannot fire " +
                "on Android 13+ (it was dropped in a merge once already)",
            declares("POST_NOTIFICATIONS"),
        )
    }

    @Test
    fun manageExternalStorageIsDeclaredForTheDeepScanOptIn() {
        // Deep scan is the only door to whole public folders (Android forbids a SAF
        // tree grant on the Downloads root), so losing this strands Quick Scan.
        assertTrue(
            "MANAGE_EXTERNAL_STORAGE must stay declared for the Deep-scan opt-in",
            declares("MANAGE_EXTERNAL_STORAGE"),
        )
    }

    @Test
    fun theOnlyNetworkPermissionIsInternetForTelemetry() {
        // INTERNET is declared for exactly ONE purpose: anonymous usage telemetry
        // (TelemetryDeck, SPEC §2.14) — the single sanctioned exception to §7.1. It is
        // asserted PRESENT rather than absent because the TelemetryDeck AAR declares it
        // transitively anyway; the app's own manifest states the decision explicitly so
        // a network permission is never inherited invisibly from a dependency.
        //
        // Note what this does NOT weaken: telemetry is dormant unless a build injects an
        // App ID, so the permission is present but unused in every default build.
        // TelemetryContentSafetyTest pins that gate (and that the SDK's auto-start
        // provider stays removed); this test pins the permission surface.
        assertTrue(
            "INTERNET must stay declared for telemetry (SPEC §2.14) — and must remain " +
                "the ONLY network permission",
            declares("INTERNET"),
        )

        // ACCESS_NETWORK_STATE stays REMOVED: ML Kit declares it transitively and
        // nothing here inspects connectivity, so the merged manifest is held to the
        // minimum telemetry actually needs.
        assertTrue(
            "ACCESS_NETWORK_STATE must be explicitly removed from the merged manifest",
            Regex(
                """<uses-permission\s+android:name="android\.permission\.ACCESS_NETWORK_STATE"\s+tools:node="remove"\s*/>""",
            ).containsMatchIn(manifest),
        )
        assertFalse(
            "ACCESS_NETWORK_STATE must never be plainly declared (a removal plus a " +
                "declaration resolves in favor of granting it)",
            declares("ACCESS_NETWORK_STATE"),
        )
    }

    @Test
    fun noNetworkPermissionBeyondInternetIsEverAdded() {
        // The real invariant after telemetry: the network surface must not GROW. Any
        // additional network/connectivity permission is a §7.1 decision, not a
        // dependency bump — so adding one has to fail a test and be argued for here.
        val forbidden = listOf(
            "ACCESS_NETWORK_STATE",
            "ACCESS_WIFI_STATE",
            "CHANGE_NETWORK_STATE",
            "CHANGE_WIFI_STATE",
            "ACCESS_FINE_LOCATION",
            "ACCESS_COARSE_LOCATION",
            "READ_PHONE_STATE",
            "BLUETOOTH_CONNECT",
            "NEARBY_WIFI_DEVICES",
        )
        forbidden.forEach {
            assertFalse(
                "$it must never be declared — the only sanctioned egress is telemetry " +
                    "over INTERNET (SPEC §2.14)",
                declares(it),
            )
        }
    }
}
