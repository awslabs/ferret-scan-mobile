<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ferret Scan Mobile — Feature Matrix

> **Audience:** product planning. This is the source of truth for what ships in
> each tier. Both tiers run entirely on-device (no accounts, no backend) unless
> explicitly noted.

---

## Tier definitions

|                | **Basic**                                    | **Enhanced**                                   |
| -------------- | -------------------------------------------- | ---------------------------------------------- |
| **Philosophy** | Find the problem. Make it visible.           | Fix it, automate it, prove it.                 |
| **Network**    | None (except anonymous telemetry)            | None (except optional cloud folder connectors) |
| **Telemetry**  | Anonymous, always on (types, counts, errors) | Same, with opt-out                             |
| **Platform**   | TelemetryDeck (free up to 50K events/month)  | Same                                           |

---

## Feature Matrix

### Scanning & Discovery

| Feature                                                       | Basic | Enhanced | Notes                                        |
| ------------------------------------------------------------- | ----- | -------- | -------------------------------------------- |
| Scan files and folders recursively                            | ✅    | ✅       |                                              |
| Include/exclude subfolders and hidden files                   | ✅    | ✅       |                                              |
| Per-detector toggles (enable/disable validators)              | ✅    | ✅       |                                              |
| All-detectors-disabled guard (refuses the scan)               | ✅    | ✅       | Empty list would else "run all"              |
| Remember last folder (opt-in, default off)                    | ✅    | ✅       |                                              |
| Refresh file list with delta banner ("3 new, 1 removed")      | ✅    | ✅       |                                              |
| Photo/OCR scan (text in images via OS Vision/ML Kit)          | ✅    | ✅       | Photos of IDs, screenshots, receipts (both)  |
| Scan-on-share (share-sheet / Open In target for single files) |       | ✅       |                                              |
| Differential scan (skip unchanged files by hash/mtime)        |       | ✅       | Large-folder performance                     |
| Continuous scanning + local notifications                     |       | ✅       | Folder watch with user-set cadence           |
| Cloud folder connectors (iCloud Drive path, Google Drive)     |       | ✅       | Download-then-scan; no content leaves device |

### Results & Insights

| Feature                                                          | Basic | Enhanced | Notes                                      |
| ---------------------------------------------------------------- | ----- | -------- | ------------------------------------------ |
| Per-file findings with confidence chips                          | ✅    | ✅       |                                            |
| Finding detail: masked value, line, verdict, rationale           | ✅    | ✅       |                                            |
| Reveal raw values on demand (eye toggle)                         | ✅    | ✅       |                                            |
| On-device AI second opinion (raise-only; may up-rank risk)       | ✅    | ✅       | iOS 26+ capable devices; engine value kept |
| All Findings browser (group by confidence/type/file/verdict)     | ✅    | ✅       |                                            |
| Skipped files grouped by reason                                  | ✅    | ✅       |                                            |
| Fail-loud partial results (unreadable file ≠ clean)              | ✅    | ✅       | Unreadable file ≠ clean; partial banner    |
| Coverage caveat on verdict (narrowed scan disclosed)             | ✅    | ✅       | "Scanned with N of M detectors …"          |
| Save scan history (privacy opt-out, default on)                  | ✅    | ✅       | Independent of anonymous telemetry         |
| Dashboard (AV-style: threat gauge, stat tiles, breakdown)        | ✅    | ✅       |                                            |
| Dashboard drill-down (clickable tiles, sorted, filtered lists)   | ✅    | ✅       |                                            |
| Persistent Insights (deduplicated history across scans)          | ✅    | ✅       |                                            |
| Risk Trend chart (active-findings line + new-per-scan over time) | ✅    | ✅       |                                            |
| All-Time Breakdown, selectable by Type / Risk / Location         | ✅    | ✅       | Deduplicated findings, grouped (iOS)       |
| Grouped Scan History (flat / by week / by month, collapsible)    | ✅    | ✅       | Keeps long history navigable               |
| Export scan report (PDF/CSV summary, no raw values)              | ✅    | ✅       | On-device generation                       |
| Scan history export (Insights to JSON/CSV for audit trails)      |       | ✅       | Compliance artifact                        |

