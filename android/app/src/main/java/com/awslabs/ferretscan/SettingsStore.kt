// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import androidx.datastore.core.DataMigration
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.core.stringSetPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map

// Keys that [SensitivityMigration] and [SettingsStore] BOTH touch, hoisted to file scope
// so the migration and the read path can never disagree about a name.
internal val sensitivityKey = stringPreferencesKey("scan_finding_sensitivity")
// The two-state predecessor of [sensitivityKey]. No longer written — kept only so the
// migration can read what the user was being shown. Removed once the level is stored.
internal val hideLowKey = booleanPreferencesKey("scan_hide_low_confidence")
// The reminder's anchor: epoch millis of the most recent COMPLETED content scan,
// bumped on every scan regardless of findings or the save-history opt-out (the
// Android analog of iOS's separate `lastScanDate` UserDefault). Kept out of
// ScanSettings because it's app-written telemetry, not a user-facing toggle, and
// must stay independent of saveScanHistory. Null until the first scan completes.
internal val lastScanMillisKey = longPreferencesKey("last_scan_millis")

/**
 * Decides what sensitivity level an EXISTING install lands on when it first runs a build
 * that has one, so nobody silently loses confidence bands from results they had already
 * been shown. Mirrors iOS's four-branch ladder (ScanSettings.swift:162-186), with the
 * markers Android actually has.
 *
 * A `DataMigration` rather than iOS's derive-on-every-read: it runs once, atomically,
 * before the first read, so [SettingsStore.toScanSettings] stays a trivial `?:` and cannot
 * drift — and the persisted state is self-describing afterwards, which iOS's non-persisting
 * init is not. There is no restore path to worry about (`allowBackup="false"` plus
 * data_extraction_rules.xml excluding every domain), so this is in-place upgrade only.
 */
internal object SensitivityMigration : DataMigration<Preferences> {

    override suspend fun shouldMigrate(currentData: Preferences): Boolean =
        currentData[sensitivityKey] == null

    override suspend fun migrate(currentData: Preferences): Preferences {
        val prefs = currentData.toMutablePreferences()
        val resolved = resolve(
            hideLowPresent = currentData.contains(hideLowKey),
            hideLow = currentData[hideLowKey],
            hasScannedBefore = currentData.contains(lastScanMillisKey),
        )
        if (resolved != null) {
            prefs[sensitivityKey] = resolved.name
            // Drop the legacy key now the level supersedes it, so the ladder can never
            // re-fire against a stale value if the level is ever cleared.
            prefs.remove(hideLowKey)
        }
        return prefs
    }

    override suspend fun cleanUp() = Unit

    /**
     * The ladder, as a pure function. Returns null to mean "write nothing and let
     * [ScanSettings]'s own default stand" — the genuinely-fresh-install case.
     *
     * Note the second branch turns on the key's PRESENCE, not its value, and that this
     * reaches the right answer on Android for a different reason than on iOS.
     * [SettingsStore.setScanSettings] writes the WHOLE bundle at once, so the legacy key
     * is present for anyone who ever changed ANY setting — not just this one. That is
     * still correct, because whatever value is stored IS what they were being shown, and
     * Android's old default was `false` (lows shown), so such a user is preserved at
     * EVERYTHING. But it means the third branch is what actually catches a returning user
     * who never opened Settings, so both branches are genuinely needed. Do not delete
     * either one as redundant.
     */
    fun resolve(
        hideLowPresent: Boolean,
        hideLow: Boolean?,
        hasScannedBefore: Boolean,
    ): FindingSensitivity? = when {
        // The user had the old toggle stored: PRESERVE what they were seeing. Quietly
        // dropping the medium band from someone's existing scans would hide findings they
        // had already been shown — the one outcome a scanner must never produce silently.
        hideLowPresent -> if (hideLow == true) FindingSensitivity.BALANCED else FindingSensitivity.EVERYTHING
        // An existing user who never opened Settings, so there is no legacy key to read.
        // Without this they would be indistinguishable from a brand-new install and would
        // open the app to find bands missing from results they had already reviewed — the
        // same outcome as above, reached by a different route. `last_scan_millis` is the
        // marker because it is only ever written after a COMPLETED scan, so its presence
        // means the app has produced results for this user before.
        hasScannedBefore -> FindingSensitivity.EVERYTHING
        // Genuinely fresh install: no stored level, no legacy toggle, no scan history.
        else -> null
    }
}

