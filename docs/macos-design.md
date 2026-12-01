<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ferret Scan for Mac — Design (proposal)

> **Status: design, not yet built.** This document specifies a native macOS app
> carrying **every feature currently shipping in the iOS app** (SPEC §2.0–2.14,
> shipping feature set) while preserving every §7 invariant with macOS-native mechanics.
> It was produced from a full code inventory of the iOS app, a source-verified
> macOS platform mapping (including the pinned `x/mobile` gomobile source), and
> three independently judged design studies. Platform claims below marked
> **[verify P0]** are empirical checks the first milestone must run before any
> dependent copy or code ships.

**Thesis.** Ferret Scan for Mac is a native SwiftUI-on-AppKit app (macOS 14
floor; the AI second opinion runtime-gated to macOS 26) built as a **third
target over the same engine and mostly the same Swift**: the Go facade
(`mobile-shared/`) is bound with `gomobile bind -target=macos` (supported by
the pinned x/mobile — verified in source), and the iOS sources are reorganized
in place into **Core** (pure logic, compiles verbatim everywhere), **SharedUI**
(SwiftUI compiling on both OSes behind a thin compat layer), and per-platform
shells. Only the platform rind is new: `NSOpenPanel`, `NSPasteboard`,
`NSSharingServicePicker`, window/menu chrome, and a deliberately **re-derived
privacy lifecycle** (re-mask on app deactivate/lock/sleep/window-close +
`NSWindow.sharingType = .none`, replacing iOS's snapshot covers). Two things
are ship gates, not footnotes: the upstream engine's stdout PII leak (threat
model I-9 — explicitly "real for the desktop agent") and building
`FindingSignature.occurrence` in from day one so macOS never inherits the known
iOS Insights defect. Every Mac affordance added (drag-and-drop, menu bar,
Dock menu, windows, Table) is a new *door into an existing feature* — nothing
new enters the capability surface.

---

## 1. Decisions up front