### Remediation & Actions

| Feature                                                     | Basic | Enhanced | Notes                                |
| ----------------------------------------------------------- | ----- | -------- | ------------------------------------ |
| Redaction (format-preserving, simple, synthetic strategies) |       | ✅       | docx, pdf, images with EXIF stripped |
| Preview redacted document before committing                 |       | ✅       |                                      |
| Batch redact with review queue (approve/reject per finding) |       | ✅       |                                      |
| Retain, delete, or swap original with redacted copy         |       | ✅       |                                      |
| Send/share redacted copy (AirDrop, Mail, OneDrive, etc.)    |       | ✅       | Original never leaves device         |
| Delete originals (explicit user action)                     |       | ✅       | Distinct from cache-mirror cleanup   |
| Quarantine mode (move high-risk files to encrypted holding) |       | ✅       | User restores or deletes from app    |

### Suppression

| Feature                                               | Basic | Enhanced | Notes                            |
| ----------------------------------------------------- | ----- | -------- | -------------------------------- |
| Per-file suppression                                  |       | ✅       | "I know about this file"         |
| Per-finding suppression (with user note/reason)       |       | ✅       | "This is a test card number"     |
| Per-validator suppression for a path/folder           |       | ✅       | "Suppress all SSN in test-data/" |
| Suppression expiry (30/60/90 days, forces re-review)  |       | ✅       |                                  |
| View all suppressed items                             |       | ✅       |                                  |
| Suppressed findings excluded from stats but auditable |       | ✅       |                                  |

### UX & Engagement

| Feature                                                           | Basic | Enhanced | Notes                                                                 |
| ----------------------------------------------------------------- | ----- | -------- | --------------------------------------------------------------------- |
| Home shell + persistent Home landing                              | ✅    | ✅       | Risk cards, launch pad, recent scans; Android keeps drawer nav (§2.0) |
| Appearance: System / Light / Dark (applies app-wide incl. sheets) | ✅    | ✅       | Window-level override; System reverts correctly                       |
| App icon badge (finding count or green check)                     | ✅    | ✅       |                                                                       |
| Scan scheduling reminder (local notification)                     | ✅    | ✅       | "You haven't scanned in 2 weeks"                                      |
| Home-screen widget (last scan status + count)                     | ✅    | ✅       |                                                                       |
| Pull-to-refresh on document list                                  | ✅    | ✅       |                                                                       |
| Quick Actions (long-press app icon shortcuts)                     | ✅    | ✅       | "Scan Last Folder" / "Open Dashboard"                                 |
| Last scanned timestamp on home screen                             | ✅    | ✅       |                                                                       |
| Copy a finding's value (long-press; raw only after Reveal)        | ✅    | ✅       | Masked when hidden, real value when revealed                          |
| Clipboard auto-clear (Never / 30s / 1m / 2m, default 1m)          | ✅    | ✅       | Copied values expire off the pasteboard (iOS)                         |
| Secure viewer (read-only, no copy/paste/screenshot)               |       | ✅       | For viewing source files with findings                                |
| Telemetry opt-out                                                 |       | ✅       | Basic always on (anonymous); Enhanced can disable                     |

### Privacy & Security (both tiers)

| Property                                                        | Basic | Enhanced |
| --------------------------------------------------------------- | ----- | -------- |
| On-device only (no network for scanning)                        | ✅    | ✅       |
| Masked by default (raw values only via explicit Reveal)         | ✅    | ✅       |
| Temp copies deleted immediately after scan                      | ✅    | ✅       |
| Revealed values re-masked on leave / when app leaves active     | ✅    | ✅       |
| Session-end scratch wipe                                        | ✅    | ✅       |
| Screen-capture protection (FLAG_SECURE / app-switcher blur)     | ✅    | ✅       |
| Opaque privacy cover on every value-revealing sheet/cover (iOS) | ✅    | ✅       |
| Clipboard auto-expiry for copied values (configurable)          | ✅    | ✅       |
| No file content in persisted settings/history                   | ✅    | ✅       |
| Scratch copies excluded from backup                             | ✅    | ✅       |

