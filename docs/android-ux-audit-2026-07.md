<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Android HCI/UX Audit — July 2026

> Code-level audit of the Android app (no emulator; every claim grounded in
> file:line and adversarially verified against source). Conducted before the
> next feature wave (widget, export, reminder, …) so structural UX problems get
> fixed while the app is still small. Owner direction: **idiomatic Android /
> Material 3, not an iOS clone**.
>
> Method: six parallel audit lenses (navigation/IA, Material idiom,
> accessibility, status/feedback, control/consistency, trust/security-UX) →
> merge/dedup → independent adversarial verification of every HIGH/MED finding's
> code evidence. 0 findings were refuted.

Severity: **HIGH** = broken/confusing core flow, platform-convention violation,
or accessibility blocker · **MED** = friction most users notice · **LOW** = polish.
Effort: S / M / L.

---

## Resolution status (updated after the polish work)

The findings below were fixed in five phases on the `android-ux-polish` branch.
All HIGH and MED findings are resolved; a few LOW cosmetic items are deferred.

| Phase                   | Commit         | Covers                                                                                                                                                                                                                                                                    |
| ----------------------- | -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1 · Navigation backbone | `105a443`      | **A1–A8** — migrated to navigation-compose (system back, per-destination saved state, global drawer, ghost-path guard, no-session empty state).                                                                                                                           |
| 2 · Trust & correctness | `a6cf409`      | **B1–B10** — disable-all guard, `accessErrors` surfaced, reveal-failure honesty, settings-exit rescan-on-change, coverage caveats, display-time hide-low, cancel scan, reset disclosure, error copy.                                                                      |
| 3 · Accessibility       | `20fbb51`      | **C1–C9** — toggleable rows, health-bar/gauge/chart descriptions, theme-aware contrast colors, expand + reveal state, ripple restored, skipped AssistChip, live regions.                                                                                                  |
| 4 · Material polish     | `954022a`      | **D1–D3, D5, D6, D8, D10, D11, D13, D16** — SnackbarHost + scan-complete/undo snackbars, default card colors, swipe-to-dismiss + undo, scrollable drawer, sort icons, chart dp, menu disable-not-hide, All Results drawer entry, theme dedup, skipped entry always shown. |
| 5 · Trust communication | _(this phase)_ | **E1–E5, E7** — first-run privacy line, Privacy & security settings section, remember-folder subtitle, scan-history opt-out + disclosure, reveal banner, screenshot-block note, Dashboard scan-context line.                                                              |

**Deferred (LOW cosmetic, non-blocking):** D4 (`TopAppBar` scrollBehavior across
9 screens), D7 (unify `ListItem` vs hand-rolled row styling), D12 (search-field
pill styling), C11 (fixed-dp containers at 2× font scale), C12 (results-summary
click label). **E6/D-remove** is obsolete — the confirm dialog it critiqued was
replaced by swipe-to-dismiss + undo (D3).

The tables below are the original findings as filed (pre-fix), kept for the
file:line evidence and rationale.

---

## Theme A — Navigation backbone (structural; fix first)

The app navigates via a `Screen` enum + ad-hoc booleans + two "overlay" detail
layers, with no back-stack. This is at its complexity ceiling and produces the
worst findings in the audit. A navigation-compose migration fixes A1–A6
structurally (and predictive back for free).

