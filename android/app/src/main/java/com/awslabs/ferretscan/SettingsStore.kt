// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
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

// One process-wide DataStore for lightweight app preferences.
private val Context.dataStore by preferencesDataStore(name = "ferret_scan_prefs")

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
    private val hideLowKey = booleanPreferencesKey("scan_hide_low_confidence")
    private val rememberFolderKey = booleanPreferencesKey("scan_remember_last_folder")
    private val saveHistoryKey = booleanPreferencesKey("scan_save_history")
    private val deepScanKey = booleanPreferencesKey("scan_deep_scan_enabled")
    private val aiSecondOpinionKey = booleanPreferencesKey("ai_second_opinion_enabled")
    private val reminderEnabledKey = booleanPreferencesKey("scan_reminder_enabled")
    private val reminderIntervalKey = intPreferencesKey("scan_reminder_interval_days")
    private val clipboardClearKey = intPreferencesKey("clipboard_clear_seconds")
    private val disabledChecksKey = stringSetPreferencesKey("scan_disabled_checks")
    private val lastTreeUriKey = stringPreferencesKey("last_tree_uri")
    // The reminder's anchor: epoch millis of the most recent COMPLETED content scan,
    // bumped on every scan regardless of findings or the save-history opt-out (the
    // Android analog of iOS's separate `lastScanDate` UserDefault). Kept out of
    // ScanSettings because it's app-written telemetry, not a user-facing toggle, and
    // must stay independent of saveScanHistory. Null until the first scan completes.
    private val lastScanMillisKey = longPreferencesKey("last_scan_millis")

    /** The persisted theme mode, defaulting to SYSTEM. */
    val themeMode: Flow<ThemeMode> = context.dataStore.data.map { prefs ->
        runCatching { ThemeMode.valueOf(prefs[themeKey] ?: ThemeMode.SYSTEM.name) }
            .getOrDefault(ThemeMode.SYSTEM)
    }

    /** The persisted scan settings, defaulting to [ScanSettings]. */
    val scanSettings: Flow<ScanSettings> = context.dataStore.data.map { it.toScanSettings() }

    /** The last SAF tree URI (as a string), or null if none has been picked. */
    val lastTreeUri: Flow<String?> = context.dataStore.data.map { it[lastTreeUriKey] }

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
            prefs[hideLowKey] = settings.hideLowConfidence
            prefs[rememberFolderKey] = settings.rememberLastFolder
            prefs[saveHistoryKey] = settings.saveScanHistory
            prefs[deepScanKey] = settings.deepScanEnabled
            prefs[reminderEnabledKey] = settings.reminderEnabled
            prefs[reminderIntervalKey] = settings.reminderIntervalDays
            prefs[aiSecondOpinionKey] = settings.aiSecondOpinionEnabled
            prefs[clipboardClearKey] = settings.clipboardClearSeconds
            prefs[disabledChecksKey] = settings.disabledChecks
        }
    }

    suspend fun setLastTreeUri(uri: String?) {
        context.dataStore.edit { prefs ->
            if (uri == null) prefs.remove(lastTreeUriKey) else prefs[lastTreeUriKey] = uri
        }
    }

    private fun Preferences.toScanSettings(): ScanSettings {
        val d = ScanSettings()
        return ScanSettings(
            recursive = this[recursiveKey] ?: d.recursive,
            includeHidden = this[includeHiddenKey] ?: d.includeHidden,
            hideLowConfidence = this[hideLowKey] ?: d.hideLowConfidence,
            rememberLastFolder = this[rememberFolderKey] ?: d.rememberLastFolder,
            saveScanHistory = this[saveHistoryKey] ?: d.saveScanHistory,
            deepScanEnabled = this[deepScanKey] ?: d.deepScanEnabled,
            reminderEnabled = this[reminderEnabledKey] ?: d.reminderEnabled,
            reminderIntervalDays = this[reminderIntervalKey] ?: d.reminderIntervalDays,
            aiSecondOpinionEnabled = this[aiSecondOpinionKey] ?: d.aiSecondOpinionEnabled,
            clipboardClearSeconds = this[clipboardClearKey] ?: d.clipboardClearSeconds,
            disabledChecks = this[disabledChecksKey] ?: d.disabledChecks,
        )
    }
}