---

## Implementation status

| Feature                                                          | Tier     | Status                      | Where                                                                                                                                                                                                           |
| ---------------------------------------------------------------- | -------- | --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Recursive scan + subfolders/hidden toggles                       | Basic    | ✅ Shipped (both platforms) | SPEC §2, `ScanSettings`                                                                                                                                                                                         |
| Per-detector toggles                                             | Basic    | ✅ Shipped (both platforms) | `ScanSettings`, `SettingsStore`                                                                                                                                                                                 |
| Remember last folder                                             | Basic    | ✅ Shipped (both platforms) | `ScanSettings`, `SettingsStore`                                                                                                                                                                                 |
| Per-file findings + confidence chips                             | Basic    | ✅ Shipped (both platforms) | `FindingViews`, `FileFindingsView`                                                                                                                                                                              |
| Reveal raw values on demand                                      | Basic    | ✅ Shipped (both platforms) | `ScanViewModel`                                                                                                                                                                                                 |
| All Findings browser (group/sort/search)                         | Basic    | ✅ Shipped (iOS)            | `AllFindingsView.swift`                                                                                                                                                                                         |
| Skipped files grouped by reason                                  | Basic    | ✅ Shipped (iOS)            | `SkippedFilesView.swift`                                                                                                                                                                                        |
| Dashboard + drill-downs                                          | Basic    | ✅ Shipped (iOS)            | `DashboardView.swift`                                                                                                                                                                                           |
| Persistent Insights + active-findings trend + All-Time Breakdown | Basic    | ✅ Shipped (both platforms) | `InsightsStore.swift`/`InsightsView.swift`; `InsightsStore.kt`/`InsightsScreen.kt` (active-findings line, Type/Risk/Location breakdown, 1000-cap, non-destructive load)                                         |
| Grouped Scan History (flat / week / month)                       | Basic    | ✅ Shipped (both platforms) | `InsightsView.swift`; `InsightsScreen.kt`/`InsightsMath`                                                                                                                                                        |
| Home shell + persistent Home landing                             | Basic    | ✅ Shipped (both platforms) | `RootTabView.swift`/`HomeView.swift`; `HomeLandingScreen.kt`/`MainActivity.kt` (Android keeps the drawer — SPEC §2.0 — with a real Home landing as the start destination: risk cards, launch pad, recent scans) |
| Photo / OCR scan (Vision, on-device)                             | Basic    | ✅ Shipped (both platforms) | `PhotoOCRScanner.swift`, `PhotoScanView`; `PhotoScanner.kt`/`PhotoScanCache.kt`/`PhotoScanScreen.kt` (ML Kit bundled, network perms stripped, AI overlay deferred to #15)                                        |
| On-device AI second opinion (Foundation Models)                  | Basic    | ✅ Shipped (both platforms) | `FindingVerifier.swift`; `AIVerifier.kt`/`OnDeviceVerifier.kt` (ML Kit GenAI Prompt → Gemini Nano via AICore; capability-gated, raise-only pure transform, no INTERNET perm)                                     |
| Appearance System/Light/Dark (window-level)                      | Basic    | ✅ Shipped (iOS)            | `FerretScanApp.swift` (WindowStyleApplier)                                                                                                                                                                      |
| Refresh file list with delta banner                              | Basic    | ✅ Shipped (both platforms) | `ScanViewModel`/`ContentView`; `ScanViewModel.kt`/`MainActivity.kt`                                                                                                                                             |
| Export scan report (PDF/CSV)                                     | Basic    | ✅ Shipped (both platforms) | `ReportGenerator.swift`; `ReportBuilder.kt`/`ReportExporter.kt` (masked-only, PdfDocument + SAF CreateDocument, CSV formula-injection guarded)                                                                  |
| App icon badge                                                   | Basic    | ✅ Shipped (iOS)            | `NotificationManager.swift`                                                                                                                                                                                     |
| Scan scheduling reminder                                         | Basic    | ✅ Shipped (iOS)            | `NotificationManager.swift`, `ScanSettings`                                                                                                                                                                     |
| Home-screen widget                                               | Basic    | ✅ Shipped (both platforms) | `FerretScanWidget/`; `ScanWidget.kt` (Jetpack Glance, responsive; reads the app-private Insights snapshot; refreshed via `updateAll` on scan/reset; aggregates only)                                             |
| Pull-to-refresh                                                  | Basic    | ✅ Shipped (both platforms) | `ContentView.swift`; `MainActivity.kt` (`PullToRefreshBox`)                                                                                                                                                     |
| Quick Actions (app icon shortcuts)                               | Basic    | ✅ Shipped (both platforms) | `FerretScanApp.swift`; `AppShortcuts.kt`/`MainActivity.kt` (dynamic `ShortcutManagerCompat`: Scan a folder / Dashboard / Insights)                                                                              |
| Last scanned timestamp                                           | Basic    | ✅ Shipped (both platforms) | `ContentView.swift` (SummaryHeader); `HomeLandingScreen.kt` (relative time per recent-scan row, derived from Insights records — matches iOS `.relative`)                                                        |
| Copy finding value (raw after Reveal)                            | Basic    | ✅ Shipped (both platforms) | `FindingViews.swift`; `FindingViews.kt`/`SecureClipboard.kt`                                                                                                                                                    |
| Clipboard auto-clear setting                                     | Basic    | ✅ Shipped (both platforms) | `SecureClipboard`; `SecureClipboard.kt`/`SettingsStore.kt`                                                                                                                                                      |
| About/legal footer (Terms, Privacy, Licenses, Version, Share)    | Basic    | ✅ Shipped (iOS)            | `AboutView.swift` (in-app text; offline)                                                                                                                                                                        |
| Telemetry (anonymous, always on)                                 | Basic    | ✅ Shipped (iOS)            | `Utilities/Telemetry.swift`                                                                                                                                                                                     |
| Scan-on-share (share-sheet / Open In)                            | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Differential scan (skip unchanged files)                         | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Continuous scanning + notifications                              | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| OCR scan (text in images)                                        | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Photo scan by date / whole-library (This week/month/year, All)   | Enhanced | Not started                 | Requires PhotoKit full-library access (`PHAsset`/`PHFetchOptions`); Basic stays on the permission-free `PhotosPicker`. See glossary.                                                                            |
| Cloud folder connectors                                          | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Scan history export (JSON/CSV)                                   | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Redaction / Send / Delete                                        | Enhanced | Designed, not shipped       | SPEC S4, `paid-features-wip` branch                                                                                                                                                                             |
| Batch redact with review queue                                   | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Quarantine mode                                                  | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Suppression (per-file, per-finding, per-validator, expiry)       | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Secure viewer                                                    | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Telemetry opt-out                                                | Enhanced | Not started                 |                                                                                                                                                                                                                 |
| Privacy hardening (temp cleanup, re-mask, screen protection)     | Both     | ✅ Shipped (both platforms) | `FileMaterializer`, `ContentView`                                                                                                                                                                               |

---

## Tier boundary principle

> **Basic = find the problem.** Enhanced = **fix it, automate it, prove it.**

Basic makes the problem visible and slightly uncomfortable. Enhanced makes it go
away with minimum effort. The security and privacy properties are identical across
both tiers — the difference is in _actions_ and _automation_, never in _safety_.

---

## Feature glossary

Each feature explained, grouped by section. Tier marked in brackets.

### About: Scanning & Discovery

**Scan files and folders recursively** [Basic]
Walk an entire directory tree and identify every file the engine can process.
The user picks a folder once; the app handles the rest. This is the core action
of the app — everything else builds on top of it.

**Include/exclude subfolders and hidden files** [Basic]
Settings toggles that control whether the recursive walk descends into
subdirectories and whether it includes dot-prefixed (hidden) files. Lets users
scope a scan to just the top-level folder or include everything.

**Per-detector toggles** [Basic]
The engine ships multiple validators (SSN, credit card, email, secrets, etc.).
Users can turn individual detectors on or off in Settings. Stored as an opt-out
set so new validators added in engine updates are enabled by default.

**Remember last folder** [Basic]
An opt-in setting (default off for privacy). When enabled, the app persists a
bookmark/URI to the last scanned folder and re-opens it on next launch without
requiring the user to re-pick. Turning it off deletes the bookmark and releases
any standing access grant.

**Refresh file list with delta banner** [Basic]
Re-enumerate the current folder to pick up new, removed, or renamed files. A
non-blocking banner shows what changed since the last enumeration ("3 new,
1 removed") so users know what is different without re-scanning everything.

**Scan-on-share** [Enhanced]
Register as a share-sheet target (iOS) or share intent handler (Android) so
users can scan a single file directly from Files, Mail, or any other app
without picking a folder first. Answers the question "is this one file safe
to send?" with zero friction.

**Differential scan** [Enhanced]
Track file hashes or modification times and skip files that have not changed
since the last scan. Dramatically speeds up rescans of large folders where
only a few files are new or modified. Essential for making continuous scanning
practical without draining battery.

**Continuous scanning + local notifications** [Enhanced]
Watch the selected folder for changes (new/modified files) in the background
using platform file-observation APIs. When new findings appear, surface a local
notification. Users configure cadence (real-time, hourly, daily). No network —
everything stays on-device.

**Photo / OCR scan** [Basic — shipped both platforms]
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

**Cloud folder connectors** [Enhanced]
Allow the user to select a folder from iCloud Drive, Google Drive, or
OneDrive. The app downloads files locally (one at a time), scans them on-device,
and deletes the local copy immediately. No file content leaves the device — the
cloud provider is just a source.

**Photo scan by date / whole-library** [Enhanced]
Scan photos in bulk by time window — This week / This month / This year — or the
entire library, instead of hand-picking each photo. Deliberately an **Enhanced
(Pro+) feature**, not Basic, because of a hard iOS constraint: the permission-free
`PhotosPicker` the Basic app uses runs out-of-process and exposes **no** "select
all" or date API — the OS never lets the app see the library. Date/whole-library
selection is only possible via **PhotoKit** (`PHAsset` + `PHFetchOptions` with a
`creationDate` predicate), which requires **full photo-library authorization**.
That is a meaningful privacy trade — the Basic app's promise is "only the photos
you choose," and asking a sensitive-data scanner for whole-library access is
exactly the permission a privacy-conscious user should think twice about — so it
is gated behind a paid tier where the user opts in knowingly. It also requires a
proper batch-scan engine (cancellation, progress, memory-batched OCR, paged
results) because a whole-library scan can be thousands of images and hours of
on-device OCR. Basic remains permission-free and unchanged. Everything still
happens on-device; only the _selection_ mechanism differs.

### About: Results & Insights

**Per-file findings with confidence chips** [Basic]
After scanning, each file row shows its status: Clean (green checkmark) or
colored chips indicating the count of High / Medium / Low confidence findings.
Provides an at-a-glance risk summary without opening each file.

**Finding detail: masked value, line, assessment, rationale** [Basic]
Tap a finding to see: a shape-preserving masked version of the value (safe to
show), the line number in the file, the engine's **Assessment** (Likely real /
Likely test / Uncertain — unknown tokens collapse to "Uncertain", never a raw
engine string), and a plain-language rationale explaining why it was flagged.
The confidence badge shows the band only (High / Medium / Low) — the internal
numeric score is intentionally not surfaced to users.

**Reveal raw values on demand** [Basic]
An eye toggle that re-scans the file with raw-value extraction enabled and
shows the actual sensitive value in place of the mask. Requires explicit user
action. Values are re-masked when leaving the screen or backgrounding the app.

**On-device AI second opinion** [Basic — iOS 26+ capable devices]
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

**All Findings browser** [Basic]
An aggregate view of every finding across the entire scan. Supports grouping
(by confidence, data type, file type, file, verdict) and sorting (highest
confidence, data type, file name, line number) plus text search across finding
type and file name.

**Skipped files grouped by reason** [Basic]
Shows files the engine cannot scan, grouped by the reason (e.g. "Unsupported
file type", "Binary file", "Empty file"). Reasons come from the engine so they
stay in sync with what it actually supports.

**Dashboard** [Basic]
An AV-style (antivirus-inspired) overview of the current scan session. Shows a
threat-level gauge (arc from green to red), stat tiles (files scanned, total
findings, high risk, clean files), a findings-by-type breakdown with
proportional bars, and a file-health stacked bar.

**Dashboard drill-down** [Basic]
Every element on the dashboard is tappable. Tiles push into sorted, filterable
file lists; type rows push into findings of that type; file-health segments
push into the corresponding file subset. Each drill-down list offers a sort
picker and every row drills further into per-file findings.

**Persistent Insights** [Basic]
A view that persists scan history across app restarts (capped at 1000 records).
Deduplicates findings per folder — rescanning the same folder only counts
genuinely new findings. Summary tiles: **Active Findings** (raw findings across
the latest scan of every location — the same number as Home's "Overall" card and
the app badge), **All-Time Total** (deduplicated findings across all history),
**New (Last Scan)**, and **Scans Completed**. The two headline numbers are
disambiguated inline so "active now" is never confused with "all-time". The
Scan History list can be grouped flat / by week / by month (collapsible periods)
so a long history stays navigable.

**Risk Trend chart** [Basic]
A Swift Charts time-series graph in the Insights view. X-axis is scan events
(date/time); the blue line shows **active findings across all locations** as of
each scan — it rises when a new/worse location is scanned and **falls** when a
location is re-scanned and comes back cleaner (the honest risk-over-time signal,
not a cumulative total that only grows); orange bars show how many findings were
new in each scan. The live "N active" total sits in the chart header.

**Export scan report** [Basic]
Generate a PDF or CSV summary of the current scan results on-device. Contains
file names, finding types, confidence levels, and line numbers but never raw
values. Useful for handing proof to a compliance lead or archiving a scan.

**Scan history export** [Enhanced]
Export the full Insights history (all scan records with timestamps, folder
paths, finding signatures, and new-finding counts) as JSON or CSV. Intended
for compliance teams that need machine-readable audit trails.

### About: Remediation & Actions

**Redaction** [Enhanced]
Write a redacted copy of the original file in the same format (docx to docx,
pdf to pdf, images with EXIF/GPS stripped). Supports three strategies:
format-preserving (default — replaces sensitive values with same-shape masks),
simple (replaces with XXX), and synthetic (replaces with fake but valid-looking
data like a fake SSN).

**Preview redacted document** [Enhanced]
Before committing, show the user a read-only preview of what the redacted
output will look like so they can verify nothing important was lost or
incorrectly masked.

**Batch redact with review queue** [Enhanced]
After scanning a folder, present all findings in a review queue. The user
approves or rejects each finding for redaction, then batch-processes them in one
pass. Without this, redacting 50 files would require 50 manual actions.

**Retain, delete, or swap original with redacted copy** [Enhanced]
After redaction, the user chooses what to do with the original: keep both
(original + redacted), delete the original, or replace the original with the
redacted version in-place.

**Send/share redacted copy** [Enhanced]
Share the redacted copy via the OS share sheet (AirDrop, Mail, Messages,
OneDrive, etc.). The original never leaves the device — only the redacted
version is offered to the share target.

**Delete originals** [Enhanced]
Explicitly delete the user's real source files (not just the app's temporary
cache copy). Requires write access to the source location and a confirmation
dialog. Distinct from Android's cache-mirror "Remove" which only deletes the
app's copy.

**Quarantine mode** [Enhanced]
Move files containing HIGH-confidence findings into a hidden, encrypted
quarantine folder within the app's private storage. The user reviews
quarantined files from within the app and either restores them to their
original location or permanently deletes them.

### About: Suppression

**Per-file suppression** [Enhanced]
Mark an entire file as suppressed so its findings are excluded from stats and
the dashboard. Useful when you know a file contains intentional test data.
The file is still scanned (to catch new finding types) but known findings are
silenced.

**Per-finding suppression with user note** [Enhanced]
Suppress a specific finding (e.g. one SSN on line 42) with a mandatory reason
note ("this is a test card number"). The note makes it auditable — you can
review why each suppression was created. New findings in the same file still
surface normally.

**Per-validator suppression for a path/folder** [Enhanced]
Suppress all findings from a specific validator within a directory. Example:
"Suppress all SSN findings in test-data/" — suppresses the validator for that
scope without affecting other validators or other folders.

**Suppression expiry** [Enhanced]
Suppressions can be set to expire after 30, 60, or 90 days. After expiry, the
finding reappears in stats and the dashboard, forcing periodic re-review.
Prevents "suppress and forget" from hiding legitimate new risks.

**View all suppressed items** [Enhanced]
A dedicated screen listing every active suppression: what was suppressed, by
whom (the user note/reason), when, and when it expires. Suppressions can be
revoked from this view.

**Suppressed findings excluded from stats but auditable** [Enhanced]
Suppressed findings do not count toward dashboard totals, trend charts, or
badge counts — but they remain in the underlying data and are visible in the
suppression management screen. Nothing is deleted; it is just filtered from
the active view.

### About: UX & Engagement

**Home shell + Home landing** [Basic — both platforms]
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

**Quick Scan presets + Deep-scan opt-in** [Basic — Android]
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

**Appearance (System / Light / Dark)** [Basic]
A segmented control in Settings. Applied at the **window level**
(`overrideUserInterfaceStyle`) so it cascades to every sheet and cover uniformly
and reverts to System correctly — SwiftUI's `preferredColorScheme` could not do
either reliably from a sheet. iOS: `WindowStyleApplier` in `FerretScanApp.swift`.

**App icon badge** [Basic]
After a scan, update the app icon badge with the current active-findings count
(or show a green check for zero). It reflects the same number as Home's "Overall"
card and the widget. Provides glanceable reassurance without opening the app.

**Scan scheduling reminder** [Basic]
A local notification ("You haven't scanned in a while") that fires if the user
has not completed a scan within a configurable interval (7/14/30 days). Builds
scanning habit. No network — uses the OS local notification scheduler only.
iOS: `UNTimeIntervalNotificationTrigger` anchored on a `lastScanDate` UserDefault.
Android: a WorkManager one-shot (`ScanReminder.kt`) — persisted, reboot-surviving,
inexact — gated on the Android 13+ `POST_NOTIFICATIONS` runtime grant, anchored on
a dedicated `last_scan_millis` bumped by EVERY completed scan (independent of
findings and of the save-history opt-out). The notification copy is static and
never names a file, folder, or finding.

**Home-screen widget** [Basic]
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

**Pull-to-refresh on document list** [Basic]
Standard swipe-down gesture on the document list to re-enumerate the folder and
refresh file statuses. Triggers the same full refresh as the toolbar "Refresh
file list" action but via the native platform pull gesture (`.refreshable` on
iOS, `PullToRefreshBox` on Android).