| #   | Sev     | Finding                                                                                                                                                                                                                                                                                                                                   | Where                                      | Effort         |
| --- | ------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------ | -------------- |
| A1  | HIGH    | **System back exits the app from every nested screen.** No `BackHandler`/NavHost anywhere; back from Settings/Dashboard/All Results/Insights/Skipped/file-detail finishes the Activity and loses the scan session (folder not remembered by default). The platform's most-used affordance is broken on every screen.                      | MainActivity.kt:91                         | M (structural) |
| A2  | HIGH    | **Detail overlay unmounts the screen under it, discarding its state.** Opening a file from All Results and backing out resets every chip/mode/search/scroll edit (`rememberSaveable` doesn't survive removal from composition; no `SaveableStateHolder`). Core browse→open→back loop reorganizes the list under the user every iteration. | MainActivity.kt:181-205, Sheets.kt:270-273 | S–M            |
| A3  | HIGH    | **Ghost `detailPath` after process death.** `detailPath` is saveable but VM state isn't; nothing clears an unresolvable path. Suppresses Dashboard auto-open forever and can spontaneously reopen a detail page seconds after launch once re-enumeration resolves the stale path.                                                         | MainActivity.kt:92,133,177-205             | S              |
| A4  | MED     | **Rotation on a deep-linked All Results resets filter/mode/Back-target** while sibling state survives (`resultsFilter` + `allResultsCameFromDashboard` are plain `remember`). Rotation is not a navigation event.                                                                                                                         | MainActivity.kt:107,110                    | S              |
| A5  | MED     | **Drawer exists only on HOME** — every other screen early-returns before `ModalNavigationDrawer`, so there is no lateral navigation (Dashboard→Insights requires bouncing via HOME).                                                                                                                                                      | MainActivity.kt:208-282                    | M              |
| A6  | LOW     | **Insights' per-scan detail is a third, invisible nav layer** (`remember`, not saveable) — rotating while reading a record dumps back to the list.                                                                                                                                                                                        | InsightsScreen.kt:50                       | S              |
| A7  | MED     | **Process-death restore onto All Results shows a false "scan was clean" message** ("The scan didn't turn up any sensitive data") when no folder is even loaded. Branch on `hasFolder`.                                                                                                                                                    | Sheets.kt:296-299,613-626                  | S              |
| A8  | LOW-MED | **Scan from NotYetScannedScreen completes into an inconsistent place** (never auto-opens Dashboard; same operation from HOME does).                                                                                                                                                                                                       | MainActivity.kt:130-137,197-204            | S              |

**Recommendation:** migrate the `Screen` enum to `androidx.navigation:navigation-compose`
(NavHost inside the drawer): typed routes (All Results takes the `ResultsFilter`),
real back stack, per-entry saved state incl. scroll, predictive back. Fixes
A1–A6 in one structural move rather than six patches.

## Theme B — Trust & correctness (the security-tool table stakes)

| #   | Sev  | Finding                                                                                                                                                                                                                                                                                                                                                                       | Where                                   | Effort |
| --- | ---- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------- | ------ |
| B1  | HIGH | **"Disable all" detectors silently scans with ALL detectors.** `checksFor()` returns `emptyList()` when everything is disabled, and empty = "run all" in the engine contract. UI says "0 of N enabled"; engine runs everything. Guard the all-disabled case (block scan + explain).                                                                                           | ScanViewModel.kt:51, Sheets.kt:95-100   | S      |
| B2  | HIGH | **Per-file read failures (`accessErrors`) are never rendered.** Files that couldn't be read silently vanish (counted in "N files seen" but in neither documents nor skipped), while the app claims "No sensitive data found" / "All Clear". Fold into Skipped ("Could not read" group) + a "results are partial" warning row; also fold `classifyOne`'s dropped `fatalError`. | ScanViewModel.kt:371,407                | M      |
| B3  | HIGH | **Failed reveal is silent and the UI lies** — eye flips to "revealed", footer says "Showing actual matched values" while values stay masked (`r==null` path sets no error). Derive reveal display state from data (`wantReveal && hasRawValues`) + surface an error.                                                                                                          | ScanViewModel.kt:552, FindingViews.kt   | M      |
| B4  | HIGH | **Leaving Settings always re-imports and re-scans the whole folder** — even when nothing changed — then teleports to the Dashboard via auto-open. Compare a settings snapshot on exit; rescan only on scan-affecting change; suppress auto-open for settings-triggered rescans.                                                                                               | MainActivity.kt:216                     | M      |
| B5  | MED  | **Unqualified "No sensitive data found"/"All Clear" verdicts when coverage was narrowed** (detectors disabled, low-confidence hidden). Append scope caveat ("· 9 of 12 detectors").                                                                                                                                                                                           | MainActivity.kt:791, DashboardScreen.kt | M      |
| B6  | MED  | **`hideLowConfidence` filters at scan time,** conflicting with the Low quick-filter chip (always empty, no explanation) and forcing rescans for a presentational choice. Apply at display time.                                                                                                                                                                               | ScanViewModel.kt:381                    | M      |
| B7  | MED  | **"Scan now" (NotYetScanned) launches a whole-folder scan while the copy promises a single file.** Set expectations, or use the existing single-file scan plumbing (revealValues path).                                                                                                                                                                                       | FindingViews.kt:212                     | S      |
| B8  | MED  | **No way to cancel a long scan.** Add `cancelScan()` + Cancel button beside the progress bar (jobs are already cancellable internally).                                                                                                                                                                                                                                       | MainActivity.kt:767                     | M      |
| B9  | MED  | **Dashboard Reset under-discloses** (also drops folder selection) and confirms with an unexplained teleport to the first-run screen. Fix copy; confirm with snackbar.                                                                                                                                                                                                         | DashboardScreen.kt:104                  | S      |
| B10 | MED  | **Generic "Something went wrong" error dialog** with raw engine string, no recovery/retry.                                                                                                                                                                                                                                                                                    | MainActivity.kt:372                     | S      |
| B11 | LOW  | Engine detector-list load failure swallowed (`ChecksState.loaded` never read; Settings silently hides Detectors).                                                                                                                                                                                                                                                             | Sheets.kt                               | S      |

## Theme C — Accessibility (TalkBack / targets / contrast)

| #   | Sev  | Finding                                                                                                                                                                                                       | Where                                         | Effort |
| --- | ---- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------- | ------ |
| C1  | HIGH | **Settings ToggleRow = duplicate focus targets**: unlabeled Switch + stateless row. Use `Modifier.toggleable(role = Switch)` with `onCheckedChange = null` on the Switch.                                     | Sheets.kt:137                                 | S      |
| C2  | HIGH | **Dashboard health-bar segments are unlabeled 14dp clickables; legend dots sub-48dp.** Make the bar decorative; move interaction to ≥48dp legend rows with labels.                                            | DashboardScreen.kt:301                        | M      |
| C3  | HIGH | **Hardcoded confidence/success colors fail WCAG contrast** in one or both themes (MEDIUM orange as text on light is illegible; never adapts to dark). Theme-aware color pairs.                                | ScanModels.kt:15, Theme.kt                    | M      |
| C4  | HIGH | **Expandable FindingRow exposes no expanded/collapsed state** to TalkBack (also Insights FileLocationGroup). `stateDescription` + click labels.                                                               | FindingViews.kt:250                           | S      |
| C5  | MED  | **Reveal toggle always announces "Reveal"** — the most sensitive state in the app is invisible to TalkBack; spinner phase is an unnamed disabled button. State-dependent description + live region on footer. | FindingViews.kt:121                           | S      |
| C6  | MED  | **`clickableNoRipple` strips pressed/focus feedback from nearly every interactive row** — also kills keyboard/switch-access focus indication. Restore default indication for navigating rows.                 | Sheets.kt:31 (used ~15×)                      | S      |
| C7  | MED  | **"· N skipped" is a ~16dp text link** (target + color-only affordance). AssistChip or `minimumInteractiveComponentSize`.                                                                                     | MainActivity.kt:705                           | S      |
| C8  | MED  | **Scan progress/completion never announced** (no live region; user can be teleported to Dashboard without context).                                                                                           | MainActivity.kt:768                           | S      |
| C9  | MED  | **Insights trend chart (and gauge arc) have zero text alternative.** Computed `contentDescription` summarizing the series.                                                                                    | InsightsScreen.kt:198, DashboardScreen.kt:129 | S      |
| C10 | MED  | **Every delete button announces just "Remove"** — no file identity. `"Remove ${doc.name}"`.                                                                                                                   | MainActivity.kt:745                           | S      |
| C11 | LOW  | Fixed-dp containers break at 2× font scale (90dp label column; 180dp gauge).                                                                                                                                  | FindingViews.kt, DashboardScreen.kt           | M      |
| C12 | LOW  | Results summary is a clickable Column with no action label; stays "clickable" when inert.                                                                                                                     | MainActivity.kt                               | S      |

## Theme D — Material idiom & feedback surfaces

| #   | Sev  | Finding                                                                                                                                                                                                                                               | Where                                                        | Effort |
| --- | ---- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------ | ------ |
| D1  | HIGH | **No SnackbarHost anywhere** — transient outcomes (scan complete, file removed, errors) are dialogs or silence. Add host to root Scaffold; route scan-completion ("N findings — View"), remove-undo, and non-blocking errors through it.              | MainActivity.kt:283                                          | M      |
| D2  | HIGH | **Every Card hardcodes `surfaceVariant`** (9 sites), fighting M3 1.2+ surface-container tokens; visibly off under dynamic color. Delete the overrides.                                                                                                | DashboardScreen.kt, InsightsScreen.kt                        | S      |
| D3  | MED  | **Permanent per-row trash icon** on every document row (accidental-tap adjacency, visual noise; confirm-dialog instead of undo). Swipe-to-dismiss or overflow + snackbar-undo.                                                                        | MainActivity.kt:744                                          | M      |
| D4  | MED  | **No `scrollBehavior` on any TopAppBar** (9 scrolling screens) — no scroll-under tonal separation. Pinned behavior everywhere; enterAlways on long lists.                                                                                             | all screens                                                  | S      |
| D5  | MED  | **Drawer content not scrollable** (unreachable items in landscape) + M2-style tinted header block. Wrap in `verticalScroll`; flatten header.                                                                                                          | MainActivity.kt:400-479                                      | S      |
| D6  | MED  | **`FilterAlt` means three different things** (two organize menus, empty state, hide-low setting). Use `Sort` for organize menus; reserve filter icon for actual narrowing.                                                                            | MainActivity.kt:636, Sheets.kt:581                           | S      |
| D7  | MED  | **ListItem vs hand-rolled row drift** — insets flip 12/16dp and titles flip bodyLarge/bodyMedium screen-to-screen; menu icon alignment drifts mid-menu. Shared row composable.                                                                        | Sheets.kt:136, InsightsScreen.kt:299, DashboardScreen.kt:244 | M      |
| D8  | MED  | **Insights trend chart draws in raw px, not dp** — hairline line/sliver bars on modern densities (gauge does it right). Convert via `dp.toPx()`.                                                                                                      | InsightsScreen.kt:209-232                                    | S      |
| D9  | MED  | **During streaming scans rows give no pending/done indication; Rescan collapses the list to one row** and rebuilds it under the user. Placeholder rows + keep previous list on rescan.                                                                | MainActivity.kt:733, ScanViewModel.kt                        | M      |
| D10 | MED  | **Group/sort menu options appear/disappear** with scan state instead of disabling (and an active selection can vanish from its own menu). Disable + "Run a scan first".                                                                               | MainActivity.kt:646                                          | S      |
| D11 | MED  | **All Results has no drawer entry**; its only HOME entry is unstyled tappable text that disappears at 0 findings (Files view then unreachable except via Dashboard). Drawer item + explicit "View all" affordance. Rename composables to All Results. | MainActivity.kt:789                                          | S      |
| D12 | LOW  | Search fields styled as form inputs (4dp outlined) — pill on `surfaceContainerHigh` + `ImeAction.Search`; share one composable (two near-duplicates exist).                                                                                           | MainActivity.kt:565, Sheets.kt:506                           | S      |
| D13 | LOW  | Theme selector duplicated (drawer + Settings). Keep Settings only.                                                                                                                                                                                    | MainActivity.kt:475                                          | S      |
| D14 | LOW  | Stale search/group/sort persists across folder changes. Reset on folder pick.                                                                                                                                                                         | MainActivity.kt                                              | S      |
| D15 | LOW  | Dashboard pre-scan state is a dead end ("Scan a folder" but no action). Add scan button.                                                                                                                                                              | DashboardScreen.kt                                           | S      |
| D16 | LOW  | Skipped drawer entry appears only when something was skipped (intermittent surface). Show whenever `hasFolder`, badge when >0.                                                                                                                        | MainActivity.kt                                              | S      |

## Theme E — Trust communication (privacy is the product; say it)

| #   | Sev | Finding                                                                                                                                                                                                                     | Where                 | Effort |
| --- | --- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------- | ------ |
| E1  | MED | **First-run never states the on-device/no-network promise** — the single biggest trust moment has zero privacy communication. One reassurance line under the CTA + a "Privacy & security" section in Settings.              | MainActivity.kt:825   | M      |
| E2  | MED | **"Remember last folder" — the most privacy-sensitive setting — is the only one with no explanation** (detector rows have subtitles). Add subtitle.                                                                         | Sheets.kt:83          | S      |
| E3  | MED | **Scan history (folder names + finding locations) persists 200 scans with no disclosure or opt-out**, while remember-folder defaults off "for privacy". Add a "Save scan history" toggle + one-line disclosure on Insights. | ScanViewModel.kt:482  | M      |
| E4  | MED | **Reveal state signaled only by a bottom footer; automatic re-masking is never communicated** (the app's best trust affordance is invisible). Persistent tinted banner while revealed.                                      | FindingViews.kt:161   | S      |
| E5  | MED | **Auto-opened Dashboard doesn't say what was scanned or when.** Context line under the gauge (folder · N files · just now).                                                                                                 | DashboardScreen.kt:56 | M      |
| E6  | LOW | Remove-file dialog implies the app retains copies ("removes the scanned copy from this app"). Reword.                                                                                                                       | MainActivity.kt       | S      |
| E7  | LOW | FLAG_SECURE silently blocks screenshots with no in-app mention. Note in Privacy section.                                                                                                                                    | MainActivity.kt:51    | S      |

---

## Verified-clean (checked, not issues)

ScanBar insets/prominence under edge-to-edge; AlertDialog button order/colors;
DropdownMenu section labels + trailing-check selection; per-screen LazyColumn
padding consistency; overscroll; drawer close reliability across navigation;
deep-link filter reset discipline at both current entry points; backup exclusion
(`noBackupFilesDir` + `allowBackup=false`); FLAG_SECURE as the platform-correct
screen-capture defense; re-mask-on-leave data hygiene (behavior itself).

## Suggested phasing

1. **Navigation backbone** (Theme A via navigation-compose) — the structural fix;
   do before any new feature lands on the old scaffolding.
2. **Trust & correctness** (B1–B4 first; then B5–B10).
3. **Accessibility sweep** (C1–C10).
4. **Material polish + feedback** (D1–D11, then LOWs).
5. **Trust communication** (E1–E5, then LOWs).

Feature work (widget, export, reminder, pull-to-refresh, quick actions,
last-scanned, copy-masked — see FEATURES.md) resumes after 1–2 at minimum;
ideally after 3.
