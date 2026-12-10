<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ferret Scan Mobile — Feature Matrix

> **Audience:** product planning. This is the source of truth for what ships.
> Everything here runs entirely on-device (no accounts, no backend) unless
> explicitly noted.

## Feature Matrix

### Scanning & Discovery

| Feature                                                       | Notes                                        |
| ------------------------------------------------------------- | -------------------------------------------- |
| Scan files and folders recursively                            |                                              |
| Include/exclude subfolders and hidden files                   |                                              |
| Per-detector toggles (enable/disable validators)              |                                              |
| All-detectors-disabled guard (refuses the scan)               | Empty list would else "run all"              |
| Remember folders (several; default on)                        | Scan My Device covers every remembered folder |
| Refresh file list with delta banner ("3 new, 1 removed")      |                                              |
| Photo/OCR scan (text in images via OS Vision/ML Kit)          | Photos of IDs, screenshots, receipts (both)  |
| Photo locations (which photos store where they were taken)    | Device scan; a count and the pictures (iOS)  |
| Camera location (is the camera still adding one, and the fix) | Device scan; on the scan details screen (iOS) |
| Scan details (what was scanned, what was not checked)         | Device scan; one row on Home opens it (iOS)  |

### Results & Insights

| Feature                                                          | Notes                                      |
| ---------------------------------------------------------------- | ------------------------------------------ |
| Per-file findings with confidence chips                          |                                            |
| Finding detail: masked value, line, verdict, rationale           |                                            |
| Reveal raw values on demand (eye toggle)                         |                                            |
| On-device AI second opinion (raise-only; may up-rank risk)       | iOS 26+ capable devices; engine value kept |
| All Findings browser (group by confidence/type/file/verdict)     |                                            |
| Skipped files grouped by reason                                  |                                            |
| Fail-loud partial results (unreadable file ≠ clean)              | Unreadable file ≠ clean; partial banner    |
| Coverage caveat on verdict (narrowed scan disclosed)             | "Scanned with N of M detectors …"          |
| Save scan history (privacy opt-out, default on)                  | Independent of anonymous telemetry         |
| Dashboard (AV-style: threat gauge, stat tiles, breakdown)        |                                            |
| Dashboard drill-down (clickable tiles, sorted, filtered lists)   |                                            |
| Persistent Insights (deduplicated history across scans)          |                                            |
| Risk Trend chart (active-findings line + new-per-scan over time) |                                            |
| All-Time Breakdown, selectable by Type / Risk / Location         | Deduplicated findings, grouped (iOS)       |
| Grouped Scan History (flat / by week / by month, collapsible)    | Keeps long history navigable               |
| Export scan report (PDF/CSV summary, no raw values)              | On-device generation                       |

### UX & Engagement

| Feature                                                           | Notes                                                                 |
| ----------------------------------------------------------------- | --------------------------------------------------------------------- |
| Home shell + persistent Home landing                              | Risk cards, launch pad, recent scans; Android keeps drawer nav (§2.0) |
| Appearance: System / Light / Dark (applies app-wide incl. sheets) | Window-level override; System reverts correctly                       |
| App icon badge (finding count or green check)                     |                                                                       |
| Scan scheduling reminder (local notification)                     | "You haven't scanned in 2 weeks"                                      |
| Home-screen widget (last scan status + count)                     |                                                                       |
| Pull-to-refresh on document list                                  |                                                                       |
| Quick Actions (long-press app icon shortcuts)                     | "Scan Last Folder" / "Open Dashboard"                                 |
| Last scanned timestamp on home screen                             |                                                                       |
| Copy a finding's value (long-press; raw only after Reveal)        | Masked when hidden, real value when revealed                          |
| Clipboard auto-clear (Never / 30s / 1m / 2m, default 1m)          | Copied values expire off the pasteboard (iOS)                         |

### Privacy & Security