| Decision | Choice | Why |
|---|---|---|
| UI technology | **Native SwiftUI on AppKit.** Not Catalyst, not "Designed for iPad". | Catalyst inherits exactly the code that must be replaced (`UIPasteboard.localOnly` silently unavailable, `fullScreenCover`, scenePhase covers, `UIActivityViewController` workarounds) — iPhone idioms with Mac bugs. Designed-for-iPad can't express `NSOpenPanel`/powerbox, `NSWindow.sharingType`, or a Settings scene — the exact places this app's privacy contract lives. The reusable surface is SwiftUI + pure Swift, so Catalyst's only advantage (UI reuse) is worth the least here. |
| Deployment floor | **macOS 14.0** (app + widget targets and `-macosversion` agree). AI second opinion gated `#available(macOS 26)` at runtime — same-binary-everywhere, like iOS. | 14 gives desktop widgets, modern SwiftUI `Table`/`Settings`/`Commands`; 13-only users lose desktop widgets, which would fork the widget story. Intel Macs run the app; they report `deviceNotEligible` for AI (Apple Intelligence is Apple-silicon-only). |
| Sandbox | **App Sandbox on, in every channel.** No temporary-exception entitlements. | The powerbox (NSOpenPanel/NSSavePanel) grants exactly the folder the user picks, with no permission prompt — the OS-enforced version of the app's "only what you chose" pitch. **One standing grant, read-only: Downloads** (Places, issue #78). The sandbox has an entitlement for it (`com.apple.security.files.downloads.read-only`) and none for Desktop or Documents, so Downloads is the one place macOS itself asks about: the app reads `~/Downloads` only after the user clicks Allow on its Places row, that read shows macOS's Files and Folders prompt (`NSDownloadsFolderUsageDescription`), and what the user approves is standing read-only access they can turn off in System Settings > Privacy & Security > Files and Folders, which the app then reports as "access lost". Desktop, Documents, iCloud Drive and every other folder stay panel-granted. Bonus: a build without `com.apple.security.network.client` makes §7.1 *structurally* enforced (see §6). |
| Distribution | **Developer ID + Hardened Runtime + notarization first**; Mac App Store optional later. | Matches the repo's GitHub/awslabs release posture. Go is pure AOT — no Hardened Runtime exceptions needed; the gomobile framework signs with the app. |
| App Group ID | **Decide in P0, before any widget snapshot is written**: `TEAMID.com.awslabs.ferretscan` for Developer ID (the `group.` prefix triggers user consent prompts / needs profile authorization outside MAS). | Changing the ID later strands widget data. The iOS ad-hoc-signing App Group trick is simulator-only; macOS needs real team signing — CI needs an identity. |
| Repo layout | Third target in **this repo**: `macos/FerretScanMac/` beside `ios/`, sharing reorganized `Core/` + `SharedUI/` source groups (xcodegen globs, **no SPM package** — groups keep the refactor move-only; the repo already proves the pattern with `Shared/`). | ~60% of the app Swift is platform-neutral and carries the load-bearing invariants; duplicating it would guarantee drift. Ownership note: SPEC §5 needs an owner decision for the three-way parity ledger (this workspace's standing rule is iOS-only; Android is owned elsewhere). |
| Engine | Same pinned Go module (`ferret-scan/v2` via `go.mod` + `go mod verify`), same three-function JSON facade, bound with **`gomobile bind -target=macos`**. | Verified in the pinned x/mobile source: `applePlatforms = {ios, iossimulator, macos, maccatalyst}`; the macos target lipo-merges arm64+x86_64 into one `macos-arm64_x86_64` slice. See the GOOS hazard in §3. |

---

## 2. Architecture & reuse

### 2.1 Source layout (the refactor)

```
ios/FerretScan/
  Core/        # zero UIKit/AppKit imports — compiles into ALL targets (apps + widgets)
  SharedUI/    # SwiftUI compiling on both OSes via PlatformCompat seams
  Platform/    # small #if os() forks (one file, both halves visible)
  iOS/         # iOS-only shell — current behavior, untouched
macos/FerretScanMac/        # macOS shell (~15 new files)
macos/FerretScanMacWidget/  # macOS widget target (compiles Core subset)
```

Landing without destabilizing iOS: (1) Phase-1 commits are `git mv` only — no
content edits — with the full iOS test suite green after each (project.yml
globs mean no Xcode churn). (2) Seam extractions (below) land as
behavior-preserving refactors **on iOS first**, each pinned by an existing test
(`SceneActiveMemoryWarningTests`, `MaskValuesTests`, `TelemetryBucketTests` are
exactly the guardrails for the three riskiest seams). (3) Only then does the
macOS target appear — purely additive. Note: the earlier
`refactor/ios-shared-components` work **already merged to main** (the branch no
longer exists) — `Shared/`, `Components/`, `Utilities/` are its result — so
this phase finishes that split rather than starting from scratch, but the
remaining moves are real work, not a rebase.

### 2.2 File-by-file classification (all 42 app files)

**Core — compiles unchanged:** `DocumentFinder`, `DocumentGrouping`,
`FindingsOrganizer`, `ResultsFilter`, `Shared/DisplaySafeText`,
`Shared/FindingTypeNames`, `Shared/ThreatLevel`, `Utilities/Formatting`,
`FileMaterializer` (NSFileCoordinator `.forUploading` is cross-platform and
still the right materializer for iCloud/File-Provider placeholders on macOS),
`InsightsStore` (calls the FileProtection shim), report *content* assembly.
These carry the load-bearing invariants — `Finding.id` ordinal scheme,
`qualifiedID`, `FindingSignature`, organizer math, decode-boundary
neutralization — and port byte-identical.

**Core — `#if os()` shims (small forks):**
- `ScanModels.swift` — **not** unchanged (a judge-verified correction): it
  imports UIKit because `AppTheme` maps to `UIUserInterfaceStyle`. Extract the
  theme→platform-style mapping into the Platform layer; the models themselves
  are pure.
- `Utilities/PhotoScanCache.swift` — **not** unchanged (judge-verified): it
  registers `UIApplication` wipe observers; its wipe triggers move to the
  injected `LifecycleMonitor` (below).
- `Utilities/FileProtection.swift` — macOS: `chmod 0700` dir / `0600` file +
  `isExcludedFromBackup` (Time Machine); the `URLFileProtection` set-attempt is
  tolerated best-effort (meaningfully enforced only on Apple silicon), with a
  doc comment naming **FileVault as the at-rest assumption**. Per-file
  encryption of scratch stays rejected for the same reason as iOS: the engine
  needs a raw plaintext path.
- `Utilities/SecureClipboard.swift` — same API, NSPasteboard implementation
  (see §5.3).
- `Utilities/Telemetry.swift` — install id and salt fork only (see §4, §2.14).
- `ScanSettings.swift` — bookmark fork only: macOS must **create and resolve**
  with `.withSecurityScope` (iOS uses `.minimalBookmark`); everything else
  (keys, defaults, `allDetectorsDisabled`, `coverageCaveat`) is shared.
- `Shared/WidgetData.swift` — App Group ID constant per platform; the inline
  iOS harden compiles out.
- `FindingVerifier.swift` — `#available(macOS 26)` + Mac-worded `AICapability`
  strings ("Requires macOS 26 or later." / "This Mac doesn't support Apple
  Intelligence."); everything else verbatim.
- `NotificationManager.swift` — same UNUserNotificationCenter API; the badge
  moves off it (see §4, §2.11–2.12).
- `PhotoOCRScanner.swift` — Vision identical; `UIImage` → a `PlatformImage`
  typealias over CGImage (~5 call sites); wipe triggers injected.

**Core — the lifecycle seam (the most important refactor):**
`ScanViewModel.swift`'s three `UIApplication` notification observers are
extracted into a **`LifecycleMonitor` protocol** (`onMaskTrigger`,
`onSceneActive(Bool)`, `onMemoryPressure`). iOS implementation = the current
notifications, pinned by `SceneActiveMemoryWarningTests`. macOS implementation
= `NSApplication.didResignActiveNotification`, screen lock, screensaver,
sleep, and `DispatchSource.makeMemoryPressureSource` (there is no
`didReceiveMemoryWarning` on AppKit). The scan loop, reveal round-trip,
purge logic, and deterministic-id handling move verbatim.

**SharedUI — compiles both with a compat layer:** `Components/*` (5 files),
`FileFindingsView`, `AllFindingsView`, `SkippedFilesView`, `DashboardView`,
`InsightsView` (Swift Charts is macOS 13+), `SettingsView` bodies, `AboutView`,
`HomeView` cards/donut, `PhotoScanContent` list + detail bodies (the
`PhotoScanView` sheet wrapper is iOS-only and compiled out of the Mac target). One
`PlatformCompat.swift` supplies the mappings: `.ferretListStyle()`
(insetGrouped → `.inset(alternatesRowBackgrounds:)`), `.ferretInlineTitle()`,
toolbar placements, `.ferretSearchable()`, semantic colors
(`Color(.systemGray6)` → `Color(nsColor: .quaternarySystemFill)` etc.),
presentation detents → no-op.

**iOS-only shell (untouched):** `FerretScanApp`, `RootTabView`, `ContentView`
chrome, `FolderPicker`, `PrivacyObscure`, `WindowStyleApplier`,
`ActivityPresenter`, ShortcutRouter registration.

**macOS-new (~15 files):** `FerretScanMacApp` (WindowGroup + `Settings` scene +
`Commands` + Dock menu), `MacRootView` (`NavigationSplitView`),
`MacFolderPicker` (NSOpenPanel), `MacSharePresenter` (NSSharingServicePicker +
NSSavePanel + cleanup hook), `MacLifecycleMonitor`, `MacWindowPrivacy`
(`sharingType` configurator), `MacPDFRenderer` (CGContext), **`EngineStdoutGuard`**
(§5.5), drag-drop handlers, Dock-badge/App-Intents glue, widget target.

---

## 3. Build system & engine

- **`scripts/bind.sh`** gains a `macos` case:
  `gomobile bind -target=macos -macosversion=14.0 -o build-macos/Mobile.xcframework ./mobile-shared`.
  Pass `-macosversion` **explicitly** (gomobile only sets the min-version flag
  when given). Same pinned `X_MOBILE_REF`, same `go mod verify` gate, same
  engine-SHA About-screen injection (the pre-build script and go.mod
  single-source-of-truth rule port verbatim). Keep a separate `build-macos/`
  artifact first so iOS CI is untouched; folding into one xcframework
  (`-target=ios,iossimulator,macos` is legal) can come later.
- **The one verified build hazard:** the macos slice builds with **`GOOS=ios`
  plus a `macos` build tag** (go.dev/issue/52299 workaround — confirmed in the
  pinned x/mobile `cmd/gomobile/env.go`). `runtime.GOOS == "ios"` inside the
  Mac binary, and any `darwin && !ios` code in the engine dependency tree
  silently drops out (audit candidates: `mattn/go-isatty`, `fatih/color`,
  `x/sys` paths). **P0 gate:** run the Go facade tests and the detection
  golden corpus through the macOS slice; `DocumentFinderTests` /
  `ScannerTests` / `RealDocScanTests` in the Mac test bundle double as the
  permanent canary.
- **`Makefile.macos`**: `verify → framework → project → app → test → run`
  (no simctl — `xcodebuild -scheme FerretScanMac`, then `open` the app).
- **`ios/project.yml`** grows `FerretScanMac`, `FerretScanMacWidget`,
  `FerretScanMacTests`, `FerretScanMacUITests`. Drop the iOS-only Info.plist
  keys (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`,
  orientations) from the Mac target — the Finder *is* the files app.

---

## 4. Feature design — SPEC §2 walk

**§2.0 Shell / navigation / widget / reminder.** One main `WindowGroup`
(min ~900×600) hosting a `NavigationSplitView`; sidebar sections **Home /
Files / Photos / Insights** (⌘1/⌘2/⌘3/⌘4). Photos is a SECTION, not a sheet:
a macOS sheet renders no window toolbar, so hosting the photo flow modally
silently removed its reveal control and overflow menu, and each modal host
built its own scanner (duplicate results). `MacRootView` owns the photo
scanner + its dashboard VM so the section can be torn down on a section switch
without losing results. `MacRootView` owns the single `ScanViewModel` +
`InsightsStore` above the split view — `RootTabView`'s ownership pattern ports
directly, and the `ScanIntent` enum + `ShortcutRouter.pending` routing survive
verbatim; only entry points change:

- **Menu bar (`Commands`)**: File ▸ *Scan a Folder…* ⌘O, *Scan Photos…* ⇧⌘O,
  *Rescan* ⌘R, *Refresh File List* ⌥⌘R (Rescan and Refresh are **distinct**
  §2.8 actions and get distinct shortcuts), *Export Report…* ⇧⌘E (not ⌘E,
  which is the standard "Use Selection for Find" — this app ships ⌘F search
  and selectable text, so users will expect it); View ▸
  *Home* ⌘1, *Files* ⌘2, *Photos* ⌘3, *Insights* ⌘4 (menu labels match the
  sidebar rows, in sidebar order), *Dashboard* ⌘D, *All Findings* ⇧⌘F;
  standard ⌘F search,
  ⌘, Settings. (Deliberately not ⇧⌘P for photos — that's Page Setup.)
- **Dock menu** (`applicationDockMenu`): Scan a Folder / Scan Photos /
  Dashboard / Insights, with **Scan My Mac pinned at slot 0 only when
  `rememberLastFolder` is on AND a place is stored** (the iOS Quick Action
  rule, applied to Places; it scans every place, issue #78).
- **App Intents**: the same five intents exposed to Spotlight/Shortcuts —
  the forward-looking Quick Actions replacement.

Home ports from SharedUI: the two risk-donut cards (Latest scan / Overall —
donut math and `ThreatLevel` are pure), the launch pad (Photos / Folder tiles),
3 deduped Recent Scans, "Not scanned yet" empty card. One deliberate
divergence: on macOS the launch pad shows only on a FIRST RUN (no history). The
sidebar is always on screen and is where a desktop user switches surfaces, so
once there is history the tiles are a third duplicate route; on iOS there is no
sidebar, so they always show. See the §5 register.
**Settings becomes the standard `Settings` scene (⌘,)** with identical
sections; the "silent re-scan on Settings dismissal" trigger — which has no
dismissal moment anymore — becomes a **750 ms-debounced `onChange`** of the
scan-affecting settings that runs the same silent
`applySettings` + `scanContents()` (gated on `hasScanned`, never arming the
dashboard auto-open). Recorded as a §5 divergence row.

**Widget:** macOS WidgetKit (desktop widgets on 14+, Notification Center),
same small/medium/large timeline code, same `WidgetData`
masked-aggregates-only snapshot over the App Group, same
`reloadAllTimelines` triggers (scan completion, Clear History). App Group ID
per §1. **[verify P0]** App Group consent behavior on a signed Developer ID
build.

**Scan reminder:** same `UNUserNotificationCenter` one-shot
(`scan-reminder`, 7/14/30 days, default 14, remove-then-add), same static
copy. **[verify P0]** that macOS delivers a scheduled
`UNTimeIntervalNotificationTrigger` when the app isn't running — the design
assumes yes (no login item); if wrong, fall back to rescheduling on every
launch/quit and say so in Settings. Authorization is requested when the
reminder is enabled (it defaults on, matching iOS).

**Privacy cover:** deliberately **not ported** — see §5.

**§2.1 Folder & file access.** `NSOpenPanel(canChooseDirectories: true)` under
the sandbox is the powerbox: user selection grants access to exactly that
folder, with no permission prompt. **Places (issue #78, built):** Settings ▸
Places lists Downloads, Desktop, Documents and iCloud Drive, then every other
folder the user allowed, each with its status (allowed, not set up, access
lost, folder missing) and one button. Desktop, Documents, iCloud Drive and
other folders are allowed in the panel opened at that folder with a single
**Allow** button (clicking it with nothing selected grants the folder shown;
`MacFolderPicker.allow`) and kept as `.withSecurityScope` bookmarks +
`com.apple.security.files.bookmarks.app-scope`, with the `forgetBookmark` /
stale-re-save semantics of "Remember folders" (on by default). **Downloads is
the one standing grant**: read-only, through
`com.apple.security.files.downloads.read-only`; its Allow reads `~/Downloads`
once, which shows macOS's Files and Folders prompt, and the answer lives in
System Settings > Privacy & Security > Files and Folders, where the user can
turn it off (the row then says so and offers Open System Settings). Launch
restores every allowed place, not only the most recent one, and **Scan My
Mac** lists and scans all of them in one pass; a place it could not read is
named and the result reads as partial. **Drag-and-drop is a second
door into the same flow**: a folder dropped on the window
(`.dropDestination(for: URL.self)`) or Dock icon (`application(_:open:)`)
routes into the existing `selectFolder()` path. Note (judge-verified nuance):
drop-provided URLs carry *implicit* sandbox extensions — the security-scope
bracketing needs a variant, not a copy, of the bookmark-resolved path.
`FileMaterializer` ports as-is; add cancellable progress for large iCloud
downloads. **Desktop scale (threat-model D-1 stops being "accepted-low"):**
users will drop `~/`. Ship in v1: live find-pass progress ("walked N files")
with Cancel, an **up-front advisory above ~25k files** ("This folder has N
files — scanning may take a while — Continue / Choose a smaller folder"), and
the Table below. The scan loop keeps
the hash/mtime hook.

**§2.2 Find documents / §2.6 large-folder ergonomics.** Same
`MobileFindDocuments` call and engine-gated scannability. The document list
becomes a **SwiftUI `Table`** with sortable columns (Name / Kind / Size /
Findings / Status): sort-by becomes column headers, group-by (None / File
type / Findings) a toolbar menu, search a toolbar `.searchable` field —
`DocumentOrganizer` logic reused byte-for-byte. Same "N files seen · M skipped"
header; skipped count opens the Skipped view. **[verify P0]** Table
performance at 50k–100k rows with per-row chip views — a known SwiftUI cliff;
keep an `NSTableView`-representable fallback plan. Pull-to-refresh has no
desktop idiom: the toolbar Refresh + ⌥⌘R carry the same re-find + re-detect +
**delta banner** ("N new · M removed", 4 s) behavior.

**§2.3 Scan.** Same prominent "Scan N files for sensitive data" action, same
per-file incremental progress with Cancel (Esc — `.cancelAction`), same bottom
`ResultsSummaryBar` ("No sensitive data found" green / "N findings in M
files" + red "K high-risk — review now" + "Review findings ›"), same risk
banner with coverage caveat and the orange partial-results line, same
"Couldn't read that folder" and "No detectors enabled" alerts (Open Settings
opens the Settings scene). Fail-loud unreadable accounting is Go/Core and
unchanged.

**§2.3.1 Photo / OCR.** Vision `VNRecognizeTextRequest` is identical
(`.accurate`, no language correction). Mac input priority reorders: **primary**
= drag image files onto the Photos tile + `NSOpenPanel` restricted to image
UTTypes (Mac screenshots live on the Desktop as files); **secondary** =
`PhotosPicker` (macOS 13+, Photos library, same 100-cap/ordered). All three
feed the existing pipeline unchanged: bytes → `PhotoScanCache`-keyed OCR →
protected scratch (`scan-ocr-<UUID>`, 0700/0600, backup-excluded) → engine →
`defer` delete. Content-hash identity (`photo:<FNV-1a>`), clean-photo
non-retention, rescan/reset semantics, `photos://scan` Insights recording:
verbatim. The photo results list is a **sidebar section** (Photos, ⌘3) — a macOS sheet
renders no window toolbar, so a modal host silently lost the reveal control and
the overflow menu — and a photo's findings + source image are an **in-window
push** (`navigationDestination`), exactly like the folder scan's
`FileFindingsView`, with trackpad magnify plus explicit ⌘+/⌘−/⌘0 zoom for
mouse-only Macs. The source image is withheld until values are revealed (it is a
picture OF the sensitive text), and
`sharingType = .none`. Per-photo reveal state machine
(`revealedByPhoto`/`shownByPhoto`/`clearIfNoneShown`) ports verbatim.
Roadmap note: ask upstream for a `ScanText` in-memory entry point so OCR text
never touches disk at all — an optimization, not a blocker.

**§2.4 Per-file findings detail.** SharedUI verbatim: section order
(error / incomplete / clean / AI / findings), `FindingRow` anatomy, verdict
collapsing, rationale, per-finding reveal gating (revealing one never uncovers
siblings), the 8 s failsafe, spinner/disabled states, photo-row special-casing.
**Explicitly carried: the "Not yet scanned" state** — clicking an unscanned
file shows the Scan-now affordance with live in-place progress. **Do not
replicate defect #1:** the green "No sensitive data" section is gated on
`!file.incomplete` from day one, and the facade forwards the engine's
`IncompleteReason` so the amber banner says *why* (the field already exists in
the pinned engine — a `mobile-shared/scan.go` change, no engine bump; fixing
it in shared code heals iOS in the same commit). Copy: the context-menu
Copy Value / Copy Masked Value routes through `SecureClipboard` as on iOS —
**and so must ⌘C** — CLOSED. `FindingRow`'s value text used
`.textSelection(.enabled)` unconditionally, so a revealed value was freely
copyable via ⌘C / Edit ▸ Copy straight to `NSPasteboard`, with no expiry timer,
no `changeCount` check and no terminate/launch reaper: the expiry guarantee was
silently bypassed. Fixed by gating selectability on whether the raw value is
showing (`ferretTextSelection(enabled: !showingRaw)`) — a MASKED value stays
selectable, a revealed one is not, leaving the context-menu Copy as the only
path for a secret. Chosen over intercepting the responder-chain `copy(_:)`
because it removes the bypass entirely rather than racing it, and it applies to
iOS too (selection there offers the same Copy callout). Pinned by
`RevealedValueCopyPathTests`, which fails if a second unconditional
`.textSelection(.enabled)` reappears. The dormant `focusFindingID` deep-link gets wired
(All Findings / Dashboard drill-ins land on the exact finding, expanded) —
convergence with shipped Android behavior, mechanism already complete.

**§2.5 All Findings.** Opens as a **separate window** (⇧⌘F and from the
results bar) — a long-lived browse surface reads wrong as a modal on Mac.
Same Findings/Files modes, same 5-group / 4-sort Organize menu, same chips and
search, Reveal All / Hide All, the revealed-scoped AI batch, and
`maskAllRevealed()` re-anchored from `onDisappear` to window close. The
dormant `filterType`/`filterVerdict` chips get wired from row/section context
menus ("Filter by Credit Card") — pointer UI finally justifies the existing
scaffolding.

**§2.7 Skipped files.** Window-modal sheet (detents don't exist); same
reason-grouped list, icons, copy, empty state.

**§2.8 Settings.** `Settings` scene with tabs mapping the iOS sections;
all 13 persisted keys and the 19 engine-sourced detector toggles (disabled-set
storage, Enable/Disable all, subtitles, per-detector icons) unchanged.
Appearance: System/Light/Dark via **`NSApp.appearance`** (`nil` = System) —
process-wide including sheets/panels, reverts cleanly; the entire iOS
`WindowStyleApplier` workaround dissolves into ~3 lines. Privacy section
copy is re-worded for the Mac ("your Mac", FileVault at-rest posture) and the
clipboard footer is **honest** (see §5.3). AI section uses Mac capability
strings. Usage Statistics disclosure row unchanged. Notifications section
unchanged (7/14/30). New (idiom accommodation, recorded in §5's register):
**"Show exposure badge on Dock icon"** toggle, default on — display preference
only; the number and its semantics are untouched.

**§2.9 Housekeeping.** iOS has no user-file deletion (verified — the header
comments are aspirational); macOS ships none. The SPEC's open product decision
about Android's session "Remove" is **recorded in the §5 divergence register
as still-open** — a third platform must not silently auto-decide it.

**§2.10 App identity / debug hooks.** Same icon. `LaunchOptions`
(`ProcessInfo` args under `#if DEBUG`) ports verbatim — `-seedDemo`,
`-seedLarge`, `-demoFolder`, `-autoScan`, `-seedPhotos`, `-openFile`,
`-reveal`, `-expandFirst`,
`-openSkipped/-openAllFindings/-openDashboard/-openInsights`,
`-noAutoDashboard`, `-groupBy`, `-theme`, `-noTelemetry` — seeding into the
container tmp dir. `-seedPhotos` remains the only way to drive out-of-process
pickers in XCUITest (which supports macOS app targets).

**§2.11 Dashboard.** Its own **window** (⌘D / Dock menu / post-scan). Gauge,
four drillable stat tiles, Findings-by-Type bars, the four-segment File Health
bar, typed `DashboardDest` drill-downs with sort menus: SharedUI verbatim.
**Auto-open policy kept, Mac-tempered:** a user-initiated scan opens (or
brings forward) the Dashboard window once — never stealing focus from another
app; silent rescans never do (same `autoShowDashboardOnScan` arming); the
one-runloop-tick deferral hack dies (window presentation doesn't race).
Recorded as a §5 divergence row (bring-forward vs sheet-pop). Export toolbar →
format popover → `NSSavePanel` / share. **Dock badge** = current exposure
total, via **`NSDockTile.badgeLabel`** — not `UNUserNotificationCenter.
setBadgeCount`, which would gate the default-on badge behind a notification
permission prompt (judge-caught). Same semantics: not cleared on open, zeroed
by Clear History or a cleaner re-scan.

**§2.12 Insights.** Sidebar destination (optionally its own window).
`InsightsStore` + Swift Charts port nearly untouched: tiles with the
Active-vs-All-Time disambiguation, trend chart (Catmull-Rom line + new-per-scan
bars), All-Time Breakdown by Type/Risk/Location, flat/week/month history,
1000-cap, non-destructive load + corrupt backup, Clear History with the
reset-generation guard (badge cleared, `WidgetData.clear()`). **Ship gate:
implement `FindingSignature.occurrence` in Core from day one** per the
Android-fixed spec — per-group occurrence index assigned in deterministic
order, `decodeIfPresent ?? 0` (legacy history must not vanish), confidence
excluded from identity, never `Finding.ordinal` — plus the invariant test
`totalUniqueFindings >= currentExposure.total`. Fixing it in Core heals iOS in
the same commit (coordinate the release so histories stay comparable).

**§2.13 On-device AI second opinion.** Foundation Models is native on
macOS 26 — **already proven by this repo's `tools/ai-experiment`, which is a
macOS CLI**. Port verbatim, explicitly do not redesign (experiment-backed):
single-object `@Generable` schema, one finding per call, `maxConcurrent = 4`,
the jittered retry policy, sanitize/fence prompt-injection guards, the
coherence guard, **raise-only** `adjusted` mapping (likelyTest stays
advisory), contentKey dedup + fan-out + `CachingVerifier`, unchecked/Retry
honesty, per-finding and per-scan Undo with `syncEffectiveToInsights`, the
drop-vs-undo distinction, and every UI copy state. Changes: availability gate
`#available(macOS 26)` + Apple-silicon eligibility, Mac-worded capability
strings, memory-pressure cache wipes via `DispatchSource`. Never
`PrivateCloudComputeLanguageModel` (§7.1, unchanged).

**§2.14 Telemetry.** Same TelemetryDeck SPM SDK (its Package.swift declares
macOS support — verified), same closed Event enum (8 events incl.
`Scan.cancelled`), same typed no-String Param taxonomy, same
behavioral/sensitive bucket tables (`TelemetryBucketTests` runs on both
targets), same dormancy gates (empty `TELEMETRY_DECK_APP_ID_MACOS` xcconfig
injection, XCTest detection, `-noTelemetry`), DEBUG testMode. Two deliberate
deltas, following the Android precedent: install id =
`sha256(storedRandomUUID + macSalt)` (no `identifierForVendor` on macOS; a
UserDefaults-minted UUID preserves per-install semantics without hardware
correlatability — never the serial number or host UUID) with a **separate
committed salt** (distinct install-id space); and the entitlement split in §6.
BSC9 note: TelemetryDeck's endpoint is HTTPS/TLS 1.2+ — the one network path
satisfies the data-in-transit bar.

---

## 5. Privacy model on macOS — the deliberate redesign (§7)

The iOS model is built on OS mechanics macOS doesn't have (app-switcher
snapshot, scenePhase backgrounding, Data Protection classes, pasteboard
expiry). The macOS contract keeps every *invariant* and replaces the
*mechanisms*, honestly naming the two genuine downgrades.

**5.1 Re-mask triggers (authoritative, VM-owned via `LifecycleMonitor`).**
Revealed values and AI verdicts are wiped on: **app deactivate**
(`NSApplication.didResignActiveNotification` — losing key to another *app*
re-masks; switching among Ferret Scan's own windows does not), **screen lock**,
**screensaver start**, **system sleep**, **window close** of any
value-revealing surface, and **quit**. The `sceneActive` in-flight-reveal
drop guard ports unchanged (a reveal landing after deactivation is discarded).
Named residue (judge-caught): while the app is active, a revealed value in a
background *Ferret Scan* window stays revealed until that window closes or the
app deactivates — a state iOS cannot reach; sanctioned and documented in the
§5 register (bounded by `sharingType` and the user being present). Robustness
note: `com.apple.screenIsLocked` is an undocumented distributed notification —
observe screensaver start and session-resign as fallbacks and verify it fires
per macOS release **[verify P0]**.

**5.2 Capture exclusion instead of covers.** Every window that can render raw
values (main window, All Findings, Dashboard, photo viewer) sets
`NSWindow.sharingType = .none`, excluding it from other-process capture
(ScreenCaptureKit, screen recording, screen sharing). **Honest scope:**
user-initiated system screenshots and live Mission Control thumbnails are
*not* guaranteed excluded — behavior is macOS-version-dependent and not an API
contract. **[verify P0]** an empirical capture matrix (screenshot UI,
ScreenCaptureKit, screen sharing, Mission Control) before any privacy copy
claims exclusion; the copy is written from the test results, not from this
design. The iOS blanket privacy cover is dropped deliberately: macOS windows
stay visible while inactive, and blanking on every focus loss is hostile —
re-mask-on-deactivate already guarantees no raw value survives another app
coming forward. A "no-screenshot" guarantee is explicitly
not makeable on macOS.

**5.3 Clipboard (honest downgrade, engineered to the bone).** `NSPasteboard`
has neither `.localOnly` nor `.expirationDate`. `SecureClipboard` (same API,
Mac impl): write with `org.nspasteboard.ConcealedType` (+ TransientType) so
well-behaved clipboard managers skip it; record `changeCount`; a timer clears
at expiry **iff `changeCount` is unchanged** (never clobbers a newer copy);
clear on `applicationWillTerminate` if still matching; and — the crash/quit
hole the timer leaves — **persist the (deadline, changeCount) pair and run a
next-launch reaper** that clears a still-matching pasteboard, the clipboard
analog of the scratch launch reaper. Universal Clipboard cannot be excluded
per-item on macOS: the Settings footer and Privacy Policy say so
("Cleared by Ferret Scan after this time. Until then, macOS may sync copied
values to your other devices via Universal Clipboard."), and "Never" honestly
means "until overwritten or cleared at quit". ⌘C interception per §4 (§2.4).
Recorded as a §5 divergence: iOS expiry is OS-enforced; macOS expiry is
app-enforced with a launch reaper.

**5.4 Scratch & at-rest.** Scratch stays in the sandbox container's
`temporaryDirectory` (per-app, not world-readable `/tmp`), `0700/0600`,
Time-Machine-excluded, deleted per file in `defer` (peak plaintext ≈ one
file). Purge points: launch (reaper — the real backstop), folder change,
reset, value-window close, app hide, screen lock, and best-effort
`applicationWillTerminate`; the report sweep stays launch-only (a share may
stream). FileVault is the documented at-rest assumption; the Privacy Policy's
"protected at rest" claim is re-worded accordingly. Multi-user Macs: the
per-user sandbox container isolates history/scratch by construction — say so.

**5.5 The I-9 stdout leak is a ship gate.** The engine's bare `fmt.Printf`
(`internal/preprocessors/error_handling.go:309`) writes failed-extraction
messages **including the full file path** to fd 1, bypassing
`LogWriter = io.Discard` — measured inert on iOS, but the threat model
explicitly calls it real for a desktop target, and any folder of photos with
one corrupt EXIF hits it. Plan A: upstream one-line fix routing through the
configured LogWriter — but the engine pin is **blocked at v2.3.0** (newer main
regresses detection goldens), so this needs a requested backport/patch tag,
not just a merged PR. Plan B ships regardless: **`EngineStdoutGuard`** — a
serial queue wrapping every facade call that `dup2`s `/dev/null` over fd 1 for
the call's duration and restores it after. The redirect is process-global, so
all engine calls (scan loop, reveal, finder) are funneled through that queue;
Swift `os_log`/unified-log output is unaffected (it doesn't ride fd 1), and
`print()` during an engine call being swallowed is acceptable. Acceptance
test: scan a corrupt-EXIF fixture, assert empty fd-1 output. Also
**[verify P0]** re-measure I-8 (OS daemons logging opened-file paths in the
unified log) on macOS and disclose in the privacy copy.

**5.6 The other §7 invariants.** *Engine owns detection* — same facade, same
bands, deterministic Go-side sort and the ordinal-embedded `Finding.id` scheme
preserved by construction (Core is shared); the AI stays the sanctioned
raise-only advisory exception. *No engine code committed* — `go.mod` pin +
`go mod verify` gate the macOS bind identically. *Masked by
default* — reveal gating, masked-only PDF/CSV export, and decode-boundary
`displaySafe` neutralization are all shared code. SPEC cleanup while editing
(three stale spots, each verified against shipped code): §7.3's "down for
test/placeholder data" wording contradicts §2.13's binding raise-only
contract; §2.14's "complete" event list omits the shipped `Scan.cancelled`
event (`Telemetry.swift`); and §2.5 still says "iOS remains the single
finding-level list" although iOS shipped the Findings/Files `ResultsMode`
toggle (`AllFindingsView.swift`/`ResultsFilter.swift`) — fix all three in the
same SPEC edit.

---

## 6. Distribution & entitlements

App Sandbox in both channels. Entitlements: `com.apple.security.app-sandbox`,
`files.user-selected.read-write` (scans never modify files; the report export's
`NSSavePanel` needs a writable destination, which read-only does not grant),
`files.bookmarks.app-scope` (the panel-granted places, kept across launches),
`files.downloads.read-only` (Downloads, issue #78: **standing read-only access
the user approved** in macOS's Files and Folders prompt and can turn off in
System Settings > Privacy & Security > Files and Folders; the app reads the
folder only after its Places row's Allow, and reports a turned-off grant as
"access lost". Desktop and Documents have no sandbox entitlement and stay
panel-granted, and no temporary-exception entitlement is used),
`application-groups` (widget, when it ships), and
`com.apple.security.network.client` **only in the telemetry-enabled
release lane** — a dormant-telemetry build ships without it, making §7.1
("never send anything off-device") **OS-enforced**, strictly stronger than
iOS. Primary channel: Developer ID + Hardened Runtime + notarization (Go is
AOT — no exceptions needed); MAS optional later (the App Group ID decision in
§1 anticipates both). Real team signing throughout; CI needs an identity.

**Telemetry lane — IMPLEMENTED (2026-08-18).** The network split is real, via two
entitlement files selected per configuration: `FerretScanMac.entitlements`
(Debug/default — NO `network.client`, so a dev build is OS-guaranteed unable to
send) and `FerretScanMac.Release.entitlements` (adds `network.client`), wired
with `settings.configs.Release` in `ios/project.yml`. The macOS target links the
TelemetryDeck SPM package but reads its OWN `TELEMETRY_DECK_APP_ID_MACOS` xcconfig
variable — macOS is a SEPARATE TelemetryDeck app (its own dashboard and free-tier
quota), so the two platforms must never share an App ID — alongside
iOS; the install id is a stored random UUID (no `identifierForVendor`) hashed
with a separate committed salt (`Telemetry.installID`/`userSalt`). Dormant until
an App ID is injected — identical gate to iOS. Verified: a Release build with
`xcodebuild … TELEMETRY_DECK_APP_ID_MACOS=<uuid>` carries the App ID in Info.plist and
`network.client` in its signed entitlements, while the Debug build has neither.
To ship telemetry, inject the App ID into a Release build (CI arg or a
gitignored `ios/Config/Local.xcconfig`), exactly like the iOS release lane. iOS
telemetry is unchanged (its salt, IDFV path, and entitlements were not touched;
all macOS additions are `#if os(macOS)`-gated). Both platforms pass the same
19-test telemetry suite.

---

## 7. Parity contract (SPEC §5) with a third platform

Rewrite §5's rule to *"any user-facing feature added to one app must be added
to **all shipping platforms** in the same release"*, and replace prose
exceptions with a **platform divergence register** — a table where the feature
surface, options, wording, worst-first ordering, and masked-by-default safety
must match, and every sanctioned mechanical difference is named:

| Register entry (initial) | iOS | macOS |
|---|---|---|
| Navigation idiom | 3-tab shell | Sidebar split view + windows |
| Scan entry affordances | Home tiles, Quick Actions | + drag-drop, menu bar, Dock menu, App Intents |
| Settings-change rescan trigger | sheet dismissal | 750 ms debounced onChange |
| Dashboard auto-open | sheet auto-presents | window opens/brings-forward, never steals focus |
| Photo flow presentation | sheet from Scan tab + `fullScreenCover` viewer | Photos SIDEBAR SECTION + in-window push |
| Photo Dashboard auto-open | auto-presents on scan completion | never auto-opens; the summary banner opens it |
| Home launch pad | always shown (no sidebar exists) | first run only; the sidebar is the standing navigation |
| Clipboard expiry enforcement | OS (`expirationDate`, `.localOnly`) | app timer + changeCount + terminate/launch reaper; no Universal Clipboard opt-out |
| At-rest protection | Data Protection classes | container perms + FileVault assumption |
| Capture protection | snapshot privacy covers | `sharingType = .none` + re-mask-on-deactivate; same-app background-window residue sanctioned |
| Pull-to-refresh | `.refreshable` | toolbar Refresh + ⌥⌘R |
| Dock/app badge | UNUserNotificationCenter badge | `NSDockTile.badgeLabel` + display-only opt-out toggle |
| §2.9 "Remove" (Android) | *open product decision — still open; macOS does not auto-decide it* | — |
| Image/EXIF metadata recall | full | **FIXED — now identical (75).** Was 68 in the sandboxed slice; the engine's embedded-image temp extraction hit a sandbox-blocked, pre-sandbox `$TMPDIR` snapshotted by the gomobile Go runtime. Resolved by `Scanner.configureScratchDir()` → `SetScratchDir` (§5.4). |

**P0 canary result → RESOLVED (2026-08-18).** The canary caught the reference
10 MB `.docx` scanning to **75** on iOS but **68** on the macOS slice
(deterministic), confined entirely to embedded-media metadata (`IMAGE_SOFTWARE`,
`DOCUMENT_COMMENTS`, one `AUTHOR_INFO`, one metadata-embedded
`API_KEY_OR_SECRET`). Root-caused by isolation (documented in `docs/backlog.md`
and §5.4): the engine extracts images embedded in an Office doc to a temp file
(`os.CreateTemp("")`) to read their EXIF; under the macOS **App Sandbox** the
gomobile Go runtime had snapshotted a **pre-sandbox `$TMPDIR`**
(`/var/folders/.../T`) that the sandbox then denied, so those findings dropped.
It was NOT a build tag/CGO (nothing reads the `macos` tag) and NOT concurrency
(GOMAXPROCS 1/2/14 → 75); native `go test` and the iOS slice both = 75, and the
macOS slice read the SAME images perfectly as *standalone* files — proving the
in-doc temp path was the sole culprit. **Fixed** by pinning the engine's temp to
the app's writable dir at launch (§5.4). Both platforms now scan **75**;
`RealDocScanTests` asserts it on both.

FEATURES.md gains a macOS column. The parity ledger needs an explicit owner
(this workspace is iOS-scoped by standing rule; Android is owned elsewhere).

---

## 8. Testing

- **Ports unchanged (Core, run in the Mac bundle too):** DocumentOrganizer,
  FindingsOrganizer, DuplicateFindings, MaskValues, InsightsStore/InsightsDelta
  (delta assertion flips with the occurrence fix), TelemetryBucket/Expanded,
  DisplaySafeText, ValidatorMetadata, ReportGenerator content assertions,
  FindingVerifier (via `AIVerifier.override`), and DocumentFinder/Scanner/
  RealDocScan against the macOS framework — the permanent GOOS-tag canary,
  running the Go engine natively (faster than the simulator).
- **New per seam:** `LifecycleMonitor` mock tests (both impls);
  `SecureClipboardMac` (changeCount race, terminate clear, launch reaper);
  `FileProtectionMac` perms; `EngineStdoutGuard` (corrupt-EXIF fixture ⇒ empty
  fd 1); occurrence invariant (`totalUniqueFindings >= currentExposure.total`);
  bookmark round-trip across relaunch; ⌘C-bypass test
  (`RevealedValueCopyPathTests`, shipped).
- **UI tests:** XCUITest works for macOS targets; port
  Navigation/Reveal/Grouping/AllFindings suites against the new chrome reusing
  the same `LaunchOptions` hooks and accessibility identifiers ('Reveal',
  'RevealAll'). CI friction: runners must pre-grant Automation/Accessibility
  TCC — budget a setup task; until then, macOS UI tests run locally + on a
  pre-provisioned nightly runner.
- **Manual/P0 verification matrix:** capture-exclusion matrix (§5.2), UN
  notification delivery when not running, Table at 50k–100k rows, App Group
  consent on a signed build, `screenIsLocked` reliability, I-8 unified-log
  re-measure, golden corpus through the macos slice.

---

## 9. Phased plan (1 engineer, ~11–13 weeks)

> **Implementation status (2026-08-18).** P0–P4 are **built, tested, and
> running** on branch `feature/macos-app`: the macOS app compiles, launches,
> and scans end-to-end; the iOS suite stays green (129 unit + UI) and the macOS
> bundle runs 138 tests green (the shared pure-logic parity suite + new
> `MacLifecycleTests`, `SecureClipboardMacTests`, `MacHardeningTests` incl. the
> I-9 stdout canary). The P0 golden canary fired as designed and is resolved
> (image-metadata divergence, above).
>
> **Remaining (P5) — needs a human decision, not more code:**
> 1. the macOS **widget extension target** (the app already writes the snapshot +
>    calls `reloadAllTimelines`; the extension needs the App Group ID /
>    signing-team decision), and
> 2. the **notarization pipeline** (Developer ID certificate in secrets; the
>    macOS release lane builds Release and verifies App-ID injection but
>    deliberately stops short of signing — see release-macos.yml's header).
>
> **DONE since this was written:** the **telemetry-enabled release lane**
> (`network.client` in a Release-only entitlements file + App-ID injection +
> `.github/workflows/release-macos.yml`, with separate iOS/macOS App IDs), and the
> **macOS XCUITest** suite (`macos/FerretScanMacUITests` plus
> `ios/FerretScanUITestsShared`, a parity suite compiled into BOTH UI-test targets
> so a cross-platform rule is asserted against both apps from one definition).
>
> **Not yet in CI:** no workflow runs the Xcode suites on either platform — main
> has an Android unit-test lane but there is no iOS/macOS equivalent, so these
> tests are local-only. The macOS UI tests additionally need the CI TCC work this
> document files under P5 risk 6.

| Phase | Work | Exit criteria | Size |
|---|---|---|---|
| **P0 — De-risk spike** | `bind.sh macos`; golden corpus + facade tests through the macOS slice (GOOS audit); `EngineStdoutGuard` + fixture test; **App Group ID decision**; Table 50k–100k perf spike; capture/notification/screenIsLocked empirical checks; FoundationModels smoke (ai-experiment already passes) | Goldens match iOS; stdout test green; verification matrix answered | 1–1.5 wk |
| **P1 — Refactor in place** | Core/SharedUI/Platform split (move-only commits, iOS tests green each step); seams: `LifecycleMonitor`, `PlatformImage`, clipboard/protection/bookmark/theme forks; **occurrence + incomplete-banner fixes in Core** (heals iOS same commit) | iOS suite green; new invariant tests green on iOS | 2 wk |
| **P2 — Mac skeleton** | project.yml targets, `Makefile.macos`, `MacRootView` split view, NSOpenPanel + drag-drop, find → Table → scan end-to-end, scratch/purge lifecycle, delta banner, not-yet-scanned state | Folder scan E2E on a real Mac; peak-plaintext audit | 2 wk |
| **P3 — Findings & privacy** | File detail / All Findings window / Skipped; reveal + re-mask triggers + `sharingType`; `SecureClipboardMac` incl. ⌘C interception + reaper; Dashboard window + auto-open; `MacPDFRenderer` + NSSavePanel/share export | Privacy test suite green; §5.2 copy written from test results | 2–2.5 wk |
| **P4 — Shell completeness** | Home, Insights, Settings scene + debounced rescan, About/legal Mac wording pass (every "iPhone/phone" string), reminder + Dock badge, menu bar/Dock menu/App Intents, photo/OCR (drop + panel + picker, in-window push viewer), AI second opinion | §2 walk checklist 100% | 2.5 wk |
| **P5 — Periphery & ship** | Widget target, telemetry (salt, stored-UUID id, entitlement lanes), threat-model macOS addendum (I-8/I-9 closure, D-1 mitigation, capture matrix), SPEC §5/§7 + FEATURES.md edits, UI tests + CI TCC, notarization pipeline | Notarized build; parity register merged | 2–2.5 wk |

---

## 10. Risks, ranked

1. **GOOS=ios dependency fallout** in the engine tree — P0's golden runs exist
   to find it; the Mac-bundle Scanner tests keep it found.
2. **I-9 upstream timing** — the pin is blocked at v2.3.0, so the upstream fix
   needs a backport; `EngineStdoutGuard` ships regardless and is the gate.
3. **SwiftUI Table at desktop scale** — P0 spike; NSTableView fallback planned,
   since §2.6 is a §2 feature, not a nice-to-have.
4. **Clipboard invariant downgrade** — engineered to the practical limit
   (timer + terminate + launch reaper + ConcealedType) and honestly worded;
   still weaker than iOS and recorded as such.
5. **App Group / signing channel coupling** — decided in P0 by design; the
   failure mode (stranded widget data) is unrecoverable later.
6. **CI TCC for macOS UI tests** — contained to P5; unit coverage carries the
   invariants regardless.
7. **Re-mask-on-deactivate UX** — conservative default keeps §7.2 verbatim;
   any relaxation is a one-line policy change *with* a SPEC register edit,
   never silent drift.