// One process-wide DataStore for lightweight app preferences.
private val Context.dataStore by preferencesDataStore(
    name = "ferret_scan_prefs",
    produceMigrations = { listOf(SensitivityMigration) },
)

/**
 * Persists lightweight UI preferences: theme mode, scan settings, and the most
 * recent SAF tree URI. Persisting scan settings matters for a security tool —
 * silently reverting a user's detector selection to defaults would change what
 * sensitive data is surfaced — and persisting the tree URI lets a scan survive
 * process death (paired with the OS-level persistable permission grant).
 */
class SettingsStore(private val context: Context) {

    private val themeKey = stringPreferencesKey("theme_mode")
    private val recursiveKey = booleanPreferencesKey("scan_recursive")
    private val includeHiddenKey = booleanPreferencesKey("scan_include_hidden")
    private val rememberFolderKey = booleanPreferencesKey("scan_remember_last_folder")
    private val saveHistoryKey = booleanPreferencesKey("scan_save_history")
    private val deepScanKey = booleanPreferencesKey("scan_deep_scan_enabled")
    private val aiSecondOpinionKey = booleanPreferencesKey("ai_second_opinion_enabled")
    private val reminderEnabledKey = booleanPreferencesKey("scan_reminder_enabled")
    private val reminderIntervalKey = intPreferencesKey("scan_reminder_interval_days")
    private val clipboardClearKey = intPreferencesKey("clipboard_clear_seconds")
    private val photoScanLimitKey = intPreferencesKey("photo_scan_limit")
    private val disabledChecksKey = stringSetPreferencesKey("scan_disabled_checks")
    // Legacy: the one folder Android remembered before it kept a list. Read only to migrate.
    private val lastTreeUriKey = stringPreferencesKey("last_tree_uri")
    // Every remembered SAF folder, oldest first, newline-separated (a tree URI never contains a
    // newline). A list rather than a set because order is meaning: the most recent folder is
    // the one the launch restore re-opens.
    private val rememberedTreesKey = stringPreferencesKey("remembered_tree_uris")
    // Set once the first-launch "Where should Ferret Scan look?" list was shown or skipped.
    private val placesIntroSeenKey = booleanPreferencesKey("places_intro_seen")
    // Set once the app has asked for the photo permission, so a later Allow can tell "Android
    // will show its dialog" from "the decision is recorded; only Settings can change it".
    private val photosRequestedKey = booleanPreferencesKey("photos_requested")

    /** The persisted theme mode, defaulting to SYSTEM. */
    val themeMode: Flow<ThemeMode> = context.dataStore.data.map { prefs ->
        runCatching { ThemeMode.valueOf(prefs[themeKey] ?: ThemeMode.SYSTEM.name) }
            .getOrDefault(ThemeMode.SYSTEM)
    }

    /** The persisted scan settings, defaulting to [ScanSettings]. */
    val scanSettings: Flow<ScanSettings> = context.dataStore.data.map { it.toScanSettings() }

    /**
     * Every remembered SAF tree URI, oldest first. An install from before the list existed
     * reads as its one remembered folder until the list is first written, which also drops the
     * legacy key — the iOS migration from `lastFolderBookmark` to `folderBookmarks`.
     */
    val rememberedTreeUris: Flow<List<String>> = context.dataStore.data.map { prefs ->
        prefs[rememberedTreesKey]?.let { RememberedTrees.decode(it) }
            ?: listOfNotNull(prefs[lastTreeUriKey])
    }

    /** Epoch millis of the most recent completed scan, or null if never scanned. */
    val lastScanMillis: Flow<Long?> = context.dataStore.data.map { it[lastScanMillisKey] }

    /** Read the last-scan timestamp once (for reminder scheduling). */
    suspend fun readLastScanMillis(): Long? = context.dataStore.data.first()[lastScanMillisKey]

    /** Record that a scan just completed (the reminder anchor). Null clears it. */
    suspend fun setLastScanMillis(millis: Long?) {
        context.dataStore.edit { prefs ->
            if (millis == null) prefs.remove(lastScanMillisKey) else prefs[lastScanMillisKey] = millis
        }
    }

    suspend fun setThemeMode(mode: ThemeMode) {
        context.dataStore.edit { it[themeKey] = mode.name }
    }