**Quick Actions (long-press app icon shortcuts)** [Basic]
Long-pressing the app icon on the home screen shows shortcuts that deep-link
into the app. iOS uses `UIApplicationShortcutItem` ("Scan Last Folder",
"Dashboard"). Android uses dynamic `ShortcutManagerCompat` shortcuts — "Scan a
folder" (opens the folder picker), "Dashboard", and "Insights" — carrying only a
route token in the launch intent (nothing sensitive), routed once into the
NavHost via a single-top intent + `onNewIntent`. Registered at launch.

**Last scanned timestamp on home screen** [Basic — both platforms]
A relative time label ("just now", "3h ago", "2d ago") shown per recent-scan row
on the Home landing. Gives users glanceable confidence that their scan is fresh
without opening the dashboard or Insights. iOS uses `Text(date, style: .relative)`;
Android uses a shared `relativeTime()` (`TimeFormat.kt`) — the same coarse buckets
the Insights history already used — reading `ScanRecord.dateMillis` from the
persisted Insights records (no separate timestamp store; the landing shows a
"last scanned" only when there is a corresponding recent scan, matching iOS).

**Copy a finding's value to clipboard** [Basic]
Long-press the value row in a finding's detail for a copy action. It copies the
**real value** when it's currently revealed ("Copy Value"), or the masked shape
when it isn't ("Copy Masked Value") — the raw value is only ever copyable after
an explicit Reveal, preserving masked-by-default. Copies route through
`SecureClipboard`, which honors the **Clear clipboard after** setting (below).
iOS: `FindingViews.swift` / `PhotoScanView.swift`; Android: `ClipboardManager`.

