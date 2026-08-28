// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.datastore.preferences.core.mutablePreferencesOf
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The three-level sensitivity model that replaces the two-state "hide low-confidence
 * findings" toggle, and the upgrade path onto it.
 *
 * Two things are worth more than the rest of this file:
 *
 *  - **[FileFindings.filtering] must COUNT the low band, not zero it.** The predecessor
 *    hardcoded `low = 0`, which was true only because the filter existed solely to remove
 *    lows. With a level that keeps them, zeroing would make EVERYTHING under-report its own
 *    low band. iOS shipped exactly this bug.
 *  - **The migration must never leave an existing user narrower than what they were being
 *    shown.** Opening the app after an update to find the medium and low bands gone from
 *    results already reviewed is the one outcome a scanner must not produce silently.
 *
 * [SensitivityMigration] is driven for real here — `DataMigration` and `Preferences` are
 * plain JVM types, so the actual `shouldMigrate`/`migrate` pair runs, not a paraphrase.
 */
class FindingSensitivityTest {

    // --- includes() -------------------------------------------------------------

    @Test
    fun eachLevelReportsExactlyTheBandsItClaims() {
        val h = FindingSensitivity.HIGH_ONLY
        assertTrue(h.includes(Confidence.HIGH))
        assertFalse(h.includes(Confidence.MEDIUM))
        assertFalse(h.includes(Confidence.LOW))

        val b = FindingSensitivity.BALANCED
        assertTrue(b.includes(Confidence.HIGH))
        assertTrue(b.includes(Confidence.MEDIUM))
        assertFalse(b.includes(Confidence.LOW))

        val e = FindingSensitivity.EVERYTHING
        Confidence.entries.forEach { assertTrue("EVERYTHING must include $it", e.includes(it)) }
    }

    @Test
    fun theLevelsAreOrderedFromNarrowestToWidest() {
        // The Settings list renders `entries` in declaration order, and the order is the
        // one the user reads as a ladder. It is also why the enum must be persisted by
        // NAME: reordering for presentation must never reinterpret stored data.
        assertEquals(
            listOf(
                FindingSensitivity.HIGH_ONLY,
                FindingSensitivity.BALANCED,
                FindingSensitivity.EVERYTHING,
            ),
            FindingSensitivity.entries.toList(),
        )
    }

    @Test
    fun onlyEverythingMayClaimNothingWasFound() {
        // The one sentence a scanner must never get wrong. At the narrower levels the app
        // withheld whole bands, so "No sensitive data found" would assert something it
        // never checked.
        assertEquals("No sensitive data found", FindingSensitivity.EVERYTHING.cleanHeadline)
        assertFalse(FindingSensitivity.BALANCED.cleanHeadline.contains("No sensitive data"))
        assertFalse(FindingSensitivity.HIGH_ONLY.cleanHeadline.contains("No sensitive data"))
        assertEquals("No high-risk findings", FindingSensitivity.HIGH_ONLY.cleanHeadline)
        assertEquals("No findings above low confidence", FindingSensitivity.BALANCED.cleanHeadline)

        // Same rule for the per-file wording, which is a separate string because it is
        // phrased about a file rather than a scan.
        assertEquals(
            "No sensitive data detected in this file.",
            FindingSensitivity.EVERYTHING.perFileCleanHeadline,
        )
        assertFalse(
            FindingSensitivity.HIGH_ONLY.perFileCleanHeadline.contains("No sensitive data"),
        )
    }

    @Test
    fun onlyTheNarrowedLevelsCarryACaveat() {
        assertNull("nothing was withheld, so there is nothing to disclose",
            FindingSensitivity.EVERYTHING.cleanCaveat)
        // HIGH_ONLY withheld TWO bands and has to say both, or the disclosure reads
        // complete while being wrong.
        val highOnly = requireNotNull(FindingSensitivity.HIGH_ONLY.cleanCaveat)
        assertTrue(highOnly, highOnly.contains("Medium") && highOnly.contains("low"))
        assertNotNull(FindingSensitivity.BALANCED.cleanCaveat)
    }