    suspend fun setScanSettings(settings: ScanSettings) {
        context.dataStore.edit { prefs ->
            prefs[recursiveKey] = settings.recursive
            prefs[includeHiddenKey] = settings.includeHidden
            // Persisted by NAME so reordering the enum cannot reinterpret stored data.
            // The legacy hideLowKey is deliberately NOT written any more — see
            // [SensitivityMigration], which is the only thing that still reads it.
            prefs[sensitivityKey] = settings.sensitivity.name
            prefs[rememberFolderKey] = settings.rememberLastFolder
            prefs[saveHistoryKey] = settings.saveScanHistory
            prefs[deepScanKey] = settings.deepScanEnabled
            prefs[reminderEnabledKey] = settings.reminderEnabled
            prefs[reminderIntervalKey] = settings.reminderIntervalDays
            prefs[aiSecondOpinionKey] = settings.aiSecondOpinionEnabled
            prefs[clipboardClearKey] = settings.clipboardClearSeconds
            prefs[photoScanLimitKey] = settings.photoScanLimit
            prefs[disabledChecksKey] = settings.disabledChecks
        }
    }

    val placesIntroSeen: Flow<Boolean> = context.dataStore.data.map { it[placesIntroSeenKey] ?: false }
    suspend fun setPlacesIntroSeen() { context.dataStore.edit { it[placesIntroSeenKey] = true } }

    val photosRequested: Flow<Boolean> = context.dataStore.data.map { it[photosRequestedKey] ?: false }
    suspend fun setPhotosRequested() { context.dataStore.edit { it[photosRequestedKey] = true } }

    /** Replace the remembered list (oldest first). Empty forgets every folder. */
    suspend fun setRememberedTreeUris(uris: List<String>) {
        context.dataStore.edit { prefs ->
            prefs.remove(lastTreeUriKey)
            if (uris.isEmpty()) prefs.remove(rememberedTreesKey)
            else prefs[rememberedTreesKey] = RememberedTrees.encode(uris)
        }
    }

    private fun Preferences.toScanSettings(): ScanSettings {
        val d = ScanSettings()
        return ScanSettings(
            recursive = this[recursiveKey] ?: d.recursive,
            includeHidden = this[includeHiddenKey] ?: d.includeHidden,
            // An unparseable stored name falls back to the default rather than throwing,
            // the same treatment themeMode gets. By the time this runs the migration has
            // already settled what an upgrading install should hold.
            sensitivity = runCatching { FindingSensitivity.valueOf(this[sensitivityKey]!!) }
                .getOrDefault(d.sensitivity),
            rememberLastFolder = this[rememberFolderKey] ?: d.rememberLastFolder,
            saveScanHistory = this[saveHistoryKey] ?: d.saveScanHistory,
            deepScanEnabled = this[deepScanKey] ?: d.deepScanEnabled,
            reminderEnabled = this[reminderEnabledKey] ?: d.reminderEnabled,
            reminderIntervalDays = this[reminderIntervalKey] ?: d.reminderIntervalDays,
            aiSecondOpinionEnabled = this[aiSecondOpinionKey] ?: d.aiSecondOpinionEnabled,
            clipboardClearSeconds = this[clipboardClearKey] ?: d.clipboardClearSeconds,
            photoScanLimit = this[photoScanLimitKey] ?: d.photoScanLimit,
            disabledChecks = this[disabledChecksKey] ?: d.disabledChecks,
        )
    }
}

/** The remembered-folder list's storage format and its one rule. Pure, so it is unit-tested. */
internal object RememberedTrees {
    fun encode(uris: List<String>): String = uris.joinToString("\n")
    fun decode(raw: String): List<String> = raw.split('\n').filter { it.isNotBlank() }

    /**
     * [uri] added as the most recent folder. A folder picked again moves to the end rather than
     * appearing twice — it is still one folder, and it is now the most recent one.
     */
    fun adding(list: List<String>, uri: String): List<String> = list.filterNot { it == uri } + uri

    /**
     * The standing grants a launch should release: every persisted grant when remembering is
     * off (the app then holds no standing access at all), otherwise every grant that is not
     * for a remembered folder — which reaps grants a removed folder or a crash left behind.
     */
    fun grantsToRelease(persisted: List<String>, remembered: List<String>, rememberOn: Boolean) =
        if (!rememberOn) persisted else persisted.filterNot { it in remembered }
}