**Clear clipboard after (auto-expire copied values)** [Basic]
A Settings → Privacy control (Never / 30s / 1min / 2min, default 1 min). When a
finding value is copied, iOS is given a native pasteboard **expiration date** so
the value is dropped after the interval — a copied raw secret doesn't linger
where other apps or Universal Clipboard can read it. "Never" keeps the classic
behavior (until overwritten). iOS: `SecureClipboard` + `UIPasteboard`
`.expirationDate`.

**Secure viewer** [Enhanced]
A locked-down file viewer for opening source files that contain findings.
Read-only, no copy/paste, no screenshot (FLAG_SECURE on Android,
UITextField.isSecureTextEntry overlay on iOS). For when the user needs to see
the data in context but must not be able to leak it via clipboard or screen
capture.

**Telemetry opt-out** [Enhanced]
Basic tier collects anonymous telemetry via TelemetryDeck (free up to 50K
events/month). Collects: coarse file-type presence flags, overall finding counts
(and per confidence band), a bucketed count of how many distinct validator types
fired (never _which_ validators), scan-duration buckets, activation events,
app/OS version — never file content, paths, raw findings, or per-validator
counts. Turning off "Save scan history" (Basic) does **not** affect telemetry —
they are independent, and telemetry is always on in Basic. Events are
pseudonymously hashed client-side with a salted per-install id (no PII, no IDFA,
no ATT prompt needed). Enhanced tier allows the user to disable telemetry entirely.
TelemetryDeck provides MAU, retention, and funnel dashboards out of the box.
Both iOS (SPM) and Android (Maven Central) SDKs are 2-3 lines to integrate.

