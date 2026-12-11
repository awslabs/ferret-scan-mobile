// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.*
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * DEPRECATED PATTERN — kept only as an alias while call sites migrate. Material
 * requires visible pressed/focus indication on interactive components (design
 * guide §3): rows that navigate or act use plain [clickable] (default ripple +
 * focus ring for keyboard/switch-access users). Do not add new uses.
 */
fun Modifier.clickableNoRipple(onClick: () -> Unit): Modifier = clickable(onClick = onClick)

/** Full-screen Settings: appearance, scan options, and detector selection. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    settings: ScanSettings,
    availableChecks: List<String>,
    themeMode: ThemeMode,
    // Whether the OS supports All-files access (API 30+) and whether it's currently
    // granted, so the Deep-scan row can show the true state and guide the user.
    deepScanSupported: Boolean,
    deepScanGranted: Boolean,
    // Open the system All-files-access screen for this app (the only place the user
    // can grant MANAGE_EXTERNAL_STORAGE). Owned by the Activity.
    onRequestDeepScanAccess: () -> Unit,
    // Whether the app may post notifications (Android 13+ runtime grant), and a
    // request for it — so the reminder row can honestly show that an enabled
    // reminder still needs permission to actually fire. Owned by the Activity.
    notificationsAllowed: Boolean,
    onRequestNotificationPermission: () -> Unit,
    // On-device AI second opinion: the device capability (why it is / isn't
    // available) so the row can be honest, and a request to set up the model when
    // it's downloadable (a one-time, OS-performed, user-initiated provisioning).
    aiCapability: AICapability,
    onSetUpAi: () -> Unit,
    // Live photo-library access, plus the two ways to change it. Passed in as STATE rather than
    // read here, for the same reason deepScanGranted is: the grant is changed in the system
    // Settings app, so nothing in this composition's snapshot changes when the user comes back
    // and a direct call would never be re-evaluated.
    photoAccess: PhotoAccess,
    onRequestPhotoAccess: () -> Unit,
    onManagePhotoAccess: () -> Unit,
    // The folders Scan My Device covers, with a way to add one and to stop remembering one.
    rememberedFolders: List<RememberedFolder> = emptyList(),
    onAddFolder: () -> Unit = {},
    onForgetFolder: (RememberedFolder) -> Unit = {},
    onThemeModeChange: (ThemeMode) -> Unit,
    palette: AppPalette = AppPalette.DEFAULT,
    onPaletteChange: (AppPalette) -> Unit = {},
    onChange: (ScanSettings) -> Unit,
    onShare: () -> Unit,
    onBack: () -> Unit,
) {
    // A tapped About row (Terms/Privacy/Licenses) swaps the settings list for a
    // full-screen legal page in place, keeping Settings self-contained (no extra
    // NavHost destinations). Saveable so it survives rotation; its own back returns
    // to the list, not out of Settings.
    var aboutPage by rememberSaveable { mutableStateOf<AboutPage?>(null) }
    aboutPage?.let { page ->
        AboutPageScreen(page, onBack = { aboutPage = null })
        return
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Settings") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize()) {
            item { SectionHeader("Appearance") }
            item {
                ThemeModeSelector(
                    themeMode, onThemeModeChange,
                    Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                )
            }
            item { PalettePicker(palette, themeMode, onPaletteChange) }

            item { SectionHeader("Scan options") }
            item {
                ToggleRow("Include subfolders", Icons.Default.SubdirectoryArrowRight, settings.recursive,
                    subtitle = "Scan files in nested folders too") {
                    onChange(settings.copy(recursive = it))
                }
            }
            item {
                ToggleRow("Include hidden files", Icons.Default.VisibilityOff, settings.includeHidden,
                    subtitle = "Include dot-files (e.g. .env)") {
                    onChange(settings.copy(includeHidden = it))
                }
            }
            item {
                // Three choices, not a toggle: "hide low-confidence findings" could only
                // express two of the three useful answers, and the one most people want —
                // high risk only — was not among them. Stays where that toggle was, and
                // keeps iOS's "Report" label (SettingsView.swift:87-98).
                SensitivitySelector(settings.sensitivity) {
                    onChange(settings.copy(sensitivity = it))
                }
            }
            item {
                PhotoAccessRow(
                    access = photoAccess,
                    onManage = onManagePhotoAccess,
                    onRequest = onRequestPhotoAccess,
                )
            }
            item {
                PhotoLimitSelector(settings.photoScanLimit) {
                    onChange(settings.copy(photoScanLimit = it))
                }
            }
            item {
                // The single most privacy-sensitive setting — explain its consequence
                // so the user can give informed consent (design guide §5; audit E2).
                ToggleRow("Remember folders", Icons.Default.History, settings.rememberLastFolder,
                    subtitle = "Keeps read access to every folder you pick, so Scan My Device " +
                        "covers them without asking again. When off, access ends when you " +
                        "close the app and nothing is remembered.") {
                    onChange(settings.copy(rememberLastFolder = it))
                }
            }
            if (settings.rememberLastFolder) {
                // Every folder the app can read is listed with its own remove control: standing
                // access the user cannot see is access they cannot withdraw.
                items(rememberedFolders, key = { it.uri }) { folder ->
                    RememberedFolderRow(folder, onRemove = { onForgetFolder(folder) })
                }
                item {
                    TextButton(
                        onClick = onAddFolder,
                        modifier = Modifier.padding(start = 44.dp).heightIn(min = 48.dp),
                    ) {
                        Icon(Icons.Default.CreateNewFolder, contentDescription = null)
                        Spacer(Modifier.width(8.dp))
                        Text(if (rememberedFolders.isEmpty()) "Add a folder" else "Add another folder")
                    }
                }
            }
            item {
                // Disclose + control the persistent Insights history (audit E3).
                ToggleRow("Save scan history", Icons.AutoMirrored.Filled.TrendingUp, settings.saveScanHistory,
                    subtitle = "Keeps a masked, on-device record of past scans for " +
                        "Insights trends. Never includes file contents.") {
                    onChange(settings.copy(saveScanHistory = it))
                }
            }
            // Deep scan (All-files access) — only offered where the OS has the concept.
            if (deepScanSupported) {
                item {
                    DeepScanRow(
                        optedIn = settings.deepScanEnabled,
                        granted = deepScanGranted,
                        onOptInChange = { on ->
                            onChange(settings.copy(deepScanEnabled = on))
                            // Turning it ON with no grant yet: take the user to the
                            // system screen to grant it (the toggle reflects intent;
                            // the OS grant is what actually unlocks whole-folder scans).
                            if (on && !deepScanGranted) onRequestDeepScanAccess()
                        },
                        onManageAccess = onRequestDeepScanAccess,
                    )
                }
            }

            item { SectionHeader("Analysis") }
            item {
                AiSecondOpinionRow(
                    enabled = settings.aiSecondOpinionEnabled,
                    capability = aiCapability,
                    onEnabledChange = { onChange(settings.copy(aiSecondOpinionEnabled = it)) },
                    onSetUp = onSetUpAi,
                )
            }

            item { SectionHeader("Notifications") }
            item {
                ReminderRow(
                    enabled = settings.reminderEnabled,
                    intervalDays = settings.reminderIntervalDays,
                    notificationsAllowed = notificationsAllowed,
                    onEnabledChange = { on ->
                        onChange(settings.copy(reminderEnabled = on))
                        // Turning it on without the runtime grant: ask for it now, so
                        // an "on" reminder can actually fire (the toggle is intent).
                        if (on && !notificationsAllowed) onRequestNotificationPermission()
                    },
                    onIntervalChange = { onChange(settings.copy(reminderIntervalDays = it)) },
                    onRequestPermission = onRequestNotificationPermission,
                )
            }

            item { SectionHeader("Privacy & security") }
            item { PrivacyRow(Icons.Default.CloudOff, "On-device only",
                "Scanning runs entirely on your phone. No file contents, paths, or " +
                    "findings are ever sent over the network.") }
            item {
                // Anonymous usage statistics disclosure (iOS SettingsView parity). Not a
                // toggle: the app's telemetry is "anonymous, always on" (an
                // opt-out is a possible future option). It states honestly whether this
                // BUILD has telemetry active at all — most builds do not, because the
                // App ID is empty unless injected at release-build time — and exactly
                // what can and cannot be sent. Placed right after "On-device only" so
                // the one network exception is disclosed beside the broad claim rather
                // than buried further down.
                PrivacyRow(
                    Icons.Default.BarChart,
                    "Anonymous usage statistics",
                    (if (Telemetry.isActive) "Active. " else "Not active in this build. ") +
                        "Counts feature use and errors — event names and coarse count " +
                        "ranges only. Never file names, folder paths, photo content, or " +
                        "anything a scan finds. No IP addresses are stored and no " +
                        "cross-app tracking (TelemetryDeck).",
                )
            }
            item { PrivacyRow(Icons.Default.AutoDelete, "Nothing is kept",
                "Each file is copied, scanned, and deleted one at a time. Revealed " +
                    "values are re-masked the moment you leave a file.") }
            item { PrivacyRow(Icons.Default.Screenshot, "Screenshots blocked",
                "Screenshots and screen recording are blocked in this app so scan " +
                    "results and revealed values can't leak.") }
            item {
                ClipboardClearRow(settings.clipboardClearSeconds) {
                    onChange(settings.copy(clipboardClearSeconds = it))
                }
            }

            if (availableChecks.isNotEmpty()) {
                val enabledCount = availableChecks.count { settings.isEnabled(it) }
                item {
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("Detectors — $enabledCount of ${availableChecks.size} enabled",
                            style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                        TextButton(onClick = { onChange(settings.copy(disabledChecks = emptySet())) }) {
                            Text("Enable all")
                        }
                        TextButton(onClick = { onChange(settings.copy(disabledChecks = availableChecks.toSet())) }) {
                            Text("Disable all")
                        }
                    }
                }
                item {
                    // Explain the benefit of curating detectors (iOS Detectors section
                    // footer) so the toggles aren't a bare list with no rationale.
                    Text(
                        "Choose what Ferret Scan looks for. Turning off detectors you " +
                            "don't need makes scans faster and quieter.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 16.dp).padding(bottom = 4.dp),
                    )
                }
                items(availableChecks, key = { it }) { check ->
                    ToggleRow(
                        ValidatorLabels.plural(check),
                        // A distinct glyph per detector (iOS gives each a unique SF
                        // Symbol) so the list reads at a glance rather than a wall of
                        // identical shields. iconFor falls back to a shield for unknowns.
                        iconFor(check),
                        settings.isEnabled(check),
                        subtitle = ValidatorLabels.description(check),
                    ) {
                        onChange(settings.setEnabled(check, it))
                    }
                }
            }

            // About / More footer (iOS AboutView parity): legal pages, version, share,
            // and a brand footnote. The legal pages are on-device static text.
            item { SectionHeader("About") }
            item {
                NavRow("Terms & Conditions", Icons.Default.Description) { aboutPage = AboutPage.TERMS }
            }
            item {
                NavRow("Privacy Policy", Icons.Default.Lock) { aboutPage = AboutPage.PRIVACY }
            }
            item {
                NavRow("Licenses", Icons.AutoMirrored.Filled.ListAlt) { aboutPage = AboutPage.LICENSES }
            }
            item {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Default.Info, contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary)
                    Spacer(Modifier.width(12.dp))
                    Text("Version", Modifier.weight(1f))
                    Text(AboutContent.versionString, style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            item {
                // Which pinned ferret-scan engine this build was compiled against.
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Default.Bolt, contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary)
                    Spacer(Modifier.width(12.dp))
                    Text("Engine", Modifier.weight(1f))
                    Text(AboutContent.engineVersionString, style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }

            item { SectionHeader("More") }
            item {
                NavRow("Share the app", Icons.Default.Share, onClick = onShare)
            }
            item {
                Text(
                    "Made with 💜 in Philadelphia — on-device, private by design.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth().padding(vertical = 20.dp),
                )
            }
            item { Spacer(Modifier.height(24.dp)) }
        }
    }
}

/**
 * The Deep-scan (All-files access) opt-in. Two states matter and must be honest:
 *
 *  - [optedIn] is the user's stated intent (persisted). [granted] is whether Android
 *    has actually granted `MANAGE_EXTERNAL_STORAGE`. They can disagree: the user can
 *    toggle on but decline the system prompt, or revoke access later in Settings.
 *  - When opted in but NOT granted, we say so plainly and offer a direct link to the
 *    system screen — never pretend whole-folder scanning is active when it isn't (a
 *    security tool must not overstate its coverage).
 *
 * The copy states the trade-off up front (this is the app's one broad permission)
 * so the opt-in is informed, and reassures that files are only ever read.
 */
