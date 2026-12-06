<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ferret Scan Mobile — Product & Implementation Spec

> **Audience: an AI coding agent (or engineer) working on this repo.** This is the
> single source of truth for what the apps do, how they're built, what must stay
> at parity across iOS and Android, and how to add the future features. Read this
> before changing either app.
>
> **Scope: this is just the mobile app for now.** No accounts, no backend, no
> monetization wired in — it runs entirely on-device. Future work is documented
> in §4 but is not part of the current build.

---

## 0. What this repo is

Two native mobile apps — **iOS** (SwiftUI, `ios/`) and **Android** (Jetpack
Compose, `android/`) — that find and review sensitive data (PII, secrets, credit
cards, SSNs, document/image metadata) **entirely on-device, no network**.

Both apps are **thin UI layers over the same Go engine.** `mobile-shared/` is a
gomobile-bound facade over the [ferret-scan](https://github.com/awslabs/ferret-scan)
detection engine. **The engine itself is NOT in this repo** — it is pulled from
a *pinned* upstream ferret-scan checkout at build time and the facade is injected
into it (see §8). The result is compiled once per platform:

```
   pinned upstream ferret-scan engine  +  mobile-shared/ facade    JSON in / JSON out
              (fetched at build time, not committed)
                         │  gomobile bind (same Go source)
             ┌───────────┴────────────┐
             ▼                         ▼
     Mobile.xcframework           mobile.aar
        (SwiftUI, ios/)     (Jetpack Compose, android/)
```

The detection logic is **never reimplemented per platform.** Each app only:
1. gets a real filesystem path for the files to scan (platform-specific), and
2. renders the JSON the Go layer returns.

### Repo layout

| Path | What | Notes |
|---|---|---|
| `mobile-shared/` | gomobile facade: `finder.go`, `scan.go` (+ tests) | Exports `FindDocuments`, `FindDocumentsWithProgress`, `ScanDocuments`, `CheckNames`. String-JSON in/out (plus one progress listener, §1). Byte-identical consumption on both apps. The **only** Go committed here. |
| `scripts/bind.sh` | Pins the x/mobile bind package, then runs `gomobile bind` on this module's `./mobile-shared` (`ios`, `android` or `macos`) | The engine is an ordinary versioned dependency in `go.mod`/`go.sum`; nothing from upstream is committed or copied. See §8. |
| `scripts/check-third-party.sh` | Fails when `THIRD-PARTY` disagrees with the Go modules `./mobile-shared` links (missing, extra, or a different version than `go.mod` resolves) | Run by the Go job in `tests-apple.yml`. The engine pin itself is checked by `go mod verify` (the Makefiles' `verify` target). See §8. |
| `ios/` | SwiftUI app | `FerretScan/*.swift`, `project.yml` (xcodegen), tests. |
| `android/` | Jetpack Compose app | `app/src/main/java/com/awslabs/ferretscan/*.kt`, Gradle. |
| `Makefile.ios` | `verify` → `bind.sh ios` → `build-ios/Mobile.xcframework` → xcodegen → xcodebuild | `framework`/`project` depend on `verify`. |
| `Makefile.android` | `verify` → `bind.sh android` → `android/libs/mobile.aar` → Gradle | `aar` depends on `verify`. |
| `build-ios/`, `build-macos/`, `android/libs/`, `*/DerivedData/` | Build artifacts | gitignored. |

### Build

```bash
# The engine pin lives in go.mod/go.sum (ordinary Go module dependency); no env needed.

# iOS  (needs: full Xcode, gomobile, gobind, xcodegen)
make -f Makefile.ios all        # bind → generate → build → run in Simulator

# macOS  (needs: full Xcode, gomobile, gobind, xcodegen)
make -f Makefile.macos all      # bind → generate → build → run on this Mac

# Android  (needs: Android SDK/NDK, gomobile, gobind, gradle)
make -f Makefile.android all    # bind → assemble → install → launch
```

Prereqs: `brew install xcodegen`. Nothing to install for gomobile: `scripts/bind.sh`
runs `go tool gomobile` from the `tool` directive in `go.mod` and builds `gobind` from
the same locked module, so `go mod verify` covers the code generator.

---

## 1. The Go facade (`mobile-shared/`) — the contract both apps depend on

The functions take a JSON string and return a JSON string. This is the
only shape gomobile reliably exports (no structs/`context.Context` in signatures).
The one exception is the progress listener below: a count that has to arrive
while a call is still running cannot ride in that call's return value.

### `FindDocuments(reqJSON) -> respJSON`
Walk a directory; return the files ferret-scan can scan, plus the ones it skips.
- **req**: `{ "root": "<abs path>", "recursive": bool, "includeHidden": bool }`
- **resp**: `{ "root", "documents": [{path,name,ext,size,sizeHuman}], "skippedFiles": [{path,name,ext,size,sizeHuman,reason}], "totalFiles": int, "skipped": int, "errors": [str], "error": str }`
- "Scannable" is decided by the engine's own `router.CanProcessFile` gate — never a hardcoded extension list.

### `FindDocumentsWithProgress(reqJSON, listener) -> respJSON`
`FindDocuments` that also reports running counts while it walks, so the app can show a
number that moves during a long listing (a large iCloud Drive, a slow provider). Same
request, same response; a nil `listener` is allowed.
- **listener**: the app's object implementing `FindProgressListener`, one method:
  `OnFindProgress(filesSeen int, documents int)`. `filesSeen` is every regular file
  looked at so far and `documents` how many of those are scannable. The total is not
  known until the walk ends, so these are counts, never a fraction.
- Called on the walking goroutine, never concurrently, at most about ten times a
  second, and once more when the walk ends with the final counts (`totalFiles`, and
  `totalFiles - skipped`). The walk waits for the app to return.
- iOS and macOS use it (`DocumentFinder.find(onProgress:)`); Android can adopt it or
  keep calling `FindDocuments`, which is unchanged.

### `ScanDocuments(reqJSON) -> respJSON`
Detect sensitive data in each path.
- **req**: `{ "paths": [str], "checks": [str], "showMatch": bool }`
  - `checks` empty or `["all"]` = every validator. Otherwise the **canonical validator IDs** (see `CheckNames`).
  - `showMatch` **false by default** → findings carry only a shape-preserving `masked` string, never the raw value. `true` → includes `matchText` (the raw value). **Reveal is the only path that sets `showMatch=true`.**
- **resp**: `{ "results": [{ path, name, findingCount, high, medium, low, incomplete, error, findings: [{type, validator, confidence("HIGH"|"MEDIUM"|"LOW"), confidenceScore(0-100), line, masked, matchText, rationale, verdict("likely_real"|"likely_test"|"uncertain")}] }], "totalFindings", "filesWithHits", "error" }`

### `CheckNames() -> jsonArray`
The canonical validator IDs (`["CREDIT_CARD","EMAIL","SSN",...]`) so the UI's
detector list never drifts from the engine.

### Safety invariants (both apps MUST preserve)
- **Masked by default.** Raw values only via an explicit user Reveal action.
- **On-device only.** No network. Nothing a scan touches leaves the device.
- **The engine is the source of truth.** Confidence bands (HIGH ≥90, MEDIUM ≥60), validator names, "is this scannable" — all come from Go, never re-derived in Swift/Kotlin.

---

## 2. Features (the current app — everything shipping today)

This is the **complete** current feature set. Both platforms must have all of
these at parity.

### 2.0 App shell / navigation

- iOS presents a **3-tab shell** — **Home / Scan / Insights** (`RootTabView.swift`) — owning the shared scan + insights state so every tab sees the same data.
- **Home** (`HomeView.swift`) is a persistent landing screen: two risk cards — **Latest scan** (raw counts; taps into that scan's detail) and **Overall / active findings** (taps to Insights) — a **launch pad** ("Scan Something": **Photos** opens the photo scan as a Home sheet; **Folder** hands off to the Scan tab's picker), a **Recent Scans** list, and **Settings** in the nav bar (a theme/detector change there re-scans silently). Both risk cards show an explicit tap affordance and distinct accessibility hints.
- **Scan** is the document-list flow (§2.1–2.7); **Insights** is §2.12. Cross-area moves are one tap; every sheet/cover/pushed view has an explicit exit.
- **Android** keeps its **drawer-based navigation** (intentional platform idiom) and ships the same **shared-state + Home-landing** concepts — the parity target, not the tab bar. `HomeLandingScreen.kt` (pure `HomeLandingData`) is the NavHost **start destination**: the two risk cards (**Latest scan** → that scan's persisted detail; **Overall / active findings** → Insights), each headed by a **proportional H/M/L risk donut** (animated Canvas ring split by band share, total + threat icon in the center — the Android counterpart of iOS `RiskDonut`; segment math is the pure, unit-tested `HomeLandingData.donutSegments`), the **launch pad** (**Folder** → SAF picker; **Photos** disabled "Coming soon" until photo/OCR ships), a **Recent Scans** list (newest scan per location, cap 3, relative timestamps), and **Settings** in the top bar. The old file list moved to `Routes.FILES`; everything back-stacks to the landing. The landing reads **only** the persisted Insights history (masked shapes + counts — never live scan state or raw values), so its "Overall" number is identical to the Insights **Active Findings** tile (§2.12). After a content scan the user still lands on the **Dashboard** (auto-opens only from a user-initiated scan on the file list — never from a background rescan, §2.11). `MainActivity.kt`, `TimeFormat.kt`.
  - **Home-screen widget** (iOS `FerretScanWidget` parity): `ScanWidget.kt` is a **Jetpack Glance** app widget showing current exposure — a threat badge, active-findings count, last-scan time, and (at larger sizes) H/M/locations stats + top finding types. One **responsive** layout (`SizeMode.Responsive`) covers the small/medium/large sizes iOS ships separately. Unlike iOS (which needs an App Group), the widget process reads the **app-private** Insights snapshot directly (`noBackupFilesDir/scan_history.json`) via the pure `InsightsMath.widgetSnapshot`, on the same "latest scan per location" active-exposure basis as the Home Overall card and the Insights Active-Findings tile (all three agree). It renders **aggregates only** — counts, "N locations", and finding **type** names — **never a folder name, path, or masked/raw value**, so nothing sensitive appears on the home screen. The ViewModel calls `ScanWidget().updateAll` after a scan completes and after Reset History (the analog of iOS `WidgetCenter.reloadAllTimelines`), so the widget never shows stale exposure; tapping it opens the app (start destination = the Home landing). Registered `exported=false` (`ScanWidgetReceiver`).
  - **UI-polish parity pass** (iOS-vs-Android audit follow-up): the shipped Android screens carry the same motion + affordance polish iOS has — the Dashboard threat gauge fill **animates in** (`animateFloatAsState`), the scan bar **crossfades** between its scan/progress/results states (`AnimatedContent`), the post-refresh delta banner **slides + fades** in/out (`AnimatedVisibility`), NavHost drill-downs use **directional slide** transitions (push in-from-end, back out-to-end), and finding rows / stat tiles show **disclosure + drill-in chevrons** with an animated expand. Finding rows also show the masked (or, after Reveal, raw) value **inline in the collapsed row** so the Reveal toggle has an immediate per-row effect (masked-by-default preserved). Settings detectors get a **distinct icon per detector** (`iconFor`, extended to cover the newer bank/DOB/license/medical/OTP/address validators) instead of a uniform shield, a section footer explaining detector curation, and a **state-aware** clipboard-clear footer ("Never" no longer claims auto-clear). The `WARNING` threat tier is labeled **"Medium Risk"** (was "Attention") to keep the Clean/Low/Medium/High ladder parallel with iOS. The Dashboard **File Health** bar restores a dedicated **red high-risk tier** (four tiers: red high-risk / orange other-findings / green clean / gray skipped, each deep-linking) so the most alarming category keeps its emphasis; the two finding tiers partition files-with-hits exactly (`FileHealthTiersTest`). Tapping a finding in **All Results** now threads the finding id through navigation (`Routes.file(path, focusFindingId)`) so the file-detail screen **scrolls that finding into view and opens it** rather than landing at the top (iOS `FindingFocus` parity). Settings gains the **About / More footer** (`AboutView` parity): Terms, Privacy Policy, and Licenses open on-device static legal pages (`About.kt`, shown in place with their own back), plus a Version row (`BuildConfig`) and a Share affordance (`ACTION_SEND`, plain-text pitch only — no scan data leaves the app). The **Insights** page reaches Swift-Charts-level polish: the trend chart draws a **"nice" Y axis** (zero-based gridlines + whole-number labels via the unit-tested `InsightsMath.axisTicks`), a **Catmull-Rom-smoothed** active-findings curve (was a jagged polyline) with **hollow ring markers** (iOS `strokeBorder` symbol parity), and a **left-to-right sweep-in** appear animation (`Animatable`). The two headline tiles carry the iOS **"Active vs All-Time" disambiguation caption** so "now" vs "ever" never reads as a bug; grouped scan-history period headers show **"N scans · M findings"** with a leading chevron and animate their expand/collapse (`animateContentSize`); and the empty-state body is **center-aligned** to match iOS.
  - **Android versioning is independent of iOS.** The two apps are developed separately — feature parity is the goal, not a shared version line — so Android carries its **own** `versionName`/`versionCode` (started at **0.2.0 / 2**) and is free to ship platform-unique touches. Settings ▸ About shows the app version (`BuildConfig`) and an **Engine** row identifying the pinned `ferret-scan` engine this binary was built against — the short commit SHA read from `engine.lock` at configure time and injected via `BuildConfig.ENGINE_SHA_SHORT` (there is no semantic engine release; the SHA is the honest, reproducible identity). The brand footnote reads **"Made with 💜 in Philadelphia — on-device, private by design."**
  - **Branded privacy cover** (iOS `ContentView` `obscureContent` parity): while the app is not in the foreground, a full-screen opaque cover with the Ferret Scan shield fades in over the whole UI (`PrivacyCover`, driven by the `ON_PAUSE`/`ON_RESUME` lifecycle edges). `FLAG_SECURE` already blanks the recents *thumbnail*; this makes the brief inactive-transition frame the switcher snapshots read as deliberate protection rather than an unbranded black flash. Decorative (no interactive semantics); resets on config-change since a rotation never leaves the foreground.
  - **Scan reminder** (iOS `NotificationManager` reminder parity): an opt-in local notification nudging the user to re-scan when they haven't in a while, with a 7/14/30-day interval (default 14). Scheduled with **WorkManager** — a persisted, reboot-surviving, inexact one-shot (`ScanReminder.kt`; no exact-alarm permission) rather than iOS's `UNTimeIntervalNotificationTrigger` — and **gated on the Android 13+ `POST_NOTIFICATIONS` runtime grant**, so the setting defaults on (parity) but never posts until the user grants permission; Settings shows an inline "Allow notifications" affordance (and a live `ON_RESUME` re-read) when enabled-but-not-granted. The scheduling anchor is a **dedicated `last_scan_millis`** DataStore key bumped by **every** completed scan — independent of findings and of the save-history opt-out (the Android analog of iOS's separate `lastScanDate`), so a clean or history-off scan still resets the clock. Rescheduled on scan completion, settings change, and launch (reading persisted settings directly to avoid the eager-StateFlow default-seed race). On-device only; the notification copy is static and never names a file, folder, or finding. Scheduling math is the pure, unit-tested `ScanReminderMath`.

### 2.1 Folder & file access
- **Choose a folder** via the OS folder picker.
  - iOS: `UIDocumentPickerViewController(.folder)` → security-scoped URL → real path; `FileMaterializer` (NSFileCoordinator `.forUploading`) downloads iCloud/File-Provider placeholders so the engine reads complete bytes. (`FolderPicker.swift`, `FileMaterializer.swift`)
  - Android: Storage Access Framework `OpenDocumentTree` → `content://` URI (persistable permission) → `SafImporter` copies the selection into app-private cache; the engine scans the mirror. (`SafImporter.kt`)
  - This is the **one legitimate platform difference** — not a parity gap.
- **Quick Scan presets (Android)** — Home launch-pad tiles for common locations (**Downloads**, **Camera**) plus a generic **Folder** tile. By default a preset opens the SAF picker **seeded at that location** (`EXTRA_INITIAL_URI`), no new permission — the user still grants access explicitly. Because Android blocks SAF from granting the *Downloads root* (and other high-value roots), the default preset lands the user in Downloads to grant a subfolder — an OS limitation, not the app's. (`QuickScan.kt`, `MainActivity.runPreset`)
- **Deep scan — opt-in All-files access (Android)** — **Off by default.** A Settings toggle ("Deep scan (all files)") that, when enabled, guides the user to the system All-files-access screen to grant `MANAGE_EXTERNAL_STORAGE`. Once granted, Quick-Scan presets read the **whole** real folder in place (including the Downloads root SAF can't reach) via `ScanViewModel.selectDirectPath` → `DocumentFinder.find` — the same in-place walk the debug sample data uses; **no byte is ever copied to the cache mirror, and no real user file is ever modified, moved, or deleted** (the mirror's delete paths are hard-gated on a SAF source: `sourceTreeUri != null`, and `SafImporter.contains` refuses any path outside the scratch mirror). Intent (the persisted flag) and the OS grant are tracked separately and shown honestly: opted-in-but-not-granted surfaces a "Grant access" affordance and never claims whole-folder coverage. Scanning stays on-device and masked-by-default. This is the app's **only** broad permission and it is never requested without explicit opt-in. (`QuickScan.kt` `DeepScanAccess`/`ScanSource`, `Sheets.DeepScanRow`, `AndroidManifest.xml`.) iOS has no equivalent (its security-scoped folder URL already yields a real path).

### 2.2 Find documents
- List every scannable file in the chosen folder (name, type icon, size).
- Show **"N files seen · M skipped"**; the skipped count opens the Skipped view.
- Options (from Settings): **include subfolders**, **include hidden files**.
- **While the listing runs, show a count that moves** (iOS, macOS): under "Finding documents in <place>…", **"N files seen so far"**, plus **"· M to scan"** when fewer can be scanned. The total is not known until the walk ends, so this step has no bar and no percentage. A large iCloud Drive is listed for minutes (a file not on the device can be downloaded to decide whether it is scannable), and a bare spinner read as a hung app on a real device. The counts are the engine's own (`FindDocumentsWithProgress`, §1); wording in `ScanProgress.swift`. Android still shows the spinner alone.

### 2.3 Scan for sensitive data
- A prominent **"Scan N files for sensitive data"** action runs `ScanDocuments`.
- Per-file progress while scanning: a bar with **"N of M files · P%"** (iOS, macOS; the percentage is rounded down, so 100% means finished). Home's **Scan My Device** shows the same two steps for its folder places ("Finding documents in iCloud Drive…", then "Scanning iCloud Drive" with the bar), before the photo step's "Scanning photos — N of M". Android shows the percentage alone.
- Each file row then shows: **Clean** (green) or confidence chips (**N High / N Medium / N Low**) + a count badge.
- Bottom summary bar: **"N findings in M files"**, with **"K high-risk — review now"** in red.

### 2.3.1 Photo / OCR scan (both platforms — shipped)

- **Scan Photos** (from Home's "Photos" tile as a Home sheet, or the Scan tab) lets the user pick images (screenshots, photos of documents/IDs). Text is extracted **on-device** with the **Vision** framework (`VNRecognizeTextRequest`), written to a per-photo protected scratch file, scanned by the engine, and the scratch is deleted — the same materialize → scan → delete lifecycle and at-rest hardening as file scans (`FileProtection.complete`, excluded from backup).
- Results list: a summary ("N findings in your photos" / "No sensitive data found" / "No readable text found"), a "read text from N photos · M had no text" sub-line (so a no-text scan is never a dead-end), and a tappable section per photo. A full-screen photo viewer shows the image + its findings with per-finding and reveal-all/hide-all toggles.
- **A photo row shows its photo in the shared results** (the findings screen iOS and macOS share). After a device scan, and after Scan Photos, a photo with findings is a row in the same results as files, named "Photo 9 · date". A library photo has no name and the number is only its place in the scan, so the row's findings screen starts with the photo itself. It follows the viewer's reveal rule above: the photo is a picture of the sensitive text, so it is drawn only while a value on that screen is revealed and is hidden again with the values (hide, leaving the screen, backgrounding); until then a placeholder that draws nothing from the photo says how to see it. The picture is the one the scanner already keeps in memory for a photo with findings, handed over by the row's path (`ScanViewModel.photoPictureProvider`, installed beside `photoRevealProvider` by the device scan and by Scan Photos), so nothing new is stored and a row whose scanner is gone has no picture. Two photos that hold the same text are one row, because the row is keyed by that text, and both are shown (`Components/PhotoBehindFindings.swift`). Android: not ported.
- **Finding identity is a content hash** (`photo:<FNV-1a of OCR text>`), not the display label — so distinct photos never collide in the Insights dedup and re-scanning the same image dedups. Reveal re-scans the **cached OCR text** (no re-OCR drift) and honors the hide-low-confidence filter. Revealed values are wiped on background / leaving the screen.
- **Session OCR caching** (`PhotoScanCache`): OCR text is cached per image-bytes hash, so re-scanning the same photos skips the Vision pass (textless photos are negative-cached). Scan-derived content ⇒ **in-memory only, never persisted**, wiped on leaving the foreground (same lifetime class as revealed values) and on memory pressure, size-capped. **That wipe covers the CACHE, not the per-photo `PhotoResult.ocrText`**, which is deliberately retained across backgrounding so Rescan/Reveal re-scan the identical string (wiping it would make Rescan report every photo clean — there is no re-OCR fallback). OCR text is therefore a retained memory-only exposure, not one that clears on background; see `PhotoOCRScanner.maskAll`. Content-derived key ⇒ staleness impossible (edited photo → new bytes → new key). The engine scan itself is never cached (detector settings can change). AI verdicts are cached separately and surface-agnostically — see §2.13.
- iOS: `PhotoScanView.swift`, `PhotoOCRScanner.swift`, `Utilities/PhotoScanCache.swift`. **Android: `PhotoScanScreen.kt` + `PhotoScanner.kt` + `PhotoScanCache.kt`** — same materialize → scan → delete lifecycle. OCR is **ML Kit Text Recognition v2** (the **bundled** Latin model, so it runs fully on-device; the transitive `INTERNET`/`ACCESS_NETWORK_STATE` permissions ML Kit declares are **stripped** via `tools:node="remove"` — the shipped app has no network permission). The extracted text is written to a per-scan scratch dir under `noBackupFilesDir` (`scan-ocr-<uuid>`), scanned, and deleted in a `finally`; a launch-time `PhotoScanner.reapScratch` purges any dir orphaned by a mid-scan kill (mirrors the `scan-import` reaper). Reached from the Home **Photos** launch tile (`Routes.PHOTOS`); recorded to Insights under `photos://scan` (`ScanViewModel.recordPhotoScan`, masked shapes + counts only). The content-hash identity (`PhotoScanner.fnv1a`) is byte-identical to iOS `stableHash`, so the same image dedups the same on both platforms (pinned in `PhotoScannerTest`). Reveal re-scans the cached OCR text (`showMatch=true`) and, mirroring iOS's `guard sceneActive`, **drops** the raw values if the app backgrounded mid-reveal; the OCR cache + all revealed values are wiped on `ON_STOP`. **The on-device AI second opinion is NOT yet ported (backlog #15)** — this is the core pipeline, the way the folder scan shipped before AI.

### 2.4 Per-file findings detail
- Tap a file → list of findings, sorted worst-first (High→Med→Low, then score).
- Each finding row: friendly type name + icon, confidence **band** badge (`High`/`Medium`/`Low` — the internal numeric score is not shown), line number, and the masked/revealed value inline (so toggling Reveal has a visible effect without expanding rows).
- Tap a finding → expands: **Masked value**, **Line**, **Assessment** (Likely real / Likely test / Uncertain — unknown tokens collapse to "Uncertain"), and **"Why this was flagged"** (the engine's plain-language rationale). Long-press the value → **Copy**: copies the **real value** when it's currently revealed ("Copy Value"), else the mask ("Copy Masked Value") — raw is only copyable after an explicit Reveal. Copies route through `SecureClipboard`, which applies the **Clear clipboard after** expiry (§2.8, §7).
- **Reveal (eye) toggle**: fetches raw values on demand (`showMatch=true`), shows them in place, button flips to **Hide values** and is disabled during the fetch (with an 8s failsafe); footer flips to "handle with care". Re-mask on leave / when the app leaves active. Photo findings (synthetic `photo:` identity) do not offer this re-materializing reveal — the toolbar item is hidden for them.
- "Not yet scanned" state: tapping a file before the content scan offers a "Scan now" affordance; while the scan runs, that screen shows live progress in place.

### 2.5 All Findings / All Results browser (aggregate)
- One screen aggregating **every finding across the whole scan**.
- **Group by**: Confidence / Data type / File type / File / Verdict.
- **Sort by**: Highest confidence / Data type / File name / Line number.
- **Search** across finding type + file name. Tap a finding → drills into its file.
- **Android enrichment (deviates from iOS — intentional):** the screen is called **"All Results"** and has **two view modes** via a segmented toggle — **Findings** (individual findings; the group/sort/search above, plus quick **confidence chips** and clearable **type/verdict chips** set by a Dashboard deep-link) and **Files** (one row per file, filtered by health: **All / With findings / Clean only / Hide clean / High-risk**, worst-first). It accepts an initial filter so **Dashboard elements deep-link straight into the right mode + filter** (e.g. a Credit Card row → Findings filtered to that type; High Risk → HIGH; Clean Files → Files/clean-only). Pure filtering is the unit-tested `ResultsFilterer` (`AllResultsFilter.kt`); iOS remains the single finding-level list.

### 2.6 Large-folder ergonomics (document list)
- **Group by**: none / File type / Findings (findings option only after a scan).
- **Sort by**: Name / Largest first / Most findings.
- **Search** the document list by name (case/diacritic-insensitive).

### 2.7 Skipped files
- View files the engine can't scan, **grouped by reason** (e.g. "Unsupported file type"), with a plain-language explanation. Reasons come from the engine.

### 2.8 Settings (all persisted)
- **Appearance**: System / Light / Dark (segmented). Applies app-wide **including sheets and full-screen covers**, and reverts to System correctly. iOS drives this at the **window level** (`overrideUserInterfaceStyle` via `WindowStyleApplier`), not SwiftUI `preferredColorScheme` (which does not reach sheets reliably and cannot revert to System once set).
- **Scan options**: Include subfolders · Include hidden files · **Report** (High risk only / Balanced / Everything — which confidence bands a scan reports; replaces the two-state "hide low-confidence findings" toggle, which could not express the level most people want) · **Remember folders** (see §5 and the lifecycle doc). Now on **both** platforms (both keep a **list**, on by default: Android a persistable SAF grant per folder, iOS a security-scoped bookmark per folder since #78, so Scan My Device covers every granted folder; Android also keeps them alongside Deep scan's Downloads/Camera/Pictures).
  - **The Report default diverges by platform, deliberately.** iOS defaults to **High risk only**; Android defaults to **Balanced**. Both readings are defensible — a first scan full of weak guesses teaches the user to ignore the app, but the medium band carries real PII that a high-only pass drops entirely — and the levels, the wording and the migration are identical, so this is a default, not a behaviour fork. Recorded here so neither platform "corrects" it as drift. Existing installs on either platform are never narrowed: a stored level wins, else the old hide-low value is preserved, else a device that has completed a scan keeps **Everything**.
- **Privacy**: **Clear clipboard after** (Never / 30s / 1min / 2min, default 1min) — copied finding values get a native pasteboard expiry so raw secrets don't linger; see §2.4 and §7.
- **Detectors**: the full validator list (from `CheckNames`) with per-detector toggles + **Enable all / Disable all**, each with a short description subtitle. Stored as the **disabled set** (opt-out) so new engine validators are on by default.
- **Rescan** / **Refresh file list**.

### 2.9 "Housekeeping" (platform nuance — see parity note)
- **Android** has a per-row **Remove** that drops the file from the **current scan session** (the engine's transient copy is already deleted after each scan, so there is no persistent copy to remove, and it never touches the user's original). iOS has **no** delete. See §5 for the parity decision to make.

### 2.10 App identity
- Ferret mascot app icon (both platforms).
- Debug-only launch hooks (iOS: `-seedDemo`/`-seedLarge`/`-autoScan`/`-openFile`/`-reveal`/`-expandFirst`/`-theme`/`-openDashboard`/`-openInsights`/`-openAllFindings`/`-openSkipped`/`-noAutoDashboard`/`-groupBy`/`-seedPhotos` (the last presents the Photo Scan sheet and injects real-engine results over canned OCR text, since the system PhotosPicker is out-of-process and can't be UI-driven); Android `BuildConfig.DEBUG` "Load sample data") — compiled out of Release (`LaunchOptions` reads `ProcessInfo` only under `#if DEBUG`); used for tests/screenshots only. (Android has no launch-arg parser; its only debug hook is "Load sample data".)

### 2.11 Dashboard (current-scan security posture)
- A view summarizing **the current scan** at a glance:
  - **Threat gauge**: an arc + icon reflecting risk — *Not Scanned → All Clear → Low Risk → Medium Risk → High Risk* (derived purely from the current findings: any high → critical, else any medium → warning, else any low → low, else clean). (The middle rung reads "Medium Risk", matching the High/Medium/Low bands — it was formerly "Attention".)
  - **Stat tiles** (each with a chevron affordance): Files Scanned · Total Findings · High Risk · Clean Files. Export lives in the toolbar.
  - **Findings by Type** with proportional bars.
  - **File Health** proportional bar: clean / with findings / skipped.
  - Every element **deep-links** to the results browser with a filter pre-applied (a type row → that type; High Risk → HIGH findings; Clean Files / a health segment → the matching Files-view filter). Zero-count drill-downs show an empty state, not a blank list.
  - **Not fully examined is a list, with reasons** (iOS, macOS). The yellow File Health tier and its legend open the files that were opened but not checked completely, each row saying why in the words the file's own screen uses (`FileFindings.coverageGapReason`, `CoverageGaps.swift`). Any drill-down row for such a file carries the same line and is never labelled Clean. On iOS, Home's line under Review ("2 files not fully examined. Tap to see which, and why.") opens the same list.
- **Home's line under Review counts every photo** (iOS): "200 photos checked · 12 had text · 188 had no text". A photo with no text in it was looked at and is not a gap; only a photo that could not be opened is, and the amber caveat names those (`DeviceScanCoordinator.PhotoOutcome`).
- **Home's line about photo locations** (iOS): "143 of 200 photos store where they were taken. Tap to see which." under Review opens the list of those photos, by label. The device scan asks every photo it could open, with text or without, HEIC included. **The engine decides (§7.3); the app extracts and converts**, as Vision does for text: the app reads the photo's position (the place Photos has for it, else the GPS tags in its file, through ImageIO), writes it into a one-pixel JPEG that carries nothing else, in a protected scratch file under `scan-location-<uuid>` that is deleted right after, and counts the photo when the engine's `METADATA` check reports a `GPS` finding at the current report level. Turning that detector off turns the line off. A count and a list only: no finding is created, nothing is added to the high/medium/low totals, the dashboard or Insights, and no coordinate is kept or shown. The line counts against the photos checked, the number the summary beside it shows. Not on the manual Scan Photos sheet: the system picker can leave a photo's location out before handing the photo over, so a count there could say "none" about photos that have one (`PhotoLocation.swift`, `PhotoLocationViews.swift`, `DeviceScanCoordinator.PhotoOutcome`).
- iOS: `DashboardView.swift` (sheet; has its own opaque privacy cover); drill-downs are bespoke sorted/filtered lists. It **auto-opens only after a user-initiated Scan-tab content scan** (gated by an `autoShowDashboardOnScan` flag) — never unexpectedly from a background rescan (e.g. a Settings change on Home). Its **Done** returns to the results list, which keeps a risk banner for re-entry. There is no per-scan "Reset" on iOS anymore (the dashboard is a read-only per-scan view; history is cleared from Insights).
- **Android (deviates from iOS — intentional):** `DashboardScreen.kt` (full page from the drawer). It **auto-opens after every content scan** (dismissible — Back returns to the document list; a rescan re-opens it), has a prominent **"All Results"** button, and its clickable elements deep-link into the enriched **All Results** screen (§2.5) rather than bespoke lists — so filtering is unified across the Dashboard and All Results.

### 2.12 Insights (persistent, cumulative history)
- A persistent view of scan history **across launches**:
  - **Store**: each completed content scan is recorded (`InsightsStore`), **deduplicated by a finding signature** (`filePath + validator + type + line + masked` — confidence is persisted but **excluded from identity**, so a confidence wobble isn't counted as "new") **per folder**, so a rescan only surfaces *genuinely new* findings. **Only masked shapes + counts are persisted — never raw values** (the masked-by-default / on-device invariants hold). Load is **non-destructive** (per-record salvage + backup on decode failure, so a schema change never silently wipes history). Capped at **1000 records**.
  - **Summary tiles**: **Active Findings** (raw findings across the latest scan of every location — the same number as Home's "Overall" card and the app badge; reflects each location *as of the last time it was scanned*, so re-scan to refresh after files change/delete outside the app — no background filesystem probing, per the no-standing-access privacy model) · **All-Time Total** (deduplicated across all history) · **New (Last Scan)** · **Scans Completed**. The two headline numbers are disambiguated inline.
  - **All-Time Breakdown**: a **selectable** grouping (segmented/menu) of the deduplicated finding set — **by Type** (SSN, Email…), **by Risk** (High/Medium/Low), or **by Location** (folder / Photos). `InsightsStore.uniqueFindings(by:)`.
  - **Risk Trend chart**: **active-findings line** (total across all locations as of each scan — rises on a new/worse location, **falls** when a location comes back cleaner; the last point equals the live "N active" total in the header) + new-per-scan bars. Deliberately not a cumulative-only line.
  - **Scan History** list, groupable **flat / by week / by month** (collapsible period sections, most-recent open; flat mode caps at 50 with a note) → per-scan detail (overview, "How Sure We Are" breakdown, **Findings by File**). **Clear History** wipes history only (and is not silently undone by an in-flight scan — a reset-generation guard suppresses recording a scan that was running when history was cleared).
- iOS: `InsightsView.swift` + `InsightsStore.swift` (tab root; Swift Charts; JSON in Application Support). Android: `InsightsScreen.kt` + `InsightsStore.kt` (full page; a Compose-`Canvas` chart — no charting dependency; JSON in `noBackupFilesDir`, excluded from backup to match the privacy model). Dedup/trend/stat math is the pure, unit-tested `InsightsMath` (iOS: `InsightsStoreTests`, Android: `InsightsStoreTest`). The Insights rework (active-findings trend that rises **and** falls, All-Time Breakdown selectable by Type/Risk/Location, 1000-record cap, non-destructive load, renamed Active/All-Time tiles, grouped scan history flat/week/month) is now shipped on **both** platforms. Android stores confidence per persisted finding (`SignedFinding`) but excludes it from the dedup signature, matching iOS.

### 2.13 On-device AI second opinion (iOS 26+, capability-gated)

- An **advisory** layer that asks Apple's on-device model (Foundation Models, `SystemLanguageModel.default`) for a second opinion on flagged values. **Same binary everywhere; decided at runtime** — offered only when the OS (iOS 26+), device (Apple-Intelligence-capable, e.g. A17 Pro / M-series), and user setting all permit. Where unavailable the feature simply isn't shown and the app behaves exactly as before; Settings explains why (`AICapability`).
- **What it may do (RAISE-ONLY):** the AI may only **raise** a finding's *displayed* confidence — **up** to High for a clearly high-risk value (`AIVerdict.adjusted` returns the engine band unchanged for `real`/`unsure`/`likelyTest` and only `highRisk` up-ranks). It **never lowers the band.** A `likelyTest` ("looks like test/placeholder") opinion is **advisory only** — shown as an orange "AI suspects test" flag with a reason, but it does **not** change the band, counts, threat gauge, File Health, or Insights. This is the deliberate fail-safe asymmetry for a security tool: an on-device model has no independent signal to tell a genuine value from a well-formed test value, so allowing it to *lower* a band would let a confident-but-wrong model hide a real, engine-validated secret — the opposite of safe. Up-rank is safe (surfaces more) and is bounded against prompt injection (below). It can never create or hide a finding, and every opinion carries a plain-language reason. The engine's original confidence + verdict are preserved and always shown ("Engine: … — always kept"). An up-rank flows into the current scan's counts / threat gauge / File Health / filters **and into the persisted Insights record** (`syncEffectiveToInsights` → `InsightsStore.applyEffectiveConfidence` rewrites the latest record's H/M/L split so history matches the dashboard). The finding **count** is never changed (AI adjusts severity, not existence), so the total-count badge and dedup identity are untouched (confidence is excluded from the finding signature). Both a **per-finding Undo** and a **per-scan/photo Undo** revert the adjustment in the dashboard **and** Insights; dropping verdicts merely for memory hygiene (re-mask / background / leaving the screen) does **not** revert the persisted record — only an explicit Undo does.
- **Trigger:** **"Double-check with AI"** on **both** the folder-scan file detail AND the photo-scan detail. Each flagged value is judged in **its own model call** (a single-object `@Generable` schema, `judgeOne`, run with bounded concurrency) — an on-device experiment found a batch-array schema roughly *halved* accuracy and silently dropped items, so per-item is both more accurate and more reliable. Reveal is **per-entry**, and the AI check is **scoped to the findings the user actually revealed** (revealing one finding materializes the whole file, but the model only judges the revealed subset). Requires the values to be **revealed**. Each row then shows its second opinion via the shared `AISecondOpinionView`, stating plainly what the AI did — **agrees / raised (↑) / suspects test (advisory flag)** — with a one-line reason. A short coherence guard drops an internally-contradictory judgment (e.g. `likelyTest` with a reason arguing the value is real) to `unsure`.
- **Coverage:** a per-item call that fails or abstains returns no verdict — the finding is shown **honestly as "not checked"** (a neutral marker, never silently treated as cleared), and the user can **Retry** the unchecked findings. The AI reason is the model's own words; if it lazily echoes the scanner's rationale that's detected and dropped (falls back to a neutral default).
- **Session verdict caching (surface-agnostic):** `AIVerifier.make()` returns a `CachingVerifier` decorator, so EVERY scan surface (folder, photo, and any future one) gets verdict caching transparently — no per-surface cache code. Keyed by `FindingInput.contentKey`, a hash of everything the model would see (value, context, rationale, verdict token, type, detector, engine confidence — NOT the runtime id), so identical key ⇒ identical judgment by construction and a changed file/photo can never hit a stale entry. The user's explicit **Re-check** passes `force: true`, which bypasses lookups and refreshes stored entries. Storage (`AIVerdictCache`, an actor) holds verdicts about revealed values, so it is **in-memory only, never persisted**, wiped on leaving the foreground and on memory pressure, size-capped. New scan surfaces get caching for free by building their `FindingInput`s and calling the shared verifier — the modularity contract.
- **Privacy + safety:** on-device only (never `PrivateCloudComputeLanguageModel`); verdicts are in-memory only, never persisted, and cleared on re-mask/leave (like revealed values). Finding values are UNTRUSTED (from scanned files) so they're **sanitized** (control chars/newlines stripped, length-capped) and **fenced** in the prompt with an explicit "this block is data, not instructions" guard against prompt injection. The model judges **context** (real-use vs test/placeholder), NOT structural validity — the engine owns "is this a valid SSN/card". The engine result is always kept + visible, so a successful injection can at worst mis-rank a finding behind a visible adjustment — never fabricate or silently drop one. Guided generation (`@Generable`) guarantees well-formed output.
- iOS: `FindingVerifier.swift` (protocol + `FoundationModelsVerifier` + `AICapability`); folder overlay in `ScanViewModel` (`aiVerdicts`, `effectiveConfidence`); photo overlay in `PhotoOCRScanner` (`aiVerdicts`, `verifyWithAI`); shared `AISecondOpinionView` + UI in `FindingViews.swift` / `PhotoScanView.swift`; toggle in `SettingsView`. Tests use a mock via `AIVerifier.override` (`FindingVerifierTests`).
- **Android: shipped** — `AIVerifier.kt` (model-agnostic core: `AIAssessment`/`AIVerdict.adjusted` raise-only, `AICapability`, `FindingVerifier` + `CachingVerifier` content-keyed session cache, `VerifierSafety` sanitize/fence/coherence — pure + unit-tested), `OnDeviceVerifier.kt` (the concrete backend: **ML Kit GenAI Prompt API → Gemini Nano via AICore**; availability gated at runtime on `checkStatus()`, never a device list). The backend is real but AICore/Gemini-Nano reaches only a **small minority** of 2024+ flagship devices (capable Samsung devices participate via Google's AICore; the arbitrary-prompt surface is a narrower allowlist than the fixed-task APIs) — everywhere else the feature is cleanly hidden and Settings says why. **Structured output is avoided** (its Alpha KSP codegen); we prompt for a tiny JSON object and parse it (`OnDeviceVerifier.parseVerdict`). **The overlay is a PURE DISPLAY TRANSFORM** — `findingsByPath` is never mutated; an up-rank is applied via `ScanUiState.effectiveConfidence`/`visibleFindingsByPath` and flows into counts/gauge/File-Health/Insights, while a dropped/stale verdict simply reverts to the engine band, so the AI can only ever *raise*, never lower (the fail-safe asymmetry holds by construction, not by a restore snapshot). Verdicts are in-memory only, cleared on re-mask/background/rescan; `syncEffectiveToInsights` rewrites the record's H/M/L only on an explicit verify/undo (`InsightsStore.applyEffectiveConfidence`), never on a hygiene drop. Folder UI in `FindingViews.kt` (`AiVerdictCard`, `AiSecondOpinionBanner`); photo overlay in `PhotoScanScreen.kt` (parallel, `effectiveFindings` transform); Settings toggle (`aiSecondOpinionEnabled`, default on, capability-gated) + a one-time, user-initiated model download (`OnDeviceVerifier.download`) in `Sheets.kt`. **NETWORK:** inference is on-device; the app declares **no INTERNET permission** (verified in the merged manifest — only the AICore `BIND_SERVICE` IPC + WorkManager's permissions appear); the only network is the one-time model provisioning performed by the AICore OS service, triggered solely by an explicit "Set up on-device AI" tap. Detection stays the engine's. Tests: `AIVerifierTest` (raise-only mapping exhaustive, coherence guard, sanitize/fence, contentKey, JSON parse) + `AiOverlayStateTest` (up-rank into counts, never-lower, drop-reverts).

### 2.14 Anonymous usage telemetry (TelemetryDeck — the ONE network exception)

- **What it is:** anonymous feature-usage counts (TelemetryDeck; free ≤50K events/month) — anonymous, and always on. This is the single exception to invariant §7.1, and it is engineered so that content leakage is a **type error**, not a policy:
  - All sends route through the `Telemetry` enum (`Utilities/Telemetry.swift`) — a choke point whose API has a **closed event enum** (`Telemetry.Event`) and **typed parameters** (`Telemetry.Param`: bucketed counts + booleans). There is deliberately no String-typed parameter, so file names, paths, finding values, masked shapes, OCR text, and engine error messages *cannot be expressed*. Never add one.
  - Counts are **bucketed** — never exact. An exact count builds a precise dossier of a user's private-data footprint and is a high-entropy value; a range preserves the insight without it. Two tiers (risk tracks rarity — small counts are common and safe to report finely, large counts are rare and stay coarse): **behavioral** (files/photos scanned) is fine at the bottom (exact 0–5) and extends through large-folder ranges up to `100000+` so power users are still distinguishable for performance work; **sensitive** (findings, high-risk) is deliberately coarser (`0/1/2/3-5/6-10/11-25/26-100/100+`) — the value is "0 vs 1 vs a few vs many", never an exact SSN count. Both tiers have an unbounded catch-all top so no exact tail value escapes. `Telemetry.Bucket.behavioral/sensitive`; pinned by `TelemetryBucketTests`.
  - Events (the complete set): `App.launched`, `Scan.folder.completed`, `Scan.photo.completed`, `Findings.revealUsed`, `AI.secondOpinionUsed`, `Report.exported`, `Scan.error` (event only — no message).
  - **Categorical params** ride a single sealed `Param.choice(Choice)` case (still no String case): `aiCapability` (why AI is/isn't available — an explicit `AICap` map of `AICapability`, never its localized `.explanation`), `scanDuration` (wall-clock bucket, never ms), `topBand` (strongest confidence present; `none` = clean scan), and `detectorsEnabled` (a coarse `FractionBucket` — all/most/half/few/minimal/none — of how many detectors are enabled; config posture, never the exact toggle combination). Plus bools/counts: `firstLaunch`/`firstScan` (activation funnel), `medium`/`low` finding counts (sensitive tier, alongside `high`), AI direction counts `aiUpRanked`/`aiDownRanked`/`aiUnchanged` (aggregate only — is AI suppressing false positives or catching under-scored risk), coarse file-type **presence** flags `scannedImages/Pdf/Document/Spreadsheet/Code` (from extension → `FileCategory` on-device; presence only, never per-type counts — a count would map footprint→type), and `distinctValidatorTypes` (see below).
  - **Detection breadth, not identity:** `distinctValidatorTypes` is a **sensitive-tier bucketed count** of how many distinct validators fired in a scan — the *breadth* of detection, never *which* validators. We deliberately do NOT emit a per-validator token: one signal per fired validator, bound to the persistent install id, would let the backend reconstruct the exact **set** of sensitive-data categories a device holds (a content-derived footprint) — flagged HIGH by the telemetry privacy audit and removed. A bucketed breadth count reveals "found one vs a few vs many kinds" without naming any category. Full capture table: `docs/telemetry.md`.
- **Dormant by default:** the App ID comes from Info.plist key `TelemetryDeckAppID`, resolved from build setting `TELEMETRY_DECK_APP_ID_IOS`. That setting defaults to **empty** in the committed `ios/Config/Base.xcconfig`, so local/CI/fork builds never initialize the SDK and **no connection is ever attempted**. A real App ID is injected only via a **gitignored** `ios/Config/Local.xcconfig` (see `Local.xcconfig.example`) or `xcodebuild … TELEMETRY_DECK_APP_ID_IOS=<uuid>` — so it never enters version control. DEBUG builds use TelemetryDeck test mode; unit/UI tests never send (XCTest detection + `-noTelemetry` launch arg).
  - **Android configuration** mirrors this: the App ID resolves in order from `-PtelemetryDeckAppId=<uuid>`, then `~/.gradle/gradle.properties` (user-global, outside the repo), then the **gitignored** `android/telemetry.properties` (template: `android/telemetry.properties.example`) — the counterpart of `ios/Config/Local.xcconfig`. It is deliberately NOT `android/gradle.properties`, which is tracked and would commit the key. The template's placeholder UUID resolves to empty, so copying the template without editing it leaves the build dormant rather than pointing at a nonexistent TelemetryDeck app. Every configure logs `Telemetry: DORMANT` or `Telemetry: ENABLED` so an artifact's posture is never silent. `TelemetryContentSafetyTest` pins the gitignore entry, the placeholder-neutralization, and that no real UUID is committed.
- **Anonymity:** the per-install user identifier is `sha256(identifierForVendor + salt)`. The **salt is a fixed committed constant** (`Telemetry.userSalt`) — not a secret (baked into the binary, never transmitted; only the resulting hash leaves the device) — and makes the identifier app-specific (defeats cross-app correlation of the raw IDFV hash) while keeping per-device identity stable (unique-user/retention counts intact). ⚠️ It must never change post-launch (would reset all user metrics). TelemetryDeck stores no IP addresses and does no cross-app tracking. Settings shows a disclosure row (active/not-active + what is and isn't collected).
- iOS: `Utilities/Telemetry.swift`; SPM package in `ios/project.yml`. **Android: DONE** — `Telemetry.kt` + `com.telemetrydeck:kotlin-sdk`, same events, parameter keys and bucket boundaries (ported test-for-test as `TelemetryBucketTest`), so one dashboard compares platforms. Android differences, all deliberate: the App ID arrives as a manifest `meta-data` placeholder from the **empty-by-default** Gradle property `telemetryDeckAppId` (inject with `-PtelemetryDeckAppId=<uuid>`; never committed) rather than an xcconfig; the AAR's auto-start `ContentProvider` is **removed** in the manifest so `Telemetry.configure()` is the only thing that can start the SDK (otherwise "no App ID" would not mean "no SDK"); `INTERNET` is declared explicitly — the AAR would add it transitively regardless, so the app's own manifest states the decision, and `ACCESS_NETWORK_STATE` stays removed; the salt is a **different** committed constant (separate install-id spaces); `App.launched` is emitted from `ScanViewModel` once the engine's validator list and persisted settings resolve (iOS gets both synchronously in `App.init`) and is guarded to fire once per process, since `onCreate` re-runs on every configuration change; and `aiDownRanked` is always 0 because Android's verdict model is raise-only — sent anyway so the parameter set matches iOS and a non-zero value would visibly mean the invariant broke. Verified on-device: a default build creates **no** `telemetrydeck*` files and shows no SDK activity, while an injected-ID build does. `TelemetryContentSafetyTest` pins the no-free-form-string API shape and both dormancy gates (mutation-tested).

---

## 3. Architecture map (where each concern lives)

| Concern | iOS | Android |
|---|---|---|
| gomobile bridge (JSON facades) | `DocumentFinder.swift`, `Scanner` in `ScanModels.swift` | `Bridge.kt` (`DocumentFinder`, `Scanner`) |
| Data models (Finding, FileFindings, FoundDocument, SkippedFile, enums) | `ScanModels.swift` | `ScanModels.kt` |
| State / flow | `ScanViewModel.swift` (`@Published`) | `ScanViewModel.kt` (`StateFlow`) |
| Settings model + persistence | `ScanSettings.swift` (`UserDefaults`) | `SettingsStore.kt` (`DataStore`) — persists theme + scan settings (detectors/subfolders/hidden/hide-low/remember-folder/save-history) + last tree URI |
| Navigation (Android) | `NavigationStack` + `.sheet` | `Navigation.kt` (`Routes`) + navigation-compose `NavHost` inside the drawer — one back stack; system/predictive back works everywhere |
| Status colors (Android) | SwiftUI semantic colors | `Theme.kt` `FerretStatusColors` via `CompositionLocal` — theme-aware confidence/success colors (WCAG contrast, light+dark) |
| Grouping/sorting logic (pure, testable) | `DocumentGrouping.swift`, `FindingsOrganizer.swift` | `DocumentOrganizer.kt`, `FindingsOrganizer.kt` (`FileCategory` + `containsInsensitive` shared) |
| Results filtering (Android) — deep-links + Findings/Files modes | *(bespoke drill-downs in `DashboardView`)* | `AllResultsFilter.kt` — `ResultsFilter`/`FileHealthFilter` + pure `ResultsFilterer` |
| Insights history (persistent, dedup, trend math) | `InsightsStore.swift` (JSON in Application Support; Swift computed props) | `InsightsStore.kt` — pure `InsightsMath` (dedup/trend/stats/200-cap) + `InsightsJson` + file store (`noBackupFilesDir`) |
| Screens | `ContentView`, `FileFindingsView`/`FindingViews`, `AllFindingsView`, `SettingsView`, `SkippedFilesView`, `DashboardView`, `InsightsView` | `MainActivity.kt`, `FindingViews.kt`, `Sheets.kt`, `DashboardScreen.kt`, `InsightsScreen.kt` |
| File access (platform-specific) | `FolderPicker.swift`, `FileMaterializer.swift` | `SafImporter.kt` |
| Charts | Swift Charts (`InsightsView`) | Compose `Canvas` trend chart (`InsightsScreen.kt`) — no charting dependency |
| Theme | `AppTheme` in `ScanModels.swift` + `preferredColorScheme` | `Theme.kt` + `SettingsStore` |

Navigation models differ idiomatically: iOS = `NavigationStack` + `.sheet` + toolbar menus; Android = navigation-compose `NavHost` inside a `ModalNavigationDrawer` (`Navigation.kt`). Both are single-back-stack models, so the system/predictive back gesture pops in-app hierarchy on every screen. This difference is **acceptable**; the *feature surfaces* must match. Android UX conventions are documented in `docs/android-design-guide.md`, with the July-2026 HCI audit + its resolution in `docs/android-ux-audit-2026-07.md`.

---

## 4. Actions on the user's files — deliberately absent

The app **reads and reports**. It never modifies, moves, or deletes a user's
files, and no file content leaves the device (§7.1). The only files it writes are
its own: the scratch copies it materializes in order to scan (deleted immediately
after use) and the masked report the user explicitly exports.

That is an architectural property, not an omission to be patched around: every
privacy invariant in §7 assumes the scan is read-only. Any change that would
write to, share, or remove a user's file has to be designed against §7 first.

---

## 5. UI/feature PARITY — the alignment contract

**Rule: any user-facing feature added to one app must be added to the other in the
same release, and behave identically (same options, same wording, same worst-first
ordering, same masked-by-default safety).** Navigation *idiom* may differ per
platform; the *feature surface* may not.

### Open gap (Android trails iOS) — NOT yet ported

- **[MED] All Findings is read-only on Android.** iOS's `AllFindingsView` is, in its own words, "the app's single ACTIONABLE findings surface": each row **expands in place** to reveal its value and show the on-device AI second opinion, plus toolbar **Reveal All / Hide All** and **"Double-check revealed with AI"** (scoped to the files with a revealed value). Android's `AllFindingsScreen` (`Sheets.kt`) only *navigates* — tapping a row drills into `FileFindingsScreen`, which is where reveal and AI live.

  This is a missing **shortcut**, not a missing capability: Android's per-file screen has the full reveal + AI surface (`FindingViews.kt` `FileFindingsScreen` takes `onReveal`/`aiAvailable`/`aiVerdicts`/`onVerifyAi`), and a finding row already deep-links to the exact finding via `focusFindingId`. So the user can do everything — it just costs a drill-in per finding, where iOS acts in place.

  Porting notes for whoever picks this up: reveal and AI are **per-file** operations under the hood (materialize one file / judge one file's findings), so each row must route its actions keyed by that finding's `filePath`, exactly as iOS does. Mind the reveal lifecycle: iOS tracks `revealedIDs` per *finding* even though `revealValues` materializes a whole file, so revealing one row must not uncover its neighbours in the same file. Whatever ships must keep the §7.2 invariants (values re-masked on leave/background; export stays masked-only) and must NOT weaken `FlatFindingRow`'s current guarantee — see `MaskedByDefaultUiTest`, which asserts that row never references `matchText`; an in-place reveal changes that contract deliberately and the test must be updated in the same change, not deleted.

- **[LOW] The photo location line is iOS only.** After a device scan, iOS Home says how many of the photos checked store where they were taken and lists them (§2.11). Android's device scan has no counterpart.

  Porting notes: keep the decision in the engine, as iOS does (§7.3). Read the photo's position, write it into a one-pixel JPEG's GPS tags, scan that file with the `METADATA` check only, and count the photo when a `GPS` finding comes back at the current report level; do not decide in Kotlin what is a location. On Android 10 and later the location in a library photo is hidden from an app unless it holds `ACCESS_MEDIA_LOCATION` and asks for the original (`MediaStore.setRequireOriginal`). The manifest does not declare that permission today, so adding it is a decision for the Android owner, not a detail of the port. The result is a count and a list, never findings, and no coordinate is kept or shown.

### Known gaps (Android trailed the newer iOS) — ALL PORTED
Ranked as they were found. Every item **in this list** is now **DONE**; the
resolution is noted inline. (See git history on the `android-parity-features` work
for the diffs.) "ALL PORTED" describes this historical batch only — for anything
still outstanding, see **Open gap** above.

1. ~~**[HIGH] Persist scan settings.**~~ **DONE.** `SettingsStore.kt` persists theme + detector selection (`stringSetPreferencesKey("scan_disabled_checks")`) + subfolders + hidden + hide-low-confidence + the "remember last folder" opt-in; `ScanViewModel` seeds `ScanSettings` from it and writes on change. Cold-start/rotation reset fixed.
2. ~~**[MED] "Not yet scanned" tap.**~~ **DONE.** Tapping an unscanned document now shows `NotYetScannedScreen` (`FindingViews.kt`) with a "Scan now" button (kicks off `scanContents()`; a spinner while detecting). Routed in `MainActivity.kt` when `detailPath` has a matching document but no findings yet — the branch above swaps in `FileFindingsScreen` once the scan fills them in. Mirrors iOS `NotYetScannedView`.
3. ~~**[MED] Document-list search / group-by / sort-by.**~~ **DONE.** Ported `DocumentGrouping.swift` → `DocumentOrganizer.kt` (`FileCategory`, `DocGroupMode` none/File type/Findings, `DocSortMode` Name/Largest/Most findings, case+diacritic-insensitive search via `containsInsensitive`). `MainActivity.kt` adds a top-bar `DocumentOrganizeMenu` (filled icon when organized; Findings group / Most-findings sort gated on `hasScanned`), a search field, and a sectioned `LazyColumn`.
4. ~~**[MED] Finding-level All Findings.**~~ **DONE.** Ported `FindingsOrganizer.swift` → `FindingsOrganizer.kt` (`FlatFinding` flatten + group by confidence/data type/file type/file/verdict + sort + "type OR file name" search). `AllFindingsScreen` (`Sheets.kt`) reworked from file-level rows to per-finding rows with a group/sort menu, search, colored-dot/icon section headers, and drill-in to the file detail.
5. ~~**[LOW] Stable per-finding `ordinal`.**~~ **DONE.** `Finding.ordinal` added (`ScanModels.kt`), assigned from the engine's deterministic order in `Bridge.kt` decode (new `mapObjectsIndexed`, before the display sort) and folded into `id` (`"$ordinal|$validator|$type|$line|$masked"`). `FindingViews.kt` now keys the LazyColumn on `it.id` directly (the positional `index|id` workaround is gone). Matches iOS.
6. ~~**[LOW] Skipped grouped by reason.**~~ **DONE.** `SkippedFilesScreen` (`Sheets.kt`) now groups by reason (reasons sorted, files name-sorted within), each header `"<reason> · <count>"`, with an intro footnote and a friendly empty state. Mirrors iOS `SkippedFilesView`.
7. ~~**[LOW] Detector subtitles in Settings.**~~ **DONE.** `ValidatorLabels` (`ScanModels.kt`) gained a `description(id)` (ported from iOS `CheckInfo.friendly` subtitles); the detector `ToggleRow` (`Sheets.kt`) renders it as a subtitle.
8. ~~**[LOW] Reveal loading indicator.**~~ **DONE.** `ScanUiState.revealingPaths` tracks in-flight reveal re-scans (`ScanViewModel.revealValues`/`maskValues`); `FileFindingsScreen` shows a `CircularProgressIndicator` on the reveal toggle (and disables it) while fetching raw values, matching iOS `isRevealing`. (Explicit "Refresh file list" remains an iOS-only menu affordance; the Android drawer re-runs a find on folder re-pick and on settings change — no functional gap, only a missing shortcut.)

### Recently reconciled (both directions) — now at parity
- ~~**"Remember last folder" (opt-in, default off).**~~ **DONE both sides.** Android's privacy-first opt-in (persistable SAF grant, re-enumerate on launch, no auto content scan) is matched on iOS with a security-scoped **bookmark** (`URL.bookmarkData(.withSecurityScope)`) persisted only when on and deleted on opt-out. See [docs/ios-sensitive-data-lifecycle-parity.md](docs/ios-sensitive-data-lifecycle-parity.md).
- ~~**Dashboard + Insights.**~~ **DONE both sides** (§2.11, §2.12). iOS added them first (`DashboardView`/`InsightsView`/`InsightsStore`); Android ported them idiomatically (Material 3 full pages from the drawer, a Compose-`Canvas` trend chart instead of Swift Charts, JSON history in `noBackupFilesDir`). The dedup/trend/stat math (`InsightsMath`) and threat thresholds match iOS; only masked shapes + counts are persisted. **Note:** iOS shipped these without updating this SPEC — §2.11/§2.12 were added during the Android port. Keep the SPEC current when either app changes.
- ~~**Export scan report (PDF/CSV).**~~ **DONE both sides.** iOS `ReportGenerator.swift` (PDF+CSV to the share sheet); Android ported it as pure `ReportBuilder.kt` (CSV text + a structured PDF model) + `ReportExporter.kt` (native `android.graphics.pdf.PdfDocument` rendering + a SAF `CreateDocument` save via `openOutputStream(uri, "wt")`), with a PDF/CSV format chooser in the Dashboard + All Results toolbars. **Masked-only** on both platforms: the exporter reads only `Finding.masked`/titles/band labels/line numbers — never `matchText`/`contextBefore`/`contextAfter` — regardless of on-screen reveal state (invariant §7.2). Android additionally guards every CSV cell against spreadsheet formula injection (CWE-1236: a leading `= + - @` is prefixed with `'`), since a scanned filename reaches the report verbatim.
- ~~**Quick Actions (app-icon shortcuts).**~~ **DONE both sides.** iOS `UIApplicationShortcutItem`; Android dynamic `ShortcutManagerCompat` (`AppShortcuts.kt`): "Scan a folder" / "Dashboard" / "Insights". The launch intent carries **only a route token** (nothing sensitive); `MainActivity` (launchMode `singleTop` + `onNewIntent`) routes it once into the NavHost and strips the extra so a config-change recreation can't re-navigate.
- ~~**Home landing + last-scanned timestamp.**~~ **DONE both sides** (§2.0). iOS `HomeView` (of the tab shell); Android `HomeLandingScreen.kt` as the NavHost start destination while **keeping the drawer** (idiom). Same concepts: two risk cards (Latest scan / Overall), a launch pad (Folder; Photos gated "Coming soon" until photo/OCR), and a Recent Scans list with relative timestamps. Derivation is a pure, unit-tested `HomeLandingData`; the landing reads only persisted Insights history (masked shapes + counts) so its **Overall** number equals the Insights **Active Findings** tile. The old file list is now `Routes.FILES`; the reset/back-stack anchors moved to `Routes.LANDING`.
- ~~**2026-07 security review (both platforms).**~~ **DONE both sides.** An external review round was verified independently per platform. iOS + the shared Go facade were fixed in code (`mobile-shared/`: named-return panic guard so a recovered panic returns a JSON error not `""`; `maskValue` now masks all runes except a small shape-separator allowlist, closing a symbol-leak for symbol-dense secrets — both apps consume this). The Android half was captured in `docs/android-security-findings-2026-07.md` and remediated on branch `android-security-findings-2026-07`: A-1/A-5 SAF path-traversal containment (`SafImporter.safe`/`.contains`), A-2 exported-`EXTRA_ROUTE` allowlist (`AppShortcuts.sanitizeRoute`), A-3 fail-loud decode (`Scanner.scanOrNull` — an undecodable engine response is surfaced as an access error, never read as "clean"), A-4 `data_extraction_rules.xml` (excludes app data from cloud/adb backup **and** D2D transfer), A-6 corrected the `InsightsStore` invariant wording (masked shapes + counts persisted; file/folder *names* — never contents — retained, bounded to app-private/no-backup/no-transfer storage). 10 regression tests in `SecurityFindingsTest.kt`.

- ~~**Masked value in the aggregated findings row.**~~ **DONE.** iOS's All Findings row renders the shape-preserving mask under each finding title; Android's `FlatFindingRow` (`Sheets.kt`) showed only type + file/line, so masked-by-default was invisible until you drilled into a file. Android now renders `Finding.masked` (monospace, middle-ellipsized) on its own line, matching iOS. That list has **no** reveal affordance — reveal is per-finding inside a file, where the `showMatch=true` re-scan happens — so `masked` is the only value it can ever show. `MaskedByDefaultUiTest.kt` pins both halves of the contract (this row never references `matchText`; the per-file row's rendering uses are all gated on `revealed`).

### Product decision to make (do not auto-decide)
- **Android "Remove"** drops a file from the scan session; iOS has no delete. After the per-file materialize→scan→delete rework there is **no persistent cache copy** to remove — the engine's transient copy is already deleted after each scan — so "Remove" only removes the document from the current session list (a rescan re-lists it). Either (a) keep it on Android as housekeeping but reword the confirm dialog (`MainActivity.kt`) to match this reality, or (b) drop it for strict parity. Escalate to product.

### Things that are correctly platform-specific (leave alone)
- File access (security-scoped URL + materializer vs SAF + cache mirror).
- Navigation idiom (NavigationStack/sheets vs drawer/pages).
- Material You dynamic color (Android only).

---

## 6. Testing

- **Go facade**: `mobile-shared/*_test.go` run in this module with `go test ./mobile-shared/` (the Go job in `tests-apple.yml` runs them on every PR). Engine-level tests belong upstream.
- **iOS**: `xcodebuild ... test` — unit (`DocumentFinderTests`, `ScannerTests`, `DocumentOrganizerTests`, `FindingsOrganizerTests`, `DuplicateFindingsTests`, `MaskValuesTests`, `RealDocScanTests`) + UI (`NavigationUITests`, `RevealUITests`, `GroupingUITests`, `AllFindingsUITests`, `DashboardDrillInUITests`, `PhotoScanUITests`). `RevealUITests` can be timing-flaky (reveal re-scan latency); re-run before treating as a real failure. `PhotoScanUITests` drives the photo flow via the DEBUG `-seedPhotos` hook (§2.10) — the system PhotosPicker is out-of-process and can't be UI-driven — and guards the regression where completing a photo scan must show results, not tear the sheet down to Home.
- **Android**: run with `./gradlew :app:testDebugUnitTest` (207 unit tests). `AIVerifierTest.kt` + `AiOverlayStateTest.kt` pin the on-device AI second opinion (§2.13): the RAISE-ONLY mapping (exhaustively — no assessment on any engine band ever lowers it), the coherence guard (a judgment whose reason contradicts its direction → UNSURE), the injection fence (`sanitize` strips control/newline/separator chars + caps length), the content-key cache identity, JSON verdict parsing (unknown/malformed → null, JSON-in-text tolerated, coherence applied), and the overlay's effect on state (a HIGH_RISK verdict raises the effective band + counts, LIKELY_TEST never lowers, dropping a verdict reverts to the engine band, the finding count is never changed). `PhotoScannerTest.kt` pins the photo/OCR pure helpers — the `photo:<FNV-1a>` content identity matches the iOS `stableHash` reference values byte-for-byte (so the same image dedups identically cross-platform), distinct text yields distinct identities, and the session OCR cache is length-sensitive, cap-bounded (oldest-evicted), and cleared on wipe. `FileHealthTiersTest.kt` pins the four-tier File Health accessors — the invariant that `filesWithHigh + filesWithFindingsNoHigh == filesWithHits` (the red high-risk and orange other-findings segments partition the files-with-hits set exactly, no double-count/gap), including the hide-low-confidence case. `HomeLandingDataTest.kt` covers the Home-landing derivation (recent-scans dedup/newest-per-location/cap-3, Overall == Insights active-findings parity, `ThreatLevel.from` count priority, shared `relativeTime` buckets, and the risk-donut segment math: proportional/contiguous arcs, zero-band omission, ring closure under float rounding). `TelemetryBucketTest.kt` is a port of the iOS `TelemetryBucketTests` (same probes, same expected strings) so both platforms are pinned to ONE bucketing contract: counts are coarsened before they could be sent, the tier is a property of the KEY so a call site cannot pick the finer scale for a sensitive count, and no exact large count escapes (probed to `Int.MAX_VALUE`). `TelemetryContentSafetyTest.kt` pins the two properties that make telemetry acceptable in a tool that reads private files: the API cannot express scan content (no `Param`/`Choice` subclass may declare a `String`; the entire producible value space is enumerated and asserted small, short and free of path/file/secret shapes), and the SDK is dormant by default (exactly one `TelemetryDeck.start()`, behind the App-ID gate; the AAR's auto-start provider stays removed; no real App ID in the build script). Both were mutation-tested — adding a String param, dropping the App-ID gate, and restoring the auto-start provider each fail. `ManifestPermissionsTest.kt` + `MaskedByDefaultUiTest.kt` are **source-reading** guards for contracts that no other test can fail: the manifest's permission posture (POST_NOTIFICATIONS and MANAGE_EXTERNAL_STORAGE stay declared; INTERNET / ACCESS_NETWORK_STATE stay `tools:node="remove"`d — permission lines have been lost in a merge twice) and the masked-by-default rendering contract (the aggregated All-Results findings row binds `masked` and never references `matchText`, since that list has no reveal affordance; the per-file row's rendering uses of `matchText` are all gated on `revealed`). `QuickScanTest.kt` covers the Quick-Scan model — the safety-critical `ScanSource.DirectPath.deletable == false` invariant (a real-user-file source is never routed through a delete path), the Deep-scan opt-in defaulting off, and the preset/resolution value contracts (the SAF seed-URI construction uses `android.net.Uri`, so it is verified in instrumented tests, not the JVM set). `ReportBuilderTest.kt` covers the export formatter — most importantly the masked-only invariant (a finding carrying a raw value must never emit it) plus the CSV columns/escaping/formula-injection guard and the PDF model. `FindingKeyTest.kt` (LazyColumn key uniqueness — now that `Finding.id` folds in `ordinal`), `RememberFolderTest.kt` (remember-last-folder privacy contract), `DocumentOrganizerTest.kt` + `FindingsOrganizerTest.kt` + `DuplicateFindingsTest.kt` (Kotlin ports of the iOS organizer/duplicate tests, same fixtures + assertions), `InsightsStoreTest.kt` (dedup across rescans of a folder, per-folder new-count, trend cumulative math, 200-cap oldest-first, JSON round-trip, and the trend chart's `axisTicks` "nice" Y-axis math — zero-based, uniformly-spaced, 1/2/5×10ⁿ ceiling ≥ max, never empty), `ResultsFiltererTest.kt` (finding-level type/confidence/verdict narrowing + file-health filters clean/hide-clean/high-risk/with-findings + worst-first order + search). Real `org.json` is on the unit-test classpath (`testImplementation("org.json:json")`) because the `android.jar` stub is non-functional under JVM tests. The Scanner-driven half of the iOS `DuplicateFindingsTests` needs the Go engine, so it lives upstream / in instrumented tests, not the JVM unit set (§6 engine note).
- **When adding a feature to one platform, add its test to both.**

---

## 7. Invariants an AI must never break

1. **Never send anything off-device.** No network calls, no analytics that transmit content, no telemetry of scanned data. The on-device AI second opinion (§2.13) uses `SystemLanguageModel.default` only — which runs fully on-device — and MUST NEVER use `PrivateCloudComputeLanguageModel` (network-bound). Finding values passed to the model are treated as untrusted (sanitized + fenced against prompt injection). The **one sanctioned network exception is anonymous usage telemetry** (§2.14 — TelemetryDeck): event names + coarse bucketed counts only, routed exclusively through the `Telemetry` choke point whose API is *structurally incapable* of carrying content (closed event enum; typed parameters with no free-form string case — file names, paths, finding values, masked shapes, OCR text, and error messages cannot be expressed). It is dormant (SDK never initialized, no connection attempted) unless a release build injects an App ID. Never add another network path, and never add a String-typed parameter to `Telemetry`.
2. **Masked by default.** Raw values only behind an explicit Reveal. A raw value is only copyable to the clipboard *after* an explicit Reveal, and copied values get a configurable pasteboard expiry (§2.8) so they don't linger. Revealed values are wiped from memory on leave / when the app leaves active, and never persisted; every value-revealing sheet/cover carries an opaque privacy cover for the app-switcher snapshot. The AI second opinion also needs revealed values, so it too is on-demand, in-memory only, and cleared on re-mask. **Exported reports (PDF/CSV) are masked-only, always** — the generator reads only masked shapes/titles/band labels/line numbers, never raw match text or its surrounding context, independent of current reveal state.
3. **Don't reimplement detection in Swift/Kotlin.** All detection/confidence/validator logic is the Go engine's. The **one** allowed exception is the on-device AI second opinion (§2.13): an *advisory post-processor over the engine's findings* that may **adjust a finding's DISPLAYED confidence** — down for test/placeholder data, up for clearly high-risk values — but never creates or hides a finding, and every adjustment carries a plain-language reason. The engine's original confidence + verdict are always preserved on the finding and shown alongside ("Engine: … — always kept"). The adjusted (effective) confidence flows into both the dashboard and the persisted Insights H/M/L split so the two stay consistent, and is reversible (per-finding + per-scan Undo); it never changes finding **counts** or dedup identity (confidence is excluded from the signature), and the raw AI *verdict objects* themselves are never persisted — only the resulting effective band is written into the record.
4. **Never commit engine code to this repo.** No `internal/`, no `pkg/`, no engine sources. The engine is a pinned, compile-time, one-way dependency (§8); capability changes go **upstream** in ferret-scan — contact the developers.
5. **Keep the two apps at feature parity** (§5).
6. **The scan stays read-only** — the app never writes to, shares, or removes a user's file (§4).

---

## 8. Engine dependency (an ordinary pinned Go module)

**No engine code lives in this repo.** ferret-scan is a normal versioned Go module
dependency: this repo is its own module (`go.mod`, `github.com/awslabs/ferret-scan-mobile`)
and `mobile-shared/` imports the engine's **public** `pkg/scan`. `scripts/bind.sh`
runs `gomobile bind ./mobile-shared` directly on this module, producing
`build-ios/Mobile.xcframework` / `android/libs/mobile.aar`.

**The pin is `go.mod` + `go.sum`.** `go mod verify` (the `verify` target on both
Makefiles, gating `framework`/`project`/`aar`) checks every dependency's contents
against the recorded hashes, so a substituted engine fails the build. The version
is also the single source of provenance: the Android `build.gradle.kts` and the iOS
"Inject Engine SHA" preBuildScript both parse the `ferret-scan/v2` requirement out
of `go.mod` for the About screen, so what is displayed can never disagree with what
was linked.

**To adopt a newer engine:** `go get github.com/awslabs/ferret-scan/v2@<tag-or-sha>`,
then rebuild. Nothing else to update.

**History — why this used to be an injected build.** `mobile-shared/` needed the
engine's file-scan capability from ferret-scan's **`internal/`** packages, and Go
forbids importing another module's `internal/`. So `bind.sh` cloned a pinned engine
commit into `.engine/`, copied `mobile-shared/*.go` in as that module's `mobile`
package, and bound from there — with `engine.lock` plus
`scripts/check-engine-lock.sh` standing in for what the module system does natively.
Upstream then exposed the public `pkg/scan` (`ScanFile`, `CheckNames`,
`CanProcessFile`, `Explain`-driven rationale/verdict), and engine commit `aed0678`
added the last missing piece — a match's surrounding text
(`Finding.ContextBefore`/`ContextAfter`), which the on-device AI second opinion
needs and which we requested in
[`docs/upstream-request-pkg-scan-context.md`](docs/upstream-request-pkg-scan-context.md).
That retired `.engine/`, `engine.lock` and `check-engine-lock.sh` entirely.

Two things the migration must keep, both easy to lose:
- **`mobile-shared/`'s Go package is still `mobile`.** gomobile derives the bound
  class from the package name, so the apps' `com.awslabs.ferretscan.gomobile.mobile.Mobile`
  (and the Swift equivalent) is unchanged. Renaming the package renames the bound API.
- **The deterministic finding sort in `scan.go`.** `pkg/scan` makes no ordering
  promise, and mobile derives a finding's identity partly from its ordinal, so that
  stable sort is the only thing holding identity put across a reveal re-scan.
  `mobile-shared/context_test.go` guards the context plumbing for the same reason.

**Any engine capability change still goes upstream**; contact the ferret-scan
developers, never fork the engine here.