### About: Privacy & Security

**On-device only** [Basic + Enhanced]
The scanning engine runs entirely on-device. No file content, paths, or findings
are ever transmitted over the network. The app declares no network entitlements
for scanning. Cloud folder connectors (Enhanced) download files to scan locally
but never upload scan results.

**Masked by default** [Basic + Enhanced]
Raw sensitive values are never shown unless the user explicitly taps the Reveal
toggle. All UI surfaces (findings list, All Findings browser, dashboard) show
only shape-preserving masks (e.g. "\***\*-**-6789" for an SSN).

**Temp copies deleted immediately after scan** [Basic + Enhanced]
When the engine needs a filesystem path (for iCloud placeholders on iOS or SAF
URIs on Android), the app materializes one file at a time, scans it, and
deletes the copy in a finally/defer block before moving to the next. Peak
on-disk plaintext is approximately one file.

**Revealed values re-masked on leave/background** [Basic + Enhanced]
When the user leaves the findings detail screen or the app goes to background,
revealed raw matchText values are stripped from in-memory state. They are not
retained for the session — re-reveal requires re-scanning that single file.

**Session-end scratch wipe** [Basic + Enhanced]
On ViewModel teardown (onCleared/deinit) and when the app enters the background
(ON_STOP / scenePhase), the scratch directory is wiped. On launch, any stale
scratch directories left by a prior crash are purged before any scan begins.

**Screen-capture protection** [Basic + Enhanced]
Android sets FLAG_SECURE app-wide so scan results and revealed values cannot be
screenshotted or captured in the app-switcher thumbnail. iOS blurs the UI on
scenePhase inactive/background to prevent the recents thumbnail from showing
sensitive data.

**No file content in persisted settings/history** [Basic + Enhanced]
UserDefaults / DataStore / the Insights JSON store only contain settings values,
validator IDs, finding signatures (type + line + masked shape), and folder
pointers. Never raw file content, never raw matchText, never full file paths
to user documents (except the folder bookmark pointer, which is a reference,
not content).

**Scratch copies excluded from backup** [Basic + Enhanced]
Temporary/scratch directories are marked with isExcludedFromBackup (iOS) or use
noBackupFilesDir (Android) so materialized file copies are never included in
iCloud/Google backups, even if the app is killed before cleanup runs.