@Composable
private fun DeepScanRow(
    optedIn: Boolean,
    granted: Boolean,
    onOptInChange: (Boolean) -> Unit,
    onManageAccess: () -> Unit,
) {
    val active = optedIn && granted
    val subtitle = when {
        active -> "On — Quick Scan reads whole folders (e.g. all of Downloads). " +
            "Files are only ever read, never changed."
        optedIn && !granted -> "Permission not granted yet. Tap “Grant access” to " +
            "let Ferret Scan read whole folders."
        else -> "Let Quick Scan read whole public folders like all of Downloads. Uses " +
            "Android’s All-files access — files are only read, never changed."
    }
    Column {
        ToggleRow("Deep scan (all files)", Icons.Default.FolderSpecial, optedIn,
            subtitle = subtitle, onCheckedChange = onOptInChange)
        // When intent is on but the OS grant is missing, surface the fix inline.
        if (optedIn && !granted) {
            TextButton(
                onClick = onManageAccess,
                modifier = Modifier.padding(start = 52.dp, bottom = 8.dp),
            ) {
                Icon(Icons.AutoMirrored.Filled.OpenInNew, contentDescription = null,
                    modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text("Grant access")
            }
        }
    }
}

/**
 * The on-device AI second-opinion control (SPEC §2.13). The feature is advisory and
 * raise-only, and available only where the device has on-device AI (Gemini Nano via
 * AICore — a small minority of devices). The toggle reflects the user's intent; a
 * status line is honest about whether it can actually run here, and when the model
 * is downloadable it offers a one-time, user-initiated setup (the ONLY network
 * event, performed by the OS — the app itself sends nothing and has no INTERNET
 * permission). Inference is always on-device.
 */
@Composable
private fun AiSecondOpinionRow(
    enabled: Boolean,
    capability: AICapability,
    onEnabledChange: (Boolean) -> Unit,
    onSetUp: () -> Unit,
) {
    Column {
        ToggleRow(
            "On-device AI second opinion", Icons.Default.AutoAwesome, enabled,
            subtitle = "Ask an on-device model to double-check a revealed finding. " +
                "Advisory only — it can raise a risk level, never hide one. On-device; " +
                "nothing is sent anywhere.",
            onCheckedChange = onEnabledChange,
        )
        if (enabled) {
            // Honest status: even enabled, it only runs where the device supports it.
            val statusColor = if (capability.isAvailable) MaterialTheme.colorScheme.primary
                else MaterialTheme.colorScheme.onSurfaceVariant
            Text(
                capability.explanation,
                style = MaterialTheme.typography.bodySmall,
                color = statusColor,
                modifier = Modifier.padding(start = 52.dp, end = 16.dp, bottom = 8.dp),
            )
            // Model present-but-not-downloaded → offer the one-time OS provisioning.
            if (capability == AICapability.MODEL_NOT_READY) {
                TextButton(
                    onClick = onSetUp,
                    modifier = Modifier.padding(start = 52.dp, bottom = 8.dp),
                ) {
                    Icon(Icons.Default.Download, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("Set up on-device AI (one-time)")
                }
            }
        }
    }
}

/**
 * The scan-reminder control (iOS SettingsView "Notifications" parity): a toggle, an
 * interval picker (7/14/30 days) shown only when on, and an inline "Allow
 * notifications" affordance when the reminder is on but the runtime grant is
 * missing — so an enabled reminder that can't actually fire is never silent.
 */
@Composable
private fun ReminderRow(
    enabled: Boolean,
    intervalDays: Int,
    notificationsAllowed: Boolean,
    onEnabledChange: (Boolean) -> Unit,
    onIntervalChange: (Int) -> Unit,
    onRequestPermission: () -> Unit,
) {
    Column {
        ToggleRow(
            "Scan reminder", Icons.Default.NotificationsActive, enabled,
            subtitle = "Get a reminder when you haven’t scanned in a while. " +
                "On-device only — the reminder never names a file or finding.",
            onCheckedChange = onEnabledChange,
        )
        if (enabled) {
            // Missing runtime grant → the reminder can't post; offer the fix inline.
            if (!notificationsAllowed) {
                TextButton(
                    onClick = onRequestPermission,
                    modifier = Modifier.padding(start = 52.dp, bottom = 8.dp),
                ) {
                    Icon(Icons.AutoMirrored.Filled.OpenInNew, contentDescription = null,
                        modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("Allow notifications")
                }
            }
            ReminderIntervalRow(intervalDays, onIntervalChange)
        }
    }
}

/** The "Remind after" interval picker (7/14/30 days), mirroring ClipboardClearRow. */
@Composable
private fun ReminderIntervalRow(intervalDays: Int, onChange: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    fun label(days: Int) = pluralize(days, "day")
    Box {
        Row(
            Modifier.fillMaxWidth().clickableNoRipple { open = true }
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Default.CalendarMonth, contentDescription = null,
                tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(12.dp))
            Text("Remind after", Modifier.weight(1f))
            Text(label(intervalDays), style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.primary)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            ScanReminder.INTERVAL_OPTIONS.forEach { days ->
                DropdownMenuItem(
                    text = { Text(label(days)) },
                    onClick = { onChange(days); open = false },
                    trailingIcon = {
                        if (days == intervalDays) Icon(Icons.Default.Check, contentDescription = null)
                    },
                )
            }
        }
    }
}

@Composable
private fun SectionHeader(text: String) {
    Text(text, style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
}

/**
 * "Clear clipboard after" control: copied finding values (raw only after Reveal)
 * are auto-cleared from the clipboard after the chosen interval so a copied secret
 * doesn't linger (design guide §5). "Never" keeps the classic behavior. Mirrors the
 * iOS Settings → Privacy control; the seconds value is applied by [SecureClipboard].
 */
@Composable
private fun ClipboardClearRow(seconds: Int, onChange: (Int) -> Unit) {
    // (label, seconds). 0 == Never.
    val options = listOf("Never" to 0, "30 seconds" to 30, "1 minute" to 60, "2 minutes" to 120)
    val current = options.firstOrNull { it.second == seconds }?.first ?: "1 minute"
    var open by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier.fillMaxWidth().clickableNoRipple { open = true }
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Default.ContentPasteOff, contentDescription = null,
                tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text("Clear clipboard after")
                // State-aware footer (iOS parity): "Never" leaves values on the
                // clipboard, so don't claim they're auto-cleared — that would be
                // actively misleading for the one setting where it isn't true.
                Text(
                    if (seconds == 0)
                        "Copied values stay on the clipboard until you copy something else."
                    else
                        "When you copy a finding's value, it's automatically cleared from " +
                            "the clipboard after this time.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Text(current, style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.primary)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            options.forEach { (label, secs) ->
                DropdownMenuItem(
                    text = { Text(label) },
                    onClick = { onChange(secs); open = false },
                    trailingIcon = { if (secs == seconds) Icon(Icons.Default.Check, contentDescription = null) },
                )
            }
        }
    }
}

/**
 * A tappable About/More row: leading icon, label, trailing chevron (the drill-in
 * affordance). Used for the legal pages and Share. Plain [clickable] gives the
 * ripple + focus ring keyboard/switch-access users need (design guide §3).
 */
@Composable
private fun NavRow(
    label: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    onClick: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(12.dp))
        Text(label, Modifier.weight(1f))
        Icon(
            Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f),
        )
    }
}

