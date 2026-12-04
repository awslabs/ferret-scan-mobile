<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Sensitive-data lifecycle (temp copies + revealed values)

**Audience:** iOS + Android maintainers. **Status:** the full lifecycle hardening
set — per-file materialize/delete, session-end + launch scratch wipes, revealed-value
re-masking, at-rest FileProtection, app-switcher blur, and opt-in Remember-last-folder
— is now implemented on **both** platforms. The iOS↔Android parity contract (SPEC §5)
is complete.

## Why this exists

A security audit of both apps found that **scanned file content and revealed raw
values could outlive the scan session** on both platforms. The security property we
hold on-device:

> Scanned file **content** and **revealed raw match values** must not persist beyond
> the scan session — no lingering copies in temp/cache directories, and revealed raw
> values minimized in memory.

Both apps were reworked to uphold this. This doc records the design so the two stay
aligned and future changes don't regress it.

## The two original gaps (now closed on both platforms)

1. **Materialized temp copies outlived the scan session.** Each scanned file is
   copied to a scratch dir so the Go engine (which reads a real filesystem path) sees
   complete bytes. The copies were retained for the whole session and never cleaned on
   background / exit / crash.
2. **Revealed raw `matchText` was retained for the whole session.** Reveal re-scans
   with `showMatch: true`; nothing dropped the raw value when the user hid it or left
   the detail screen, so it lingered in memory (and iOS rendered it with
   `textSelection(.enabled)`, reachable by the pasteboard).

## What both apps now do

The shared shape is a **per-file materialize → scan → delete** loop plus session-end
and launch wipes, so peak on-disk plaintext is ~one file and nothing survives the
session.

### Android

- The SAF tree is enumerated to **metadata only** (name + handle — no bytes copied):
  `SafImporter.enumerate` (`SafImporter.kt`).
- Per file: copy one file to the scratch dir → classify (and scan) → **delete the copy
  in a `finally`** before the next (`ScanViewModel.reload`, the per-file loop, with
  `importer.deleteMirror(path)` in `finally`). Peak on-disk plaintext ≈ one file.
- **Reveal** re-materializes just that one file, scans with `showMatch = true`, and
  deletes it immediately (`ScanViewModel.revealValues`).
- **Session-end wipe:** `ScanViewModel.onCleared()` and the Activity `ON_STOP` observer
  both wipe the scratch dir (`clearMirror`); launch purges any dir left by a prior
  crash (`MainActivity.onCreate`).