    // --- filtering() ------------------------------------------------------------

    private fun finding(band: Confidence, ordinal: Int) = Finding(
        type = "SSN", validator = "ssn", confidence = band, confidenceScore = 90,
        line = 1, masked = "449-**-****", matchText = "", rationale = "", verdict = "",
        ordinal = ordinal,
    )

    /** One of each band, plus the caveat fields a filter must carry through. */
    private fun oneOfEach() = FileFindings(
        path = "/tmp/a.txt", name = "a.txt",
        findingCount = 3, high = 1, medium = 1, low = 1,
        incomplete = true, incompleteReason = "file too large", error = "",
        findings = listOf(
            finding(Confidence.HIGH, 0),
            finding(Confidence.MEDIUM, 1),
            finding(Confidence.LOW, 2),
        ),
    )

    @Test
    fun everythingKeepsAllThreeBandsAndCountsTheLowOne() {
        // THE regression guard. `low = 0` was hardcoded in the predecessor, so this is the
        // assertion that would have caught iOS's version of the bug.
        val f = oneOfEach().filtering(FindingSensitivity.EVERYTHING)
        assertEquals(3, f.findingCount)
        assertEquals(1, f.high)
        assertEquals(1, f.medium)
        assertEquals("the low band must be COUNTED, not zeroed", 1, f.low)
    }

    @Test
    fun balancedDropsOnlyTheLowBand() {
        val f = oneOfEach().filtering(FindingSensitivity.BALANCED)
        assertEquals(2, f.findingCount)
        assertEquals(1, f.high)
        assertEquals(1, f.medium)
        assertEquals(0, f.low)
        assertEquals(listOf(Confidence.HIGH, Confidence.MEDIUM), f.findings.map { it.confidence })
    }

    @Test
    fun highOnlyDropsMediumAsWellAsLow() {
        val f = oneOfEach().filtering(FindingSensitivity.HIGH_ONLY)
        assertEquals(1, f.findingCount)
        assertEquals(1, f.high)
        assertEquals(0, f.medium)
        assertEquals(0, f.low)
    }

    @Test
    fun theCaveatFieldsSurviveTheFilter() {
        // A file that could not be fully read stays flagged as such however narrow the
        // level is — otherwise narrowing the level would erase the partial-scan warning
        // and turn a filtered file into a clean-looking one.
        val f = oneOfEach().filtering(FindingSensitivity.HIGH_ONLY)
        assertTrue(f.incomplete)
        assertEquals("file too large", f.incompleteReason)
        assertEquals("/tmp/a.txt", f.path)
        assertEquals("a.txt", f.name)
    }

    @Test
    fun filteringNothingReturnsTheSameInstance() {
        // EVERYTHING is the common case and visibleFindingsByPath is recomputed on every
        // recomposition, so the no-op path must not allocate.
        val f = oneOfEach()
        assertSame(f, f.filtering(FindingSensitivity.EVERYTHING))
        // …and so must a narrow level that happens to remove nothing.
        val highs = f.copy(
            findingCount = 1, high = 1, medium = 0, low = 0,
            findings = listOf(finding(Confidence.HIGH, 0)),
        )
        assertSame(highs, highs.filtering(FindingSensitivity.HIGH_ONLY))
    }

    @Test
    fun filteringEverythingOutLeavesAnHonestlyEmptyFile() {
        val onlyLows = oneOfEach().copy(
            findingCount = 1, high = 0, medium = 0, low = 1,
            findings = listOf(finding(Confidence.LOW, 0)),
        )
        val f = onlyLows.filtering(FindingSensitivity.HIGH_ONLY)
        assertEquals(0, f.findingCount)
        assertTrue(f.findings.isEmpty())
        // Still incomplete — "no findings" and "fully examined" are different claims.
        assertTrue(f.incomplete)
    }