/** A non-interactive informational row for the Privacy & security section. */
@Composable
private fun PrivacyRow(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    body: String,
) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(12.dp))
        Column {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            Text(body, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/**
 * The sensitivity level: which confidence bands a scan reports.
 *
 * Three `selectable` rows in a `selectableGroup`, not a segmented row — the same choice
 * iOS's Picker makes, for a reason that matters more here than layout: each level's
 * consequence needs a sentence, and the caveat naming the bands a clean result will NOT
 * have looked at has to be readable BEFORE the choice, not discovered afterwards. Follows
 * [ToggleRow]'s accessibility shape: the row is the one semantic control (label + role +
 * selected state as a single TalkBack node) and the trailing RadioButton renders state only.
 */
@Composable
private fun SensitivitySelector(
    selected: FindingSensitivity,
    onChange: (FindingSensitivity) -> Unit,
) {
    Column(Modifier.selectableGroup()) {
        Row(
            Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Default.FilterAlt, contentDescription = null,
                tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(12.dp))
            Text("Report", style = MaterialTheme.typography.titleSmall)
        }
        FindingSensitivity.entries.forEach { level ->
            Row(
                Modifier
                    .fillMaxWidth()
                    .selectable(
                        selected = level == selected,
                        role = Role.RadioButton,
                        onClick = { onChange(level) },
                    )
                    .padding(start = 52.dp, end = 16.dp, top = 8.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f)) {
                    Text(level.title)
                    Text(
                        level.blurb,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                RadioButton(selected = level == selected, onClick = null)
            }
        }
        // What a clean result at this level will NOT have looked at. Null at EVERYTHING,
        // where a zero-findings scan really does mean nothing was found.
        selected.cleanCaveat?.let {
            Text(
                it,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(start = 52.dp, end = 16.dp, bottom = 8.dp),
            )
        }
    }
}

/**
 * Photo-library access: what the app currently has, and the one action that changes it.
 *
 * Three states, not a switch, because Android's answer is genuinely three-valued on 14+ and
 * collapsing "selected photos" into either neighbour misreports coverage — see [PhotoAccess].
 *
 * [PhotoAccess.NONE] offers the in-app request (the system dialog can still be shown); anything
 * else offers a deep link to the OS page, because once a decision is recorded Android will not
 * show that dialog again and an in-app button would silently do nothing.
 */
@Composable
private fun PhotoAccessRow(
    access: PhotoAccess,
    onManage: () -> Unit,
    onRequest: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Default.PhotoLibrary, contentDescription = null,
            tint = MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text("Photo access")
            Text(
                when (access) {
                    PhotoAccess.FULL -> "All photos — a device scan can check your library."
                    // Named as a subset, not as a lesser version of full: a scan under this
                    // grant sees ONLY these photos and must say so rather than describing
                    // "your photos".
                    PhotoAccess.SELECTED ->
                        "Only the photos you selected. Scans cover those, not your whole library."
                    PhotoAccess.NONE ->
                        "Not allowed. You can still pick photos by hand for each scan."
                },
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        TextButton(onClick = if (access == PhotoAccess.NONE) onRequest else onManage) {
            Text(if (access == PhotoAccess.NONE) "Allow" else "Change")
        }
    }
}

/** One remembered folder in Settings, with a control to stop remembering it. */
@Composable
private fun RememberedFolderRow(folder: RememberedFolder, onRemove: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(start = 52.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Default.Folder, contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(12.dp))
        Text(folder.label, Modifier.weight(1f), maxLines = 1,
            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        IconButton(onClick = onRemove) {
            Icon(Icons.Default.Close, contentDescription = "Stop remembering ${folder.label}")
        }
    }
}

/** How many of the most recent photos a device scan reads. */
@Composable
private fun PhotoLimitSelector(limit: Int, onChange: (Int) -> Unit) {
    // 0 means every photo, kept last and labelled with its cost. A full-library OCR pass is tens
    // of minutes on a real phone, and scans here run in the foreground — so "All" is a choice the
    // user should make deliberately, not a default they drift into.
    val options = listOf(100 to "100 most recent", 200 to "200 most recent",
        500 to "500 most recent", 0 to "All photos")
    Column(Modifier.selectableGroup()) {
        Row(
            Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Default.PhotoCamera, contentDescription = null,
                tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(12.dp))
            Text("Photos to scan", style = MaterialTheme.typography.titleSmall)
        }
        options.forEach { (value, label) ->
            Row(
                Modifier
                    .fillMaxWidth()
                    .selectable(
                        selected = value == limit,
                        role = Role.RadioButton,
                        onClick = { onChange(value) },
                    )
                    .padding(start = 52.dp, end = 16.dp, top = 8.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f)) {
                    Text(label)
                    if (value == 0) {
                        Text(
                            "Can take a long time — keep the app open.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                RadioButton(selected = value == limit, onClick = null)
            }
        }
    }
}

@Composable
private fun ToggleRow(
    label: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    checked: Boolean,
    subtitle: String = "",
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            // ONE semantic control per setting: the row is the toggleable (label +
            // role + on/off state merge into a single TalkBack node); the Switch
            // below renders state only (onCheckedChange = null). Design guide §4.
            .toggleable(
                value = checked,
                role = Role.Switch,
                onValueChange = onCheckedChange,
            )
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(label)
            if (subtitle.isNotEmpty()) {
                Text(
                    subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        Switch(checked = checked, onCheckedChange = null)
    }
}

/**
 * Full-screen list of files the engine could not scan, grouped by the reason they
 * were skipped so the user understands *why* each was left out. Mirrors the iOS
 * SkippedFilesView: an intro footnote, then a section per reason (reasons sorted
 * alphabetically, files name-sorted within each), each header "<reason> · <count>".
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SkippedFilesScreen(skipped: List<SkippedFile>, onBack: () -> Unit) {
    // Group by reason once per input change; the engine supplies the reason text.
    val groups = remember(skipped) {
        skipped
            .groupBy { it.reason }
            .toSortedMap()
            .map { (reason, files) ->
                reason to files.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })
            }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Skipped files (${skipped.size})") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        if (skipped.isEmpty()) {
            Box(Modifier.padding(padding).fillMaxSize(), Alignment.Center) {
                Column(
                    Modifier.padding(32.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Icon(Icons.Default.CheckCircle, contentDescription = null,
                        tint = BrandSuccess, modifier = Modifier.size(48.dp))
                    Spacer(Modifier.height(12.dp))
                    Text("Nothing was skipped", style = MaterialTheme.typography.titleMedium)
                    Spacer(Modifier.height(8.dp))
                    Text(
                        "Every file in this folder is a type Ferret Scan can scan.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            return@Scaffold
        }

        LazyColumn(Modifier.padding(padding).fillMaxSize()) {
            item {
                Text(
                    "These files were left out of the scan. Most are file types that don't " +
                        "contain scannable text, or files that are too large.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(16.dp),
                )
            }
            groups.forEach { (reason, files) ->
                item(key = "header:$reason") {
                    ReasonHeader("$reason · ${files.size}")
                }
                items(files, key = { it.id }) { s ->
                    ListItem(
                        headlineContent = { Text(s.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                        supportingContent = { Text(s.sizeHuman, style = MaterialTheme.typography.bodySmall) },
                        leadingContent = { Icon(Icons.AutoMirrored.Filled.InsertDriveFile, contentDescription = null) },
                    )
                    HorizontalDivider()
                }
            }
        }
    }
}

/** A sticky-looking section header used by the grouped Skipped-files list. */
@Composable
private fun ReasonHeader(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 8.dp),
    )
}

/**
 * The "All Results" page: a browser over the whole scan with two view modes —
 * **Findings** (individual findings, grouped/sorted/searchable via
 * [FindingsOrganizer]) and **Files** (one row per file, filtered by health:
 * clean-only / hide-clean / high-risk / with-findings). A segmented control toggles
 * modes; [initialFilter] lets a Dashboard deep-link open straight into a specific
 * mode + narrowing (e.g. only Mastercard findings, or only clean files). Filter
 * chips show the active narrowing and can clear it. Tapping any row drills into the
 * file's detail screen.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AllFindingsScreen(
    state: ScanUiState,
    // Needed for the export's scope disclosure: this screen exports the full result set,
    // and a report has to state what it covered.
    coverage: CoverageInfo,
    initialFilter: ResultsFilter = ResultsFilter.none,
    // (filePath, focusFindingId?) — a finding row supplies its id so the detail
    // screen lands on that exact finding; a file row supplies null (open at top).
    onOpen: (String, String?) -> Unit,
    onExportMessage: (String) -> Unit,
    onBack: () -> Unit,
) {
    // The active filter is seeded from the deep-link (route arguments) and then
    // user-editable. Saveable so chip edits survive rotation, process death, and a
    // pushed file-detail screen; a different deep-link is a different back-stack
    // entry, so it naturally starts fresh from its own initialFilter.
    var filter by rememberSaveable(initialFilter, stateSaver = ResultsFilter.Saver) {
        mutableStateOf(initialFilter)
    }
    var group by rememberSaveable { mutableStateOf(FindingGroup.CONFIDENCE) }
    var sort by rememberSaveable { mutableStateOf(FindingSort.CONFIDENCE_DESC) }
    var search by rememberSaveable { mutableStateOf("") }

    val flat = remember(state.documents, state.visibleFindingsByPath) {
        FindingsOrganizer.flatten(state.documents, state.visibleFindingsByPath)
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("All Results") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    // Export the whole scan (masked-only), regardless of the active
                    // filter/mode — the report always covers the full result set, like
                    // the iOS overflow "Export Report".
                    if (flat.isNotEmpty()) {
                        ExportAction(
                            dataProvider = { exportDataFrom(state, coverage) },
                            onMessage = onExportMessage,
                        )
                    }
                    if (flat.isNotEmpty() && filter.mode == ResultsMode.FINDINGS) {
                        FindingsOrganizeMenu(group, sort, onGroup = { group = it }, onSort = { sort = it })
                    }
                },
            )
        },
    ) { padding ->
        if (flat.isEmpty() && state.documents.isEmpty()) {
            // Distinguish "scanned and clean" from "no session at all" (e.g. this
            // route restored after process death with no folder loaded): a security
            // app must never assert a clean result it didn't produce.
            AllFindingsEmpty(Modifier.padding(padding), hasSession = state.hasFolder)
            return@Scaffold
        }

        Column(Modifier.padding(padding).fillMaxSize()) {
            // Mode toggle.
            SingleChoiceSegmentedButtonRow(
                Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp)
            ) {
                ResultsMode.entries.forEachIndexed { i, mode ->
                    SegmentedButton(
                        selected = filter.mode == mode,
                        onClick = { filter = filter.copy(mode = mode) },
                        shape = SegmentedButtonDefaults.itemShape(i, ResultsMode.entries.size),
                    ) { Text(mode.label) }
                }
            }

            FindingsSearchField(search) { search = it }
            FilterChips(filter, onChange = { filter = it })

            when (filter.mode) {
                ResultsMode.FINDINGS ->
                    FindingsView(flat, filter, group, sort, search, state.sensitivity, onOpen)
                ResultsMode.FILES -> FilesView(state, filter, search, onOpen)
            }
        }
    }
}

/** Findings view: narrowed flat findings, then grouped/sorted/searched + sectioned. */
@Composable
private fun ColumnScope.FindingsView(
    flat: List<FlatFinding>,
    filter: ResultsFilter,
    group: FindingGroup,
    sort: FindingSort,
    search: String,
    // Only for the empty state's level caveat — this screen has no coverage footnote.
    sensitivity: FindingSensitivity,
    onOpen: (String, String?) -> Unit,
) {
    val narrowed = remember(flat, filter) { ResultsFilterer.filterFindings(flat, filter) }
    val sections = remember(narrowed, group, sort, search) {
        FindingsOrganizer.organize(narrowed, group, sort, search)
    }
    Text(
        pluralize(narrowed.size, "finding"),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
    )
    if (sections.isEmpty()) {
        // Distinguish "search found nothing" from "this filter is empty".
        AllResultsEmpty(
            when {
                search.isNotBlank() -> "No findings match “$search”."
                filter.isNarrowed -> "No findings match this filter."
                else -> "No findings."
            },
            // Only when the emptiness is the LEVEL's doing. A search or filter that
            // matched nothing is explained by the search or filter, and adding the level
            // caveat there would blame the wrong thing.
            caveat = if (search.isBlank() && !filter.isNarrowed) sensitivity.cleanCaveat else null,
        )
    } else {
        LazyColumn(Modifier.fillMaxSize()) {
            sections.forEach { section ->
                item(key = "section:${section.id}") { FindingSectionHeader(section) }
                items(section.findings, key = { it.id }) { item ->
                    // Carry the finding's id so the detail screen focuses this exact
                    // finding (scroll + expand), not the top of the file.
                    FlatFindingRow(item, showFile = group != FindingGroup.FILE) {
                        onOpen(item.filePath, item.finding.id)
                    }
                    HorizontalDivider()
                }
            }
        }
    }
}

/** Files view: one row per file, health-filtered + searched, worst-first. */
@Composable
private fun ColumnScope.FilesView(
    state: ScanUiState,
    filter: ResultsFilter,
    search: String,
    onOpen: (String, String?) -> Unit,
) {
    val rows = remember(state.documents, state.visibleFindingsByPath, filter, search) {
        ResultsFilterer.fileRows(state.documents, state.visibleFindingsByPath, filter)
            .filter { ResultsFilterer.matchesSearch(it, search) }
    }
    Text(
        pluralize(rows.size, "file"),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
    )
    if (rows.isEmpty()) {
        AllResultsEmpty(
            when {
                search.isNotBlank() -> "No files match “$search”."
                filter.health != FileHealthFilter.ALL -> "No ${filter.health.label.lowercase()} files."
                else -> "No files."
            },
            caveat = if (search.isBlank() && filter.health == FileHealthFilter.ALL) {
                state.sensitivity.cleanCaveat
            } else {
                null
            },
        )
    } else {
        LazyColumn(Modifier.fillMaxSize()) {
            items(rows, key = { it.doc.path }) { row ->
                ResultFileRowView(row) { onOpen(row.doc.path, null) }
                HorizontalDivider()
            }
        }
    }
}

/** A file row in the Files view: name, per-band chips or "Clean", and a count badge. */
@Composable
private fun ResultFileRowView(row: ResultFileRow, onClick: () -> Unit) {
    ListItem(
        headlineContent = { Text(row.doc.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = {
            if (row.findingCount > 0) {
                Row {
                    if (row.high > 0) CountChip(row.high, Confidence.HIGH)
                    if (row.medium > 0) CountChip(row.medium, Confidence.MEDIUM)
                    if (row.low > 0) CountChip(row.low, Confidence.LOW)
                }
            } else if (row.isClean) {
                Text("Clean", color = BrandSuccess, style = MaterialTheme.typography.bodySmall)
            } else {
                // Zero findings without a full read — same three-way as the file list, and
                // the same reason for Schedule over CheckCircle: it must not read as a pass.
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Schedule, contentDescription = null,
                        tint = MaterialTheme.colorScheme.tertiary, modifier = Modifier.size(14.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("Not fully scanned", color = MaterialTheme.colorScheme.tertiary,
                        style = MaterialTheme.typography.bodySmall)
                }
            }
        },
        leadingContent = {
            Icon(Icons.Default.Description, contentDescription = null,
                tint = MaterialTheme.colorScheme.primary)
        },
        trailingContent = {
            if (row.findingCount > 0) CountBadge(row.findingCount, row.topConfidence)
        },
        modifier = Modifier.clickableNoRipple(onClick),
    )
}

/**
 * A horizontally-scrolling row of filter chips reflecting the active [filter].
 * Findings mode shows quick confidence chips plus a chip for any active
 * type/verdict narrowing (from a deep-link); Files mode shows the health filters.
 * Selecting a chip toggles it; the active narrowing chip clears on tap.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FilterChips(filter: ResultsFilter, onChange: (ResultsFilter) -> Unit) {
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())
            .padding(horizontal = 12.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        when (filter.mode) {
            ResultsMode.FINDINGS -> {
                // Confidence quick-filters (toggle).
                listOf(Confidence.HIGH, Confidence.MEDIUM, Confidence.LOW).forEach { c ->
                    FilterChip(
                        selected = filter.confidence == c,
                        onClick = {
                            onChange(filter.copy(confidence = if (filter.confidence == c) null else c))
                        },
                        label = { Text(c.label) },
                        leadingIcon = {
                            Box(Modifier.size(9.dp).clip(CircleShape).background(c.color))
                        },
                    )
                }
                // A deep-linked type narrowing shows as a clearable chip.
                filter.type?.let { t ->
                    FilterChip(
                        selected = true,
                        onClick = { onChange(filter.copy(type = null)) },
                        label = { Text(ValidatorLabels.singular(t)) },
                        trailingIcon = { Icon(Icons.Default.Close, contentDescription = "Clear type filter",
                            modifier = Modifier.size(16.dp)) },
                    )
                }
                // A deep-linked verdict narrowing shows as a clearable chip.
                filter.verdict?.let { v ->
                    FilterChip(
                        selected = true,
                        onClick = { onChange(filter.copy(verdict = null)) },
                        label = { Text(verdictLabel(v)) },
                        trailingIcon = { Icon(Icons.Default.Close, contentDescription = "Clear verdict filter",
                            modifier = Modifier.size(16.dp)) },
                    )
                }
            }
            ResultsMode.FILES -> {
                FileHealthFilter.entries.forEach { h ->
                    FilterChip(
                        selected = filter.health == h,
                        onClick = { onChange(filter.copy(health = h)) },
                        label = { Text(h.label) },
                    )
                }
            }
        }
    }
}

/** Friendly verdict label for a chip (mirrors Finding.verdictLabel). */
private fun verdictLabel(v: String): String = when (v) {
    "likely_real" -> "Likely real"
    "likely_test" -> "Likely test"
    "uncertain" -> "Uncertain"
    else -> v
}

/** Search field for the aggregated findings list. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FindingsSearchField(search: String, onSearch: (String) -> Unit) {
    OutlinedTextField(
        value = search,
        onValueChange = onSearch,
        singleLine = true,
        placeholder = { Text("Search findings or files") },
        leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
        trailingIcon = {
            if (search.isNotEmpty()) {
                IconButton(onClick = { onSearch("") }) {
                    Icon(Icons.Default.Close, contentDescription = "Clear search")
                }
            }
        },
        modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
    )
}

/** Section header: a colored dot when grouping by confidence, else the group icon. */
@Composable
private fun FindingSectionHeader(section: FindingSection) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val colorKey = section.colorKey
        if (colorKey != null) {
            Box(Modifier.size(9.dp).clip(CircleShape).background(colorKey.color))
            Spacer(Modifier.width(8.dp))
        } else if (section.icon != null) {
            Icon(section.icon, contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
        }
        Text(section.title, style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.primary)
    }
}

/**
 * A finding row in the aggregated list: data type + icon, confidence badge, and
 * (unless already grouped by file) which file + line it came from.
 */
@Composable
private fun FlatFindingRow(item: FlatFinding, showFile: Boolean, onClick: () -> Unit) {
    val f = item.finding
    ListItem(
        leadingContent = {
            Icon(iconFor(f.type), contentDescription = null, tint = f.confidence.color,
                modifier = Modifier.size(24.dp))
        },
        headlineContent = { Text(f.typeTitle) },
        supportingContent = {
            Column {
                // The masked shape, exactly as iOS's All Findings row shows it: dots
                // with only the separators preserved (the `@` in an email, the group
                // dashes in a card). This list has NO reveal affordance — reveal is
                // per-finding inside a file — so `masked` is the only value it can
                // ever render, which is what makes "masked by default" visible at the
                // top level instead of only after drilling in.
                Text(
                    f.masked,
                    style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                Text(
                    if (showFile) "${item.fileName} · line ${f.line}" else "Line ${f.line}",
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        // Band only — the internal numeric score isn't surfaced to users (SPEC §2.4),
        // matching the per-file FindingRow.
        trailingContent = { ConfidenceBadge(f.confidence) },
        modifier = Modifier.clickableNoRipple(onClick),
    )
}

/** Group + sort control for the aggregated findings list. */
@Composable
private fun FindingsOrganizeMenu(
    group: FindingGroup,
    sort: FindingSort,
    onGroup: (FindingGroup) -> Unit,
    onSort: (FindingSort) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    IconButton(onClick = { open = true }) {
        // Sort icon: this menu orders/groups results, it doesn't narrow them (audit
        // D6 — filter_alt is reserved for the chip row that actually filters).
        Icon(Icons.AutoMirrored.Filled.Sort, contentDescription = "Group and sort")
    }
    DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
        MenuLabel("Group by")
        FindingGroup.entries.forEach { g ->
            DropdownMenuItem(
                text = { Text(g.label) },
                onClick = { onGroup(g); open = false },
                leadingIcon = { Icon(g.icon, contentDescription = null) },
                trailingIcon = { if (group == g) Icon(Icons.Default.Check, contentDescription = null) },
            )
        }
        HorizontalDivider()
        MenuLabel("Sort by")
        FindingSort.entries.forEach { s ->
            DropdownMenuItem(
                text = { Text(s.label) },
                onClick = { onSort(s); open = false },
                trailingIcon = { if (sort == s) Icon(Icons.Default.Check, contentDescription = null) },
            )
        }
    }
}

@Composable
private fun MenuLabel(text: String) {
    Text(text, style = MaterialTheme.typography.labelMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
}

@Composable
private fun AllFindingsEmpty(modifier: Modifier = Modifier, hasSession: Boolean = true) {
    Box(modifier.fillMaxSize(), Alignment.Center) {
        Column(Modifier.padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            if (hasSession) {
                Icon(Icons.Default.CheckCircle, contentDescription = null,
                    tint = BrandSuccess, modifier = Modifier.size(52.dp))
                Spacer(Modifier.height(12.dp))
                Text("No findings", style = MaterialTheme.typography.titleMedium)
                Spacer(Modifier.height(8.dp))
                Text("The scan didn't turn up any sensitive data in this folder.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            } else {
                // No folder is loaded (e.g. restored after process death): don't
                // assert a clean result that no scan produced.
                Icon(Icons.Default.FolderOpen, contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(52.dp))
                Spacer(Modifier.height(12.dp))
                Text("No scan session", style = MaterialTheme.typography.titleMedium)
                Spacer(Modifier.height(8.dp))
                Text("Choose a folder and run a scan to see results here.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

/** Empty state for a search/filter that matched nothing, with a specific message. */
@Composable
private fun AllResultsEmpty(message: String, caveat: String? = null) {
    Column(
        Modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(Icons.Default.FilterAltOff, contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(48.dp))
        Spacer(Modifier.height(12.dp))
        Text("Nothing to show", style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.height(8.dp))
        Text(message,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center)
        // "Nothing to show" on a narrowed level needs the level said out loud HERE: this
        // screen has no coverage footnote of its own and is reachable straight from a
        // Dashboard tile, so nothing else on it qualifies the emptiness.
        caveat?.let {
            Spacer(Modifier.height(8.dp))
            Text(it, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center)
        }
    }
}