| Property                                                        |
| --------------------------------------------------------------- |
| On-device only (no network for scanning)                        |
| Masked by default (raw values only via explicit Reveal)         |
| Temp copies deleted immediately after scan                      |
| Revealed values re-masked on leave / when app leaves active     |
| Session-end scratch wipe                                        |
| Screen-capture protection (FLAG_SECURE / app-switcher blur)     |
| Opaque privacy cover on every value-revealing sheet/cover (iOS) |
| Clipboard auto-expiry for copied values (configurable)          |
| No file content in persisted settings/history                   |
| Scratch copies excluded from backup                             |

---

## Implementation status

| Feature                                                          | Status                      | Where                                                                                                                                                                                                           |
| ---------------------------------------------------------------- | --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Recursive scan + subfolders/hidden toggles                       | ✅ Shipped (both platforms) | SPEC §2, `ScanSettings`                                                                                                                                                                                         |
| Per-detector toggles                                             | ✅ Shipped (both platforms) | `ScanSettings`, `SettingsStore`                                                                                                                                                                                 |
| Remember folders                                                 | ✅ Shipped (both platforms) | `ScanSettings`, `SettingsStore`                                                                                                                                                                                 |
| Per-file findings + confidence chips                             | ✅ Shipped (both platforms) | `FindingViews`, `FileFindingsView`                                                                                                                                                                              |
| Reveal raw values on demand                                      | ✅ Shipped (both platforms) | `ScanViewModel`                                                                                                                                                                                                 |
| All Findings browser (group/sort/search)                         | ✅ Shipped (iOS)            | `AllFindingsView.swift`                                                                                                                                                                                         |
| Skipped files grouped by reason                                  | ✅ Shipped (iOS)            | `SkippedFilesView.swift`                                                                                                                                                                                        |
| Dashboard + drill-downs                                          | ✅ Shipped (iOS)            | `DashboardView.swift`                                                                                                                                                                                           |
| Persistent Insights + active-findings trend + All-Time Breakdown | ✅ Shipped (both platforms) | `InsightsStore.swift`/`InsightsView.swift`; `InsightsStore.kt`/`InsightsScreen.kt` (active-findings line, Type/Risk/Location breakdown, 1000-cap, non-destructive load)                                         |
| Grouped Scan History (flat / week / month)                       | ✅ Shipped (both platforms) | `InsightsView.swift`; `InsightsScreen.kt`/`InsightsMath`                                                                                                                                                        |
| Home shell + persistent Home landing                             | ✅ Shipped (both platforms) | `RootTabView.swift`/`HomeView.swift`; `HomeLandingScreen.kt`/`MainActivity.kt` (Android keeps the drawer — SPEC §2.0 — with a real Home landing as the start destination: risk cards, launch pad, recent scans) |
| Photo / OCR scan (Vision, on-device)                             | ✅ Shipped (both platforms) | `PhotoOCRScanner.swift`, `PhotoScanView`; `PhotoScanner.kt`/`PhotoScanCache.kt`/`PhotoScanScreen.kt` (ML Kit bundled, network perms stripped, AI overlay deferred to #15)                                        |
| Photo locations (the count and the pictures)                     | ✅ Shipped (iOS)            | `PhotoLocation.swift`, `PhotoLocationViews.swift`, `DeviceScanCoordinator.PhotoOutcome`, `PhotoLibraryAccess.thumbnail` (the engine's `METADATA` check decides; no finding, no coordinate and no copy of a photo kept) |
| Camera location (what the camera is probably doing, and steps)   | ✅ Shipped (iOS)            | `CameraLocation.swift` (the rule and the words, unit-tested), `Platform/LocationServicesSwitch.swift` (the device's Location Services switch; no permission asked), `PhotoOCRScanner.swift` (the newest camera photos) |
| Scan details (Home's row and the screen it opens)                | ✅ Shipped (iOS)            | `ScanDetails.swift` (what the row and the screen say, unit-tested), `Components/ScanDetailsView.swift`, `HomeView.swift`, `DeviceScanCoordinator.swift`                                                          |
| On-device AI second opinion (Foundation Models)                  | ✅ Shipped (both platforms) | `FindingVerifier.swift`; `AIVerifier.kt`/`OnDeviceVerifier.kt` (ML Kit GenAI Prompt → Gemini Nano via AICore; capability-gated, raise-only pure transform, no INTERNET perm)                                     |
| Appearance System/Light/Dark (window-level)                      | ✅ Shipped (iOS)            | `FerretScanApp.swift` (WindowStyleApplier)                                                                                                                                                                      |
| Refresh file list with delta banner                              | ✅ Shipped (both platforms) | `ScanViewModel`/`ContentView`; `ScanViewModel.kt`/`MainActivity.kt`                                                                                                                                             |
| Export scan report (PDF/CSV)                                     | ✅ Shipped (both platforms) | `ReportGenerator.swift`; `ReportBuilder.kt`/`ReportExporter.kt` (masked-only, PdfDocument + SAF CreateDocument, CSV formula-injection guarded)                                                                  |
| App icon badge                                                   | ✅ Shipped (iOS)            | `NotificationManager.swift`                                                                                                                                                                                     |
| Scan scheduling reminder                                         | ✅ Shipped (iOS)            | `NotificationManager.swift`, `ScanSettings`                                                                                                                                                                     |
| Home-screen widget                                               | ✅ Shipped (both platforms) | `FerretScanWidget/`; `ScanWidget.kt` (Jetpack Glance, responsive; reads the app-private Insights snapshot; refreshed via `updateAll` on scan/reset; aggregates only)                                             |
| Pull-to-refresh                                                  | ✅ Shipped (both platforms) | `ContentView.swift`; `MainActivity.kt` (`PullToRefreshBox`)                                                                                                                                                     |
| Quick Actions (app icon shortcuts)                               | ✅ Shipped (both platforms) | `FerretScanApp.swift`; `AppShortcuts.kt`/`MainActivity.kt` (dynamic `ShortcutManagerCompat`: Scan a folder / Dashboard / Insights)                                                                              |
| Last scanned timestamp                                           | ✅ Shipped (both platforms) | `ContentView.swift` (SummaryHeader); `HomeLandingScreen.kt` (relative time per recent-scan row, derived from Insights records — matches iOS `.relative`)                                                        |
| Copy finding value (raw after Reveal)                            | ✅ Shipped (both platforms) | `FindingViews.swift`; `FindingViews.kt`/`SecureClipboard.kt`                                                                                                                                                    |
| Clipboard auto-clear setting                                     | ✅ Shipped (both platforms) | `SecureClipboard`; `SecureClipboard.kt`/`SettingsStore.kt`                                                                                                                                                      |
| About/legal footer (Terms, Privacy, Licenses, Version, Share)    | ✅ Shipped (iOS)            | `AboutView.swift` (in-app text; offline)                                                                                                                                                                        |
| Telemetry (anonymous, always on)                                 | ✅ Shipped (iOS)            | `Utilities/Telemetry.swift`                                                                                                                                                                                     |
| Privacy hardening (temp cleanup, re-mask, screen protection)     | ✅ Shipped (both platforms) | `FileMaterializer`, `ContentView`                                                                                                                                                                               |

## Feature glossary

Each feature explained, grouped by section.

### About: Scanning & Discovery

**Scan files and folders recursively**
Walk an entire directory tree and identify every file the engine can process.
The user picks a folder once; the app handles the rest. This is the core action
of the app — everything else builds on top of it.

**Include/exclude subfolders and hidden files**
Settings toggles that control whether the recursive walk descends into
subdirectories and whether it includes dot-prefixed (hidden) files. Lets users
scope a scan to just the top-level folder or include everything.

**Per-detector toggles**
The engine ships multiple validators (SSN, credit card, email, secrets, etc.).
Users can turn individual detectors on or off in Settings. Stored as an opt-out
set so new validators added in engine updates are enabled by default.

**Remember folders**
On by default on both platforms. Every folder the user picks is remembered (an iOS
security-scoped bookmark, an Android persistable SAF grant), listed in Settings with
a remove control, and covered by Scan My Device; the most recent one is re-opened on
launch. Turning it off forgets every folder and releases every standing access grant.

**Refresh file list with delta banner**
Re-enumerate the current folder to pick up new, removed, or renamed files. A
non-blocking banner shows what changed since the last enumeration ("3 new,
1 removed") so users know what is different without re-scanning everything.
On iOS it is not offered for a device scan's results: listing the folders again
would drop the photo rows from the list. The device scan lists and scans both.

**Photo / OCR scan** — shipped both platforms
Pick photos (screenshots, photos of documents/IDs) and extract their text
on-device (iOS: Vision; Android: **ML Kit Text Recognition v2**, bundled model),
then run the engine's validators over the extracted text — catching sensitive
data in non-text formats like a JPEG of a passport or a screenshot of a
dashboard. Each photo's text is written to its own protected scratch file,
scanned, and deleted (same materialize → scan → delete lifecycle as file scans);
nothing leaves the device. Findings dedup by a content-hash identity so distinct
photos never collide and re-scanning the same image dedups. Reveal works with the
low-confidence filter honored, and (like iOS's `guard sceneActive`) drops raw
values if the app backgrounds mid-reveal. Entered from Home's "Photos" tile. iOS:
`PhotoScanView.swift`, `PhotoOCRScanner.swift`. Android: `PhotoScanScreen.kt`,
`PhotoScanner.kt`, `PhotoScanCache.kt` — the ML Kit bundled model runs fully
offline and its transitively-declared network permissions are stripped from the
manifest, so the app ships with no network permission. The on-device AI second
opinion overlay is deferred to backlog #15 (the folder scan shipped without it too).

**Scan details** — shipped iOS
After a device scan, Home shows the Review button, one line of counts ("3 high-risk
files · 1412 clean") and one row, "Scan details". The row says in amber how much the
scan could not check and whether the settings changed since ("2 files and 37 photos
not checked · settings changed"), so a partial scan never reads as a complete one;
with nothing missed it says what was checked. It opens a screen with four sections:
what was scanned (the files and the places they were in, the photos, the files left
out, when it finished), what was not checked (each gap with its reason and, where
there is one, the list behind it), the photos that store a location, and the
settings the scan ran with. When a setting changed since the scan, the screen names
it with both values ("You changed Report from High risk only to Everything after
this scan. Scan again to apply it.") above a Scan again button. Home used to stack
all of this as up to five lines of small text under Review.
The Scan tab shows the same results and says the same: its risk banner carries that
sentence, and the button in its results bar reads Scan again and starts the device
scan on Home. A device scan's results are scanned again by the device scan only,
because a pass from the Scan tab reads the files and not the photos.
iOS: `ScanDetails.swift`, `Components/ScanDetailsView.swift`, `ContentView.swift`.
Android: not ported (SPEC §5, open gap).

**Photo locations** — shipped iOS
A device scan also says how many of the photos it checked store where they were
taken ("143 of 200 photos store where they were taken") and the scan details screen
shows them as a grid of pictures, each with the day it was taken; tapping one opens
the photo. A
library photo has no name, so the picture is what says which photo it is. The app
keeps no copy: the list asks the photo library for each picture as it comes on
screen. A photo that also has findings stays hidden there until the user asks to see
it, as on the other photo screens. Every photo the scan could open is asked, with
text or without, HEIC included. The app
reads the photo's position (the place Photos has for it, else the GPS tags in its
file) and hands it to the engine as a one-pixel JPEG carrying nothing else, in a
protected scratch file deleted right after; the engine's `METADATA` check decides
whether it is a location, so the detector switch and the report level apply. A count
and a list only: no finding is created, nothing is added to the totals or to
Insights, and no coordinate is kept or shown. Not on the manual Scan Photos sheet:
the system picker can leave a photo's location out before handing the photo over.
iOS: `PhotoLocation.swift`, `PhotoLocationViews.swift`,
`DeviceScanCoordinator.PhotoOutcome`. Android: not ported (SPEC §5, open gap).

**Camera location** — shipped iOS
When photos store a location, the scan details screen also says what the camera is
probably doing with new photos. iOS gives an app no way to read the Camera's own
location setting, so two other things are read: the ten newest camera photos the scan
opened (photos whose file names a camera, which leaves out screenshots and most saved
pictures) and whether Location Services is on for the device. With the switch off the
screen says as a fact that the camera does not add a location. Otherwise it says the
camera "is probably still adding", "may still be adding" or "has probably stopped
adding" a location, with the count it read that from ("8 of your 10 newest camera
photos store one."). While the camera is probably still adding it, the screen gives
Apple's steps for stopping it (Settings, Privacy & Security, Location Services,
Camera, Never). The steps for sending a photo without its location and for removing it
from a photo show whenever photos have one. The app asks for no location permission
and never asks where the device is. Nothing here is a finding and nothing is stored.
iOS: `CameraLocation.swift`, `Platform/LocationServicesSwitch.swift`. Android: not
ported (SPEC §5, open gap).

### About: Results & Insights

**Per-file findings with confidence chips**
After scanning, each file row shows its status: Clean (green checkmark) or
colored chips indicating the count of High / Medium / Low confidence findings.
Provides an at-a-glance risk summary without opening each file.

**Finding detail: masked value, line, assessment, rationale**
Tap a finding to see: a shape-preserving masked version of the value (safe to
show), where the value is, the engine's **Assessment** (Likely real /
Likely test / Uncertain — unknown tokens collapse to "Uncertain", never a raw
engine string), and a plain-language rationale explaining why it was flagged.
The confidence badge shows the band only (High / Medium / Low) — the internal
numeric score is intentionally not surfaced to users.

"Where the value is" is the line number for a value in the file's text. On iOS and
macOS a value in the file's own details (document properties, a photo's Exif) reads
**Found in: File details**, and a value in a picture or other file stored inside a
document reads **Found in: Embedded picture image1.jpg**, the name the picture has
inside the document. Android shows a line number for every finding.

**Reveal raw values on demand**
An eye toggle that re-scans the file with raw-value extraction enabled and
shows the actual sensitive value in place of the mask. Requires explicit user
action. Values are re-masked when leaving the screen or backgrounding the app.

**On-device AI second opinion** — iOS 26+ capable devices
When reviewing revealed findings — on **both** a folder-scan file and a scanned
photo — "Double-check with AI" asks Apple's on-device model (Foundation Models,
`SystemLanguageModel.default`) for a second opinion on each flagged value, judged
**one value per model call** (a single-object schema run with bounded concurrency,
not a batch array). The AI is **advisory** and **raise-only**: it can **up-rank**
a finding's displayed confidence for a clearly high-risk value, but it **never
lowers the band**. A "likely test / placeholder" opinion is surfaced as an
advisory flag (no band, count, or Insights change) — so a confident-but-wrong
model can never hide a genuine finding. It never creates or hides a finding, and
every opinion shows a plain-language reason (its own words; an echo of the
scanner's rationale is detected and dropped). It judges context, not structural
validity (the engine owns that). The engine's original confidence + verdict are
always preserved and shown ("Engine: … — always kept"). An up-rank flows into both
the dashboard (counts / threat gauge / File Health) and the persisted Insights
history so they stay in sync, and is reversible per-finding and per-scan; it never
changes finding counts. Runs entirely on-device (never Private Cloud Compute); the
raw AI verdicts are in-memory only, never persisted, cleared on re-mask. A value
the model fails or abstains on is shown honestly as "not checked" (never silently
cleared), with a Retry. Finding values are treated as untrusted and sanitized/
fenced against prompt injection. Offered only
where the OS + device + setting allow — same binary everywhere, decided at
runtime; Settings explains why it's unavailable.
**Android: shipped** — the same raise-only advisory flow on both folder and photo
findings, backed by the **ML Kit GenAI Prompt API → Gemini Nano via AICore**
(`AIVerifier.kt`/`OnDeviceVerifier.kt`), available on the small minority of 2024+
flagship devices that have it (capable Samsung devices included, via Google's
AICore; gated at runtime, never a device list). The Android overlay is a **pure
display transform** — the engine findings are never mutated, so a stale or dropped
verdict can only ever raise, never lower. Inference is on-device; the app ships
**no INTERNET permission**, and the one-time Gemini Nano model download is an
explicit, user-initiated action performed by the AICore OS service (not the app).

**All Findings browser**
An aggregate view of every finding across the entire scan. Supports grouping
(by confidence, data type, file type, file, verdict) and sorting (highest
confidence, data type, file name, line number) plus text search across finding
type and file name.

**Skipped files grouped by reason**
Shows files the engine cannot scan, grouped by the reason (e.g. "Unsupported
file type", "Binary file", "Empty file"). Reasons come from the engine so they
stay in sync with what it actually supports.

**Dashboard**
An AV-style (antivirus-inspired) overview of the current scan session. Shows a
threat-level gauge (arc from green to red), stat tiles (files scanned, total
findings, high risk, clean files), a findings-by-type breakdown with
proportional bars, and a file-health stacked bar.

**Dashboard drill-down**
Every element on the dashboard is tappable. Tiles push into sorted, filterable
file lists; type rows push into findings of that type; file-health segments
push into the corresponding file subset. Each drill-down list offers a sort
picker and every row drills further into per-file findings.

**Persistent Insights**
A view that persists scan history across app restarts (capped at 1000 records).
Deduplicates findings per folder — rescanning the same folder only counts
genuinely new findings. Summary tiles: **Active Findings** (raw findings across
the latest scan of every location — the same number as Home's "Overall" card and
the app badge), **All-Time Total** (deduplicated findings across all history),
**New (Last Scan)**, and **Scans Completed**. The two headline numbers are
disambiguated inline so "active now" is never confused with "all-time". The
Scan History list can be grouped flat / by week / by month (collapsible periods)
so a long history stays navigable.

**Risk Trend chart**
A Swift Charts time-series graph in the Insights view. X-axis is scan events
(date/time); the blue line shows **active findings across all locations** as of
each scan — it rises when a new/worse location is scanned and **falls** when a
location is re-scanned and comes back cleaner (the honest risk-over-time signal,
not a cumulative total that only grows); orange bars show how many findings were
new in each scan. The live "N active" total sits in the chart header.

**Export scan report**
Generate a PDF or CSV summary of the current scan results on-device. Contains
file names, finding types, confidence levels, and line numbers but never raw
values. On iOS and macOS a value that is not on a line of text is placed in
words (the file's details, or the embedded picture it is in). Useful for
handing proof to a compliance lead or archiving a scan.

### About: UX & Engagement

**Home shell + Home landing** — both platforms
The app opens on a persistent **Home** landing. iOS presents it as one of a
3-tab shell (Home / Scan / Insights); **Android keeps its drawer navigation**
(intentional platform idiom — SPEC §2.0) with the Home landing as the NavHost
**start destination**. Home shows two risk cards — **Latest scan** (taps into
that scan's detail) and **Overall / active findings** (taps to Insights) — each
headed by a proportional H/M/L **risk donut** (animated ring split by band
share, total + threat icon in the center; both platforms) — a launch pad
("Scan Something": Quick-Scan preset tiles for Downloads / Camera, a generic
Folder tile, and Photos), and a Recent Scans list. Settings
lives in Home's top bar. Cross-area moves are one tap; after a folder scan the
user lands on the Dashboard (auto-opens only for a user-initiated content scan
from the file list, never unexpectedly from a background rescan). The Android
landing reads entirely from persisted Insights history (masked shapes + counts),
so its "Overall" number always equals the Insights **Active Findings** tile. On
Android the **Photos** launch tile is present but disabled ("Coming soon") until
photo/OCR ships (backlog #14). iOS: `RootTabView.swift`, `HomeView.swift`;
Android: `HomeLandingScreen.kt` (+ pure `HomeLandingData`), `MainActivity.kt`.

**Quick Scan presets + Deep-scan opt-in** — Android
The Home launch pad offers one-tap **Downloads** and **Camera** tiles (plus a
generic **Folder** tile). By default a preset opens the SAF folder picker
**seeded at that location** (`EXTRA_INITIAL_URI`) — no new permission; the user
still grants access explicitly. Android blocks SAF from granting the *Downloads
root*, so by default the user grants a subfolder there (an OS limit, not ours).
To scan a **whole** public folder — including the Downloads root — the user can
turn on **Deep scan** in Settings (**off by default**): it guides them to the
system All-files-access screen (`MANAGE_EXTERNAL_STORAGE`), and once granted the
presets walk the real folder in place. Scanning stays on-device and
masked-by-default, and **real user files are only ever read — never copied to
the cache, modified, moved, or deleted** (the byte-copy/delete mirror paths are
hard-gated on a SAF source; a direct filesystem source can't reach them, and
`SafImporter.contains` refuses any path outside the scratch mirror). Opt-in
intent and the OS grant are tracked and shown separately, so the app never
claims coverage it doesn't have. This is Android's **only** broad permission and
is never requested without explicit opt-in. iOS has no equivalent — its
security-scoped folder URL already yields a real path. `QuickScan.kt`,
`MainActivity.kt`, `Sheets.kt` (Deep-scan Settings row), `AndroidManifest.xml`.

**Appearance (System / Light / Dark)**
A segmented control in Settings. Applied at the **window level**
(`overrideUserInterfaceStyle`) so it cascades to every sheet and cover uniformly
and reverts to System correctly — SwiftUI's `preferredColorScheme` could not do
either reliably from a sheet. iOS: `WindowStyleApplier` in `FerretScanApp.swift`.

**App icon badge**
After a scan, update the app icon badge with the current active-findings count
(or show a green check for zero). It reflects the same number as Home's "Overall"
card and the widget. Provides glanceable reassurance without opening the app.

**Scan scheduling reminder**
A local notification ("You haven't scanned in a while") that fires if the user
has not completed a scan within a configurable interval (7/14/30 days). Builds
scanning habit. No network — uses the OS local notification scheduler only.
iOS: `UNTimeIntervalNotificationTrigger` anchored on a `lastScanDate` UserDefault.
Android: a WorkManager one-shot (`ScanReminder.kt`) — persisted, reboot-surviving,
inexact — gated on the Android 13+ `POST_NOTIFICATIONS` runtime grant, anchored on
a dedicated `last_scan_millis` bumped by EVERY completed scan (independent of
findings and of the save-history opt-out). The notification copy is static and
never names a file, folder, or finding.

**Home-screen widget**
An iOS widget / Android app widget showing last-scan status, date, and finding
count at a glance on the home screen. Tapping it opens the app. Low effort,
high engagement — keeps the app top-of-mind.
iOS: `FerretScanWidget/` (WidgetKit; small/medium/large; App Group snapshot).
Android: `ScanWidget.kt` (Jetpack Glance; one responsive layout covering the
small/medium/large sizes). No App Group needed — the widget process reads the
app-private Insights snapshot (`noBackupFilesDir/scan_history.json`) via the pure
`InsightsMath.widgetSnapshot`, refreshed with `updateAll` on scan completion and
history reset (the analog of iOS `WidgetCenter.reloadAllTimelines`). Renders
aggregates only — counts, "N locations", and finding TYPE names — never a folder
name, path, or masked value. Tapping opens the Home landing.

**Pull-to-refresh on document list**
Standard swipe-down gesture on the document list to re-enumerate the folder and
refresh file statuses. Triggers the same full refresh as the toolbar "Refresh
file list" action but via the native platform pull gesture (`.refreshable` on
iOS, `PullToRefreshBox` on Android). On iOS the gesture does nothing for a device
scan's results: listing the folders again would drop the photo rows from the list.

**Quick Actions (long-press app icon shortcuts)**
Long-pressing the app icon on the home screen shows shortcuts that deep-link
into the app. iOS uses `UIApplicationShortcutItem` ("Scan Last Folder",
"Dashboard"). Android uses dynamic `ShortcutManagerCompat` shortcuts — "Scan a
folder" (opens the folder picker), "Dashboard", and "Insights" — carrying only a
route token in the launch intent (nothing sensitive), routed once into the
NavHost via a single-top intent + `onNewIntent`. Registered at launch.

**Last scanned timestamp on home screen** — both platforms
A relative time label ("just now", "3h ago", "2d ago") shown per recent-scan row
on the Home landing. Gives users glanceable confidence that their scan is fresh
without opening the dashboard or Insights. iOS uses `Text(date, style: .relative)`;
Android uses a shared `relativeTime()` (`TimeFormat.kt`) — the same coarse buckets
the Insights history already used — reading `ScanRecord.dateMillis` from the
persisted Insights records (no separate timestamp store; the landing shows a
"last scanned" only when there is a corresponding recent scan, matching iOS).

**Copy a finding's value to clipboard**
Long-press the value row in a finding's detail for a copy action. It copies the
**real value** when it's currently revealed ("Copy Value"), or the masked shape
when it isn't ("Copy Masked Value") — the raw value is only ever copyable after
an explicit Reveal, preserving masked-by-default. Copies route through
`SecureClipboard`, which honors the **Clear clipboard after** setting (below).
iOS: `FindingViews.swift` / `PhotoScanView.swift`; Android: `ClipboardManager`.

**Clear clipboard after (auto-expire copied values)**
A Settings → Privacy control (Never / 30s / 1min / 2min, default 1 min). When a
finding value is copied, iOS is given a native pasteboard **expiration date** so
the value is dropped after the interval — a copied raw secret doesn't linger
where other apps or Universal Clipboard can read it. "Never" keeps the classic
behavior (until overwritten). iOS: `SecureClipboard` + `UIPasteboard`
`.expirationDate`.

### About: Privacy & Security

**On-device only**
The scanning engine runs entirely on-device. No file content, paths, or findings
are ever transmitted over the network. The app declares no network entitlements
for scanning.

**Masked by default**
Raw sensitive values are never shown unless the user explicitly taps the Reveal
toggle. All UI surfaces (findings list, All Findings browser, dashboard) show
only shape-preserving masks (e.g. "\***\*-**-6789" for an SSN).

**Temp copies deleted immediately after scan**
When the engine needs a filesystem path (for iCloud placeholders on iOS or SAF
URIs on Android), the app materializes one file at a time, scans it, and
deletes the copy in a finally/defer block before moving to the next. Peak
on-disk plaintext is approximately one file.

**Revealed values re-masked on leave/background**
When the user leaves the findings detail screen or the app goes to background,
revealed raw matchText values are stripped from in-memory state. They are not
retained for the session — re-reveal requires re-scanning that single file.

**Session-end scratch wipe**
On ViewModel teardown (onCleared/deinit) and when the app enters the background
(ON_STOP / scenePhase), the scratch directory is wiped. On launch, any stale
scratch directories left by a prior crash are purged before any scan begins.

**Screen-capture protection**
Android sets FLAG_SECURE app-wide so scan results and revealed values cannot be
screenshotted or captured in the app-switcher thumbnail. iOS blurs the UI on
scenePhase inactive/background to prevent the recents thumbnail from showing
sensitive data.

**No file content in persisted settings/history**
UserDefaults / DataStore / the Insights JSON store only contain settings values,
validator IDs, finding signatures (type + line + masked shape), and folder
pointers. Never raw file content, never raw matchText, never full file paths
to user documents (except the folder bookmark pointer, which is a reference,
not content).

**Scratch copies excluded from backup**
Temporary/scratch directories are marked with isExcludedFromBackup (iOS) or use
noBackupFilesDir (Android) so materialized file copies are never included in
iCloud/Google backups, even if the app is killed before cleanup runs.