    // --- the display filter -----------------------------------------------------

    @Test
    fun theStateFiltersAtDisplayAndLeavesTheDataAlone() {
        val state = ScanUiState(
            findingsByPath = mapOf("/tmp/a.txt" to oneOfEach()),
            sensitivity = FindingSensitivity.HIGH_ONLY,
        )
        assertEquals(1, state.totalFindings)
        assertEquals("the underlying findings must be untouched",
            3, state.findingsByPath.getValue("/tmp/a.txt").findingCount)
    }

    @Test
    fun anAiUpRankIsAppliedBeforeTheBandFilterNotAfter() {
        // The order in visibleFindingsByPath is load-bearing. A MEDIUM finding the model
        // raised to HIGH is precisely the case the AI overlay exists for, and at HIGH_ONLY
        // the reverse order would filter it out before the overlay could ever raise it.
        val medium = finding(Confidence.MEDIUM, 0)
        val file = FileFindings(
            path = "/tmp/a.txt", name = "a.txt",
            findingCount = 1, high = 0, medium = 1, low = 0,
            incomplete = false, error = "", findings = listOf(medium),
        )
        val raising = AIVerdict(
            assessment = AIAssessment.HIGH_RISK,
            reason = "",
            engineConfidence = Confidence.MEDIUM,
            suggestedConfidence = Confidence.HIGH,
        )
        val state = ScanUiState(
            findingsByPath = mapOf(file.path to file),
            aiVerdicts = mapOf(medium.qualifiedId(file.path) to raising),
            sensitivity = FindingSensitivity.HIGH_ONLY,
        )
        assertEquals("the raised finding must survive HIGH_ONLY", 1, state.totalFindings)
        assertEquals(1, state.totalHigh)
    }

    @Test
    fun aFreshInstallDefaultsToBalanced() {
        // Deliberately NOT iOS's highOnly: a first scan full of weak guesses teaches the
        // user to ignore the app, while the medium band still carries real PII that a
        // high-only pass drops entirely. The divergence is recorded in SPEC.md §2.8 so
        // neither platform "corrects" it as drift — this test is the other half of that
        // record, and a silent change to the default fails here.
        assertEquals(FindingSensitivity.BALANCED, ScanSettings().sensitivity)
    }

    @Test
    fun theDefaultOnlyEverAppliesToAFreshInstall() {
        // The default is the LAST branch of the ladder. An existing user reaches one of the
        // earlier ones, so changing the default can never narrow anybody retroactively —
        // which is what makes it safe to change at all.
        assertNull(
            "a fresh install falls through to the default",
            SensitivityMigration.resolve(hideLowPresent = false, hideLow = null, hasScannedBefore = false),
        )
        listOf(
            SensitivityMigration.resolve(true, false, false),
            SensitivityMigration.resolve(true, true, false),
            SensitivityMigration.resolve(false, null, true),
        ).forEach { assertNotNull("an existing user must get an explicit level", it) }
    }

    @Test
    fun theUiStateSeedIsPermissiveEvenThoughTheStoredDefaultNeedNotBe() {
        // DataStore is asynchronous, so ScanUiState holds its own default until the first
        // real emission. That window must fail OPEN: showing more than the user asked for
        // is harmless, while showing fewer bands — or a narrowed clean claim for a level
        // they never chose — is not.
        assertEquals(FindingSensitivity.EVERYTHING, ScanUiState().sensitivity)
    }

    // --- the migration ----------------------------------------------------------

    @Test
    fun aStoredLevelIsNeverMigratedOver() {
        val prefs = mutablePreferencesOf(sensitivityKey to FindingSensitivity.BALANCED.name)
        assertFalse(runBlocking { SensitivityMigration.shouldMigrate(prefs) })
    }