- **Re-mask:** revealed `matchText` is stripped from state (`ScanViewModel.maskValues`)
  both when the reveal toggle is turned off and when the detail screen is left —
  `onBack` re-masks the concrete path _before_ clearing `detailPath` (so the screen's
  `onDispose` re-mask isn't defeated by the state being cleared first).
- **At rest / capture:** scratch lives under `noBackupFilesDir` (excluded from backup);
  `FLAG_SECURE` is set app-wide (`MainActivity.onCreate`) so results and revealed
  values can't be screenshotted or captured in the app-switcher thumbnail.
- **"Remember folders"** defaults **ON on both platforms** since the one-button device
  scan (iOS first, Android since the remembered-folder list landed) — see the section
  below for why. Turning it off still leaves no standing access on either platform.

### iOS

iOS's materialize step also serves a _correctness_ purpose Android's doesn't — the
`NSFileCoordinator .forUploading` read forces iCloud / File-Provider placeholders to
download so the engine sees complete bytes. That is kept; only the _lifetime_ was
tightened, reusing the per-file `scanMaterialized()` free function
(`ScanModels.swift`), which does `defer { m.cleanup() }`.

- **Per-file delete:** `scanContents` (`ScanViewModel.swift`) calls
  `scanMaterializedStrict` (`ScanModels.swift`) per file — materialize → scan →
  `defer cleanup`, distinguishing a real scan from an unreadable file (fail-loud) —
  and reveal uses `scanMaterialized`. Neither caches copies in a session-lived map, so
  peak `tmp/` usage stays ~one file.
- **Reveal re-materializes on demand:** `revealValues(for:)` calls `scanMaterialized`
  with `showMatch: true` for that one file and deletes the copy immediately after.
- **Per-entry reveal, two surfaces:** reveal is per finding (`revealedIDs`), offered in
  both `FileFindingsView` and `AllFindingsView` (which reveals inline, no drill-in).
  Materializing a file for one reveal populates all its `matchText`, but only the
  entries the user tapped display raw (AI double-check is likewise scoped to
  `revealedIDs`). Hiding an entry re-masks the file once it is the last revealed entry
  for that file.
- **Late-reveal guard:** an async reveal that lands after the app backgrounds does not
  persist its raw values — `revealValues` checks `vm.sceneActive` (set false by the
  lifecycle observer) and drops the result, so the just-run mask pass isn't defeated by
  a reveal completing during suspension.
- **Session-end + launch purge:** a `nonisolated static func purgeScratch()` removes
  every `tmp/scan-*` dir by path; it runs from `ScanViewModel.deinit`, from a
  `scenePhase == .background` observer on the `WindowGroup`, and from
  `FerretScanApp.init` before any scan.
- **Re-mask:** raw `matchText` is dropped by `ScanViewModel.maskValues(for:)` (per
  file) and `maskAllRevealed()` (every file). Reveal is per-ENTRY, so hiding one
  finding re-masks the file only once its last revealed entry is hidden. Both reveal
  surfaces re-mask on leave: `FileFindingsView.onDisappear` (`maskValues`) and
  `AllFindingsView.onDisappear` (`maskAllRevealed`). The authoritative background
  re-mask is a `willResignActive`/memory-warning observer in `ScanViewModel.init` (see
  below).
- **Authoritative background re-mask:** `ScanViewModel.init` installs a
  `willResignActive` + `didReceiveMemoryWarning` observer that calls
  `maskAllRevealed()` (sweeps every `findingsByPath` key) and sets `sceneActive=false`.
  Because it observes the app lifecycle directly (not a view's `scenePhase`), revealed
  values are dropped no matter which view or sheet is on screen, and during `.inactive`
  — before iOS takes the app-switcher snapshot. `ContentView`'s `scenePhase` observer
  is belt-and-braces for the common case. Observer tokens are removed in `deinit`.

## Parity checklist

| Property                                 | Android                                      | iOS                                                                                                                                    |
| ---------------------------------------- | -------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| Peak on-disk plaintext ≈ one file        | ✅ per-file loop                              | ✅ per-file `scanMaterialized`                                                                                                          |
| Temp copy deleted right after scan       | ✅ `finally deleteMirror`                     | ✅ `defer cleanup`                                                                                                                      |
| Reveal re-materializes one file          | ✅                                            | ✅                                                                                                                                      |
| Wipe on background / exit                | ✅ `ON_STOP` + `onCleared`                    | ✅ `scenePhase` + `deinit`                                                                                                              |
| Purge stale copies on launch             | ✅ `onCreate`                                 | ✅ `FerretScanApp.init`                                                                                                                 |
| Re-mask revealed values on leave         | ✅ `maskValues` (toggle-off + back/dispose)   | ✅ `maskValues` + `maskAllRevealed` (per-entry hide; `willResignActive` observer; `FileFindingsView` & `AllFindingsView` `onDisappear`) |
| Settings persistence content-free        | ✅                                            | ✅                                                                                                                                      |
| No folder auto-restore by default        | ⚠️ "Remember folders", default **ON** — same reason as iOS, see below | ⚠️ Remember folders, default **ON** — see below                                                                                          |
| Forget folder + drop access when opt-out | ✅ clears URI + releases grant                | ✅ `forgetBookmark()` on opt-out                                                                                                        |
| Scratch copy excluded from backup        | ✅ `noBackupFilesDir`                         | ✅ `isExcludedFromBackup` + `FileProtectionType.complete` (`FileProtection.harden`)                                                     |
| Screen-capture / recents protection      | ✅ `FLAG_SECURE`                              | ✅ app-switcher/scenePhase blur (`obscureContent` + `privacyObscure`)                                                                   |

## "Remember last folder" (done on both platforms)

A scan needs a folder the app can read. By default a **tool that surfaces the user's
sensitive files should hold no standing access** — so remembering the folder across
launches is an explicit opt-in.

**Android (done).** A "Keep access between launches" toggle in Settings (labelled
"Remember folders" for one release), default **on** since the remembered-folder list (it
was "Remember last folder", one folder, default off, before). Since Places (#78) each
folder is also a place with a status: before a device scan reads a remembered folder it
checks the grant is still held and the folder still exists, and a place that fails is
skipped and named in the partial-results line rather than walked (a deleted folder
enumerates as an empty one, which would read as clean).
The stored key is unchanged, so an install where the user turned it off stays off. On:
each picked folder (from the launch pad, or Settings' "Add a folder") gets a persistable
read grant and joins a list (`SettingsStore.rememberedTreeUris`, oldest first; the single
legacy `last_tree_uri` is migrated once), each listed in Settings with a remove control
that releases its grant. Scan My Device reads every remembered folder, with or without
Deep scan — a folder already inside a Deep-scan root, or inside another remembered
folder, is skipped rather than read twice. Each folder mirrors under its own scratch
subdirectory during a device scan (so two folders' `report.pdf` cannot collide) and is
recorded to Insights in the single-folder path layout, so a folder scanned alone and in
a device scan diffs against the same history. Off behaves as before:

- Off: the picker takes only the **transient** session grant — no _persistable_ grant
  is taken and no folder URI is persisted, so each launch opens with no standing access.
  On launch, `reconcilePersistedGrants()` releases every persisted grant (reaping
  anything a prior version or a crash left behind). Switching folders releases the
  previous folder's grant.
- On (the default): a persistable read grant is taken per folder and the list is
  persisted; on launch the most recent folder is re-adopted (metadata only, no content
  scan). `reconcilePersistedGrants()` keeps exactly the remembered folders' grants and
  releases any other (`RememberedTrees.grantsToRelease`).
- Turning the toggle **off** forgets every folder **and** releases every grant. Dashboard
  Reset clears the session only; the remembered list is managed in Settings.

**iOS (done).** The same option lives in `ScanSettings` (now labelled "Remember
folders"), but the default is **ON**, which is a deliberate divergence from Android.

Since #78, iOS keeps a **list** of folder bookmarks (`ScanSettings.Keys.folderBookmarks`,
oldest first; the single `lastFolderBookmark` is migrated once) rather than one: a device
scan and the launch restore cover every remembered folder, each folder is listed in the
setup sheet with a remove control, and `forgetBookmark()` still drops them all. Everything
below about what a bookmark is and when it is held applies to each entry in the list.

Why: iOS gives an app no way to enumerate Downloads, iCloud Drive, or anything outside its
own container — a user-granted folder is the ONLY route in. With no persisted grant, the
one-button "Scan My Device" flow is impossible, because every scan would begin with a
folder picker, which is the "figure out what to scan" burden that flow exists to remove.
Android now makes the same call: without All-files access (which most users will not grant,
and Google Play restricts), a picked folder is the only way into Downloads' subfolders and
the rest of shared storage, so a device scan with no remembered folder reads photos only.

What is preserved: the stored artifact is still a **bookmark** (a location reference, never
file content), turning the toggle off still calls `forgetBookmark()` and releases the grant,
and the remembered folder is now **offered rather than imposed** — the Scan tab shows a
"Saved folder" prompt instead of silently enumerating and listing its contents on launch.

When off, no bookmark is persisted and no auto-scan runs on launch.
When on, a **bookmark** is stored
(`URL.bookmarkData(options: .minimalBookmark)` — a URI pointer, never file content)
and resolved on launch (`FerretScanApp` / `RootTabView`) to re-scan; the `SettingsView`
toggle saves the current folder's bookmark when turned on and calls `forgetBookmark()`
when turned off. This is the iOS analog of releasing the Android grant. (The bookmark
is a _reference to a location_, not file content, so it does not violate the lifecycle
property — but it is still deleted on opt-out.)

## Remaining iOS work

All three items previously tracked here have **shipped**:

1. **At-rest hardening** — `FileProtection.harden` (called from
   `FileMaterializer.materialize`) sets `FileProtectionType.complete` on the
   materialized copy and marks its `scan-<UUID>` dir `isExcludedFromBackup`.
2. **Screen-capture protection** (parity with Android `FLAG_SECURE`) — the app-switcher
   snapshot is covered by `ContentView`'s `obscureContent` overlay on
   `scenePhase != .active`, plus `.privacyObscure` on the reveal-capable surfaces
   (`AllFindingsView` / `DashboardView` / `PhotoScanView`).
3. **"Remember last folder"** — the iOS opt-in flow described above.

Genuinely unshipped (optional): `UIScreen.isCaptured` observation to blank revealed
values during **active** screen recording / AirPlay. Only the app-switcher-snapshot
blur ships today — the closest analog to what `FLAG_SECURE` blocks and the most likely
real-world leak; active-recording detection remains a nice-to-have.

## A note on encrypting the scratch/temp copy (why we did NOT)

We considered app-layer encryption (Android `EncryptedFile`, iOS `FileProtection` /
manual crypto) for the on-disk copy. It was **rejected** because the Go engine reads a
raw filesystem path (`core.ScanFile{FilePath}`) — it cannot consume an encrypted
stream — so encrypting would require decrypting to a _second_ plaintext file for the
engine to read, adding exposure rather than removing it, with no idle on-disk window to
protect (the copy is written, read once, and deleted). The chosen posture is: minimize
the window (one file, deleted immediately) + platform file-based encryption at rest +
keep bytes out of backup + screen-capture protection. **iOS shares the same path-based
engine constraint**, so the same reasoning applies — prefer `FileProtectionType.complete`
on the temp copy (OS-level, no double-decrypt) over hand-rolled encryption.