    @Test
    fun aUserWhoHadTheOldTogglePreservesWhatTheyWereSeeing() = runBlocking {
        // hide-low ON meant high + medium, which is exactly BALANCED.
        val on = mutablePreferencesOf(hideLowKey to true)
        assertTrue(SensitivityMigration.shouldMigrate(on))
        assertEquals(
            FindingSensitivity.BALANCED.name,
            SensitivityMigration.migrate(on)[sensitivityKey],
        )
        // hide-low OFF meant all three bands, which is EVERYTHING — NOT the new default.
        val off = mutablePreferencesOf(hideLowKey to false)
        assertEquals(
            FindingSensitivity.EVERYTHING.name,
            SensitivityMigration.migrate(off)[sensitivityKey],
        )
    }

    @Test
    fun aReturningUserWhoNeverOpenedSettingsKeepsEveryBand() = runBlocking {
        // No legacy key at all, so the toggle branch cannot help. Without the scan-history
        // branch this user is indistinguishable from a fresh install and would silently
        // lose the medium and low bands from results they had already reviewed.
        val prefs = mutablePreferencesOf(lastScanMillisKey to 1_760_000_000_000L)
        assertTrue(SensitivityMigration.shouldMigrate(prefs))
        assertEquals(
            FindingSensitivity.EVERYTHING.name,
            SensitivityMigration.migrate(prefs)[sensitivityKey],
        )
    }

    @Test
    fun theLegacyKeyOutranksTheScanHistoryMarker() = runBlocking {
        // Both present — the common case, since setScanSettings writes the whole bundle.
        // The stored value is the more specific evidence and must win, or someone who
        // deliberately hid lows would be widened back to EVERYTHING.
        val prefs = mutablePreferencesOf(
            hideLowKey to true,
            lastScanMillisKey to 1_760_000_000_000L,
        )
        assertEquals(
            FindingSensitivity.BALANCED.name,
            SensitivityMigration.migrate(prefs)[sensitivityKey],
        )
    }

    @Test
    fun aFreshInstallIsLeftAloneSoTheDefaultCanStand() = runBlocking {
        val prefs = mutablePreferencesOf()
        assertTrue(SensitivityMigration.shouldMigrate(prefs))
        assertNull(
            "writing a level here would freeze today's default into storage forever",
            SensitivityMigration.migrate(prefs)[sensitivityKey],
        )
    }

    @Test
    fun migratingRemovesTheLegacyKeySoTheLadderCannotRefire() = runBlocking {
        val migrated = SensitivityMigration.migrate(mutablePreferencesOf(hideLowKey to true))
        assertFalse("the legacy key must be gone", migrated.contains(hideLowKey))
    }

    @Test
    fun migratingKeepsEveryOtherStoredPreference() = runBlocking {
        // A migration returns the WHOLE preferences object, so dropping unrelated keys
        // would silently reset the user's other settings.
        val themeKey = stringPreferencesKey("theme_mode")
        val prefs = mutablePreferencesOf(hideLowKey to true, themeKey to "DARK")
        val migrated = SensitivityMigration.migrate(prefs)
        assertEquals("DARK", migrated[themeKey])
    }

    @Test
    fun theLadderIsAskedInTheRightOrderAsAPureDecision() {
        // The same four branches, stated without DataStore, so the reasoning is readable
        // on its own and a reordering shows up here first.
        fun resolve(present: Boolean, value: Boolean?, scanned: Boolean) =
            SensitivityMigration.resolve(present, value, scanned)

        assertEquals(FindingSensitivity.BALANCED, resolve(true, true, true))
        assertEquals(FindingSensitivity.EVERYTHING, resolve(true, false, true))
        assertEquals(FindingSensitivity.EVERYTHING, resolve(false, null, true))
        assertNull(resolve(false, null, false))
        // Presence with a null value should not happen (the key is a Boolean), but if it
        // ever did, the safe reading is "the user was seeing everything".
        assertEquals(FindingSensitivity.EVERYTHING, resolve(true, null, false))
    }
}
