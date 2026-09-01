<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ferret Scan Mobile — Backlog

Working list of outstanding and proposed work. Feature tiers/status live in
[`FEATURES.md`](../FEATURES.md); this is the running to-do with ideas and notes.

## Recently shipped (iOS)

- **Native macOS app (PR #12, merged 2026-08-19)** — SwiftUI-on-AppKit, sharing the
  iOS sources and the gomobile-bound engine: sidebar shell (Home / Files / Photos /
  Insights, ⌘1–⌘4), sortable document `Table`, Dashboard + All Findings windows,
  NSOpenPanel + drag-and-drop, menu bar + Dock menu, macOS clipboard/file-protection/
  window-capture forks, PDF export, AI second opinion. Also in that PR:
  - engine pinned to the published **v2.3.2** tag (was a pseudo-version); the docx
    golden holds at 75/64 on both platforms.
  - **⌘C bypass closed** — a revealed value was selectable, so the keyboard copied it
    straight to the pasteboard with no expiry/reaper. Selection is now gated on
    whether the raw value is showing. NOT platform-guarded: iOS had the same hole.
  - **stderr added to the I-9 guard** — v2.3.2 moved the leaking write from stdout to
    stderr, out from under a stdout-only redirect. Both fds are guarded now, plus a
    Go tripwire that fails if the write moves again or is fixed upstream.
  - **false-clean fixed** — an INCOMPLETE file with 0 findings claimed "No sensitive
    data detected" alongside the partial-scan banner. Shared view, so both platforms.
  - **photo source image withheld until reveal** — the photo IS a picture of the
    sensitive text; showing it beside masked rows defeated the masking.
  - **iOS copy says "device", not "phone"/"iPhone"** — the app is universal, so those
    six strings were false on iPad. Pinned by `DeviceNeutralCopyTests`.
  - **CI: `tests-apple.yml`** runs the iOS + macOS unit suites and the Go tests on
    every PR. Nothing ran them before, which is how several of the above shipped.
  - **macOS release lane packages a launchable download** (`ditto` zip + README with
    the quarantine step); ad-hoc signed, internal-testing only.

- **UX / navigation redesign** — 3-tab shell (Home / Scan / Insights) with a
  persistent Home landing (risk cards + "Scan Something" launch pad + recent
  scans), Settings in Home's nav bar. Cross-area moves are 1 tap; post-scan lands
  on results with a risk banner (dashboard auto-opens only for user-initiated
  Scan-tab scans). Launch-pad tiles wired (Photos = Home sheet, Folder = Scan
  handoff); AllFindings has a Done button; Quick Actions wired. Files:
  `RootTabView.swift`, `HomeView.swift`, `ThreatLevel.swift`.
- **Photo / OCR scan** — Vision-based, on-device, content-hash finding identity.
- **Appearance** — window-level System/Light/Dark (cascades to sheets, reverts).
- **Clipboard privacy** — copy raw only after Reveal + configurable auto-clear.
- **Insights refactor** — Active-findings trend, grouped Scan History
  (flat/week/month), 1000-record cap, non-destructive load.
- **Audit hardening** — three fix-and-verify loops closed reveal/dedup/nav/privacy
  bugs (photo-reveal low-filter, ForEach id collisions, app-switcher snapshot
  covers, reset-during-scan race, scan re-entrancy). Full unit + UI suite green.
- **Per-entry reveal + inline AI** — reveal is now per-finding (not whole-file) in
  both `FileFindingsView` and `AllFindingsView`, with Reveal All / Hide All; All
  Findings expands inline (no drill-in) and the AI check is scoped to the entries the
  user actually revealed. Finding order is now deterministic at the Go boundary
  (`mobile-shared/scan.go` `sort.SliceStable`) so a reveal no longer changes a
  finding's identity/ordinal.
- **On-device AI second opinion** — Apple Foundation Models (iOS 26+, capability-
  gated) as an advisory post-processor over findings: judged per-item (one model
  call per finding via a single-object schema, run with bounded concurrency — this
  replaced the earlier batch-array pass, which halved accuracy and dropped items),
  raise-only — it can up-rank a clearly high-risk value (with a reason); a suspected
  test/placeholder value is surfaced as an advisory flag (orange "AI suspects test")
  but the band, counts, and Insights are left unchanged. The engine's band is never
  lowered, engine value always kept, on-device only, prompt-injection-hardened. Feeds
  the engine's explain rationale + detector description + surrounding context in as
  grounding. Adjustments flow to dashboard AND persisted Insights; per-finding +
  per-scan/photo Undo; photo parity. 3 adversarial review rounds run to clean.
  `FindingVerifier.swift`; see SPEC §2.13.
  Remaining: Android analog (ML Kit / Gemini Nano). (OCR/verdict result caching
  shipped — see "OCR caching DONE" below: PhotoScanCache + CachingVerifier/AIVerdictCache.)
- **iOS reuse/modularization refactor** — drift-prone keys unified
  (`FindingSignature.bandKey`, `Finding.qualifiedID`, `FileProtection.harden`),
  shared UI components (`AIDoubleCheckRow`, `StatTile`, badges, `FindingRow`),
  `FindingViews.swift` split into `Components/` + `Utilities/`, and cross-target
  types (`ThreatLevel`, `FindingTypeNames`) consolidated into `Shared/` so the
  widget can't drift. No SPM (decided). 4 commits on
  `refactor/ios-shared-components`, merged.
- **Governance docs** — `CHANGELOG.md` (Keep a Changelog) + `CONTRIBUTING.md`
  (Amazon OSS template: CoC, security notifications, licensing) + README links.

## Recently shipped (Android)

- ~~**Revealed clipboard value survives process death**~~ — FIXED in PR #14
  (merged 2026-08-19). `SecureClipboard` now persists a wall-clock deadline and
  `MainActivity` calls `reapIfDue` on focus, so a clip that outlived its timer is
  cleared at next launch — the macOS pattern. NOTE: the 2026-08-19 security audit
  still lists this as a confirmed HIGH; that audit ran at 13:42Z, ~6 hours BEFORE the
  fix merged, so it is stale on this item, not wrong.

- **Parity quick-wins (items 1-7)** — clipboard copy with auto-clear
  (`SecureClipboard.kt`, EXTRA_IS_SENSITIVE), confidence badge shows band only,
  engine `contextBefore/After` decoded (stripped on re-mask), pull-to-refresh +
  delta banner, and the full **Insights rework to match iOS §2.12**: active-
  findings trend (rises AND falls), renamed tiles, selectable All-Time Breakdown
  (Type / Risk / Location), grouped Scan History (flat/week/month), 1000-record
  cap, non-destructive per-record-salvage JSON load. 71 unit tests green.
  (Photo/OCR via ML Kit and the AI second opinion via Gemini Nano deliberately
  deferred to a capability-gated pass.)

## In progress

- _(nothing actively in flight — see below)_

## Known defects (verified, not yet fixed)

Each of these was reproduced with a test, not inferred. Ordered by user impact.

- **A local `-configuration Release` build still publishes the Documents container** —
  residual from #27. `UIFileSharingEnabled` / `LSSupportsOpeningDocumentsInPlace` live in
  `ios/project.yml` because `scripts/seed-sim-testdata.sh` seeds its corpus into
  `Documents/FerretTestFiles` and the documented manual test path browses to it. They are
  stripped and then VERIFIED absent by `release-ios.yml`, so nothing distributed carries
  them — but a developer running `xcodebuild -configuration Release` locally gets a build
  that does.
  Not fixable in `project.yml`, measured rather than assumed: the Info.plist is GENERATED
  from `project.yml`, so plist preprocessing (`#ifdef`) is not expressible, and
  `INFOPLIST_KEY_*` build settings are ignored while `GENERATE_INFOPLIST_FILE` is `NO` —
  setting them Debug-only removed the keys from the **Debug** build too, i.e. it silently
  did the opposite of what was intended.
  Closing it properly means either giving up the generated plist for this target (two
  committed plists selected by `INFOPLIST_FILE` per config — a drift hazard, which is the
  class of problem this repo keeps paying for), or removing the keys outright and giving
  the seeded corpus a DEBUG-only in-app entry point so manual testing no longer needs the
  Files app. The second is the better end state.

- **The EXPORTED report still makes the unqualified clean claim the UI no longer
  makes** — `ReportGenerator.drawReportBody` ends with
  `if filesWithFindings.isEmpty { drawBody("No sensitive data found.", .green) }`
  (`ios/FerretScan/ReportGenerator.swift:232`) with no regard for `incomplete`, and its
  summary line asserts "N files scanned" for files that were never read (`:209`). The
  CSV is worse: it emits a row only per finding (`:39-56`), so a file the engine could
  not read produces **no row at all** — it vanishes from the report rather than
  carrying a caveat. Both platforms are affected: `drawReportBody` is shared by the
  UIKit (`:106`) and AppKit (`:167`) PDF paths.
  This is the same false-clean class fixed in `FileFindingsView`, and worse in an
  export, because a PDF gets forwarded as evidence long after the screen is gone.
  Fix: gate the green line on no file being incomplete, list incomplete files with
  their reason, and give the CSV an explicit row or column for them.
  Files: `ios/FerretScan/ReportGenerator.swift` (shared), and the Android
  `ReportBuilder` equivalent is **Android's to check** — file it there, do not edit it.

- ~~**False "No sensitive data" on a file the scan could not extract**~~ — **FIXED.**
  The green badge is now gated on all three of
  `findings.isEmpty && error.isEmpty && !incomplete` (`FileFindingsView.swift:104`), so
  an unreadable file gets the amber banner alone, now with the engine's reason.
  Covered end to end by `TestPartialScanForwardsTheEngineReasonForAFalseCleanFile`.
  **Two claims in the original entry were wrong, corrected by measurement:**
  `.rtf` holding an SSN scans fine as text (`incomplete: false`, 1 finding), and
  `.pages` returns an explicit `Unsupported file type` **error** rather than the
  false-clean shape — and the green badge was already gated on `error.isEmpty`, so
  neither extension ever produced it. The shape needs a file the extractor opens and
  finds nothing in: a deflated zip with no OOXML body part, named `.docx`.
  Still open, and the reason this is not fully closed: the **finder** half.
  `mobile-shared/finder.go:123` builds its gate with `NewFileRouter(false)` (no
  preprocessor instances) while passing `enablePreprocessors: true` to
  `CanProcessFile`, so it still offers files the scan cannot extract. The user is no
  longer misled about the result, but is still invited to scan files that cannot be
  read. Files: `mobile-shared/finder.go`.

- ~~**Forward `IncompleteReason` through the facade**~~ — **DONE.** The facade now
  carries `incompleteReason` (`mobile-shared/scan.go`), the Swift model decodes it
  `.displaySafe` (the reason can quote a file name), and `FileFindingsView` renders it
  under the amber banner — one shared view, so iOS AND macOS both gained it.
  Contract pinned by `mobile-shared/incomplete_reason_test.go`. The coverage gap this
  entry used to declare is **closed**: `TestPartialScanForwardsTheEngineReasonForAFalseCleanFile`
  scans a real fixture and asserts the reason reaches the wire, that it explains
  itself, that the shape is the false-clean one, and that the reason never quotes file
  contents. Mutation-checked — deleting `fr.IncompleteReason = result.IncompleteReason`
  fails it. The fixture also documents three near-misses that look like they should
  work and do not (see the test's comment), so nobody re-derives them.
  _Original analysis:_ MIS-FILED until now as an
  upstream ask; it needs no engine change. ferret-scan v2.3.2 already exposes the
  field publicly (`pkg/scan/scan.go:215`), and `mobile-shared/scan.go:138` forwards
  only `result.Incomplete`, dropping the reason. Add `IncompleteReason` to the
  `fileResult` JSON, decode it, and render it — that is what lets the incomplete
  banner say WHY instead of just "results may be partial", and it unblocks the
  false-"No sensitive data" defect above. Verified against the pinned module, not
  assumed. Files: `mobile-shared/scan.go`, `ios/FerretScan/ScanModels.swift`,
  `ios/FerretScan/FileFindingsView.swift`.

- **No bidi / Trojan-Source stripping on Android display paths** — filed as **#16**
  (Android owner). iOS/macOS shipped this in PR #4 (`DisplaySafeText`); detail lives
  in the issue now.
  _Original notes:_ — a filename or finding
  value carrying a bidi override (U+202A-202E) or isolate (U+2066-2069) renders
  reordered, so a file can show a benign-looking name in the UI while being something
  else on disk. iOS neutralises this in `ios/FerretScan/Shared/DisplaySafeText.swift`
  (commit `94cfeb1`); Android has no analog — no bidi handling anywhere in
  `android/app/src/main/java/`.
  The one sanitizer that exists is not a substitute. `AIVerifier.sanitize`
  (`AIVerifier.kt:218-225`) maps `Char.isISOControl()` plus U+2028/2029, and
  `isISOControl()` covers only U+0000-001F and U+007F-009F — the override and isolate
  ranges are category Cf and fall straight through. It is also a _prompt_ sanitizer, so
  it is the wrong hook for display regardless.
  Fix: port `DisplaySafeText` as `DisplaySafeText.kt` and route rendered filenames and
  finding values through it. Carried over from the 2026-08-17 pass; the 2026-08-19 pass
  did not re-flag it because `SafImporter.kt` was out of slice, not because it was fixed.

- ~~**`sceneActive` wedged false after a memory warning, silently disabling Reveal**~~
  **FIXED.** `ScanViewModel.init` now observes `UIApplication.didBecomeActiveNotification`
  and restores `sceneActive = true` itself, so recovery no longer depends on
  `ContentView` being the rendered tab. The clearers (`willResignActive`,
  `didReceiveMemoryWarning`) and the restorer now live on the same layer. A memory
  warning is not a scene-phase transition, so ContentView's
  `.onChange(of: scenePhase)` — previously the only restorer — never fired, and every
  later reveal hit `guard self.sceneActive` and was discarded for the rest of the
  session. Only the flag is restored; nothing is un-masked, so the privacy contract
  holds. Pinned by four tests in
  `ios/FerretScanTests/SceneActiveMemoryWarningTests.swift`; two of them fail if the
  observer is removed (mutation-tested).

- **Metadata findings carry no context to the AI verifier** — `mobile-shared/scan.go`
  forwards only `m.Context.BeforeText` / `AfterText`, but the metadata validator
  populates only `m.Context.FullLine`. So every metadata-derived finding
  (`AUTHOR_INFO`, `COMPANY_INFO`, `TEMPLATE_INFO`, `APPLICATION_INFO`, EXIF fields,
  Office custom properties) arrives with both context fields empty even though the
  engine had the whole line. **Not a UI defect** — no view renders context; the only
  consumer is `FindingVerifier` (`:525`), and it guards the empty case
  (`if ctxClean != "⟦value⟧"`), so the prompt simply omits the context line rather
  than emitting anything degenerate. Net effect: the on-device AI second opinion
  judges metadata findings with less grounding than body-text findings. Cosmetic-to-low.
  Fix (optional): fall back to `FullLine` when Before/After are empty.

- **`Finding.ordinal`'s doc comment does not match its code** —
  `ScanModels.swift:85` describes "a per-CONTENT-KEY occurrence index … assigned
  deterministically in Scanner.decode", but `decodeStrict` assigns `ordinal: idx`,
  the raw pre-sort array index (`ScanModels.swift:273`), and then sorts. Behaviour is
  currently correct because the Go boundary emits a deterministic order, so this is a
  documentation defect — but it misdescribes the invariant it exists to protect, which
  is how the "tap the eye twice" bug returns. Fix the comment, or implement the
  content-key ordinal it promises.

## iOS features not yet built (see FEATURES.md)

- **Telemetry** (Basic) — TelemetryDeck (free ≤50K events/month); SDK + event plumbing.
- **Scan-on-share** (Enhanced) — share-sheet / Open In target for single files.
- **Differential scan** (Enhanced) — skip unchanged files by hash/mtime.
- **Continuous scanning + notifications** (Enhanced) — folder watch.
- **Cloud folder connectors** (Enhanced) — iCloud Drive / Google Drive / OneDrive.
- **Scan history export** (Enhanced) — Insights → JSON/CSV.
- **Redaction / Send / Delete** (Enhanced) — designed on `paid-features-wip`;
  engine side now unblocked by upstream `pkg/scan` (PR #143).
- **Suppression** (Enhanced) — per-file / per-finding / per-validator + expiry.
- **Quarantine mode**, **Secure viewer** (Enhanced).

## Cross-cutting / infrastructure

- **`--generate-suppressions` is a trap at repo scope** — recorded from doing it:
  run tree-wide it added **868 rules** (85 → 953), and every one landed
  `enabled: false`, so it suppresses nothing while making the file unreviewable.
  Scoped to four files with `--confidence high` it added 9, still all disabled, and
  only for one of the four. Both runs were reverted; the file is pristine at 85 rules.
  If suppressions are ever the right answer here, they need generating per finding,
  enabling explicitly, and a written reason each — which is the review this file
  already needs (item above).
- **Ferret hook exclusions now cover deliberate-fixture paths** — the hook blocked
  every `--all-files` run on files whose PURPOSE is to contain fake sensitive data.
  Added: Swift/Kotlin test naming (`*Tests.swift`, `*Test.kt` — the hook already
  skipped `test_`/`_test.` for other languages), `scripts/seed-sim-testdata.sh`,
  `tools/`, `CODE_OF_CONDUCT.md` (AWS's own public conduct address), `ferret.yaml`
  and `docs/backlog.md` (prose naming detector types), and
  `ios/FerretScan/Platform/LaunchOptions.swift` (DEBUG-only demo seed data, triaged
  by both security reviews). LaunchOptions is the only PRODUCTION file in that list —
  revisit it if the file ever carries anything besides seed data.
- **The hook still narrows our own PII scan — now via the CLI arg, not the config.**
  **Half fixed.** `--config .devsecops/ferret-scan.yaml` is gone (see below), so
  `ferret.yaml`'s `checks: all` is what the config layer now says. But
  `.pre-commit-config.yaml` still passes an explicit
  `--checks CLOUD_RESOURCES,EMAIL,INTELLECTUAL_PROPERTY,IP_ADDRESS,OTP,SECRETS,SOCIAL_MEDIA`,
  which overrides it — so 7 of 19 validators run, not all. SSN, CREDIT_CARD, PASSPORT,
  PERSON_NAME, PHONE, DOB, VIN, METADATA and the rest are still off.

  **The blocker this entry named is now gone.** It said the narrowing was "a workaround
  for missing suppressions, not a policy decision" and prescribed generating the missing
  rules, reviewing each. That is done: 97 rules reviewed against their cited source line
  and enabled. Measured after: dropping `--checks` so `checks: all` applies leaves the
  hook **green with 0 findings**. So the remaining fix is a one-line arg deletion —
  deliberately not bundled here, since it widens what blocks commits for both platforms.

  Original detail follows, for the record.
  `.pre-commit-config.yaml:53-54` passed `--config .devsecops/ferret-scan.yaml`,
  which sets `checks: EMAIL,INTELLECTUAL_PROPERTY,IP_ADDRESS,SECRETS,SOCIAL_MEDIA`.
  That drops SSN, CREDIT_CARD, PASSPORT, MEDICAL_ID, BANK_ACCOUNT, PERSON_NAME,
  PHONE, PHYSICAL_ADDRESS, DOB, DRIVERS_LICENSE, OTP, VIN, METADATA and
  CLOUD_RESOURCES from the hook that guards our commits — i.e. the PII detectors this
  product exists to provide. The root `ferret.yaml` says the opposite in as many
  words: "Every validator stays on … never by narrowing detection coverage."
  Measured, both ways: with `checks: all` the hook BLOCKS on deliberate fixtures
  (`seed-sim-testdata.sh` OTPAUTH URI + AWS doc keys, `LaunchOptions.swift` DEBUG seed
  data ×3 HIGH, `PhotoScannerTest.kt` email, `RealOnDeviceAITests.swift`,
  `DisplaySafeTextTests.swift`, `SecureClipboardMacTests.swift`, `MaskValuesTests.swift`)
  — so the narrowing is a workaround for missing suppressions, not a policy decision.
  The config DOES load `.ferret-scan-suppressions.yaml` (`:708`); those rules were
  generated when fewer checks ran and do not cover the above. Fix: restore
  `checks: all` and generate the ~15-20 missing suppression rules, reviewing each
  rather than bulk-accepting. Kept as delivered for now so commits are not blocked.
- ~~**The devsecops hook already blocks commits that touch our fixtures**~~ — **DONE**,
  by the 97 reviewed suppressions. `pre-commit run --all-files` exits 0. Original
  detail: separate
  from the narrowing above: even as delivered, `SECRETS` catches
  `seed-sim-testdata.sh:53` (OTPAUTH URI, HIGH), so any commit staging that file is
  refused. Only unnoticed so far because pre-commit scans staged files and nobody has
  touched it. Same fix (suppressions), and it is needed regardless of the checks debate.
- ~~**Two ferret-scan configs now exist.**~~ **DONE.** Root `ferret.yaml` is
  authoritative: the hook no longer passes `--config`, so ferret-scan auto-discovers
  `ferret.yaml` (verified load-bearing — hide it and the same run goes from 0 findings
  to 31). `.devsecops/` is now gitignored and untracked, kept as a local-only override
  for internal-URL detection and trimmed 1178 → ~185 lines.

  It had to leave the repo: the file listed **15+ internal Amazon hostname patterns**
  (isengard, river, issues, approvals, sentry, midway-auth, aka, corp.amazon.com,
  w.amazon.com, a2z.com, aws.dev …) in a **public** repo — a pattern list like that is
  itself a directory of internal infrastructure, so publishing it discloses exactly what
  it was meant to protect. `ferret.yaml:165-174` had already reached that conclusion and
  removed them; the hook was still pointed at the file that had not.
  **Note: untracking does not unpublish.** The patterns remain in history from `b5993ec`
  on `origin/main`; removing them from the tip is not the same as removing them from the
  repo.

- **The devsecops exclude patterns silently blinded the scan to `.github/`** — worth
  recording because the mechanism is not obvious. `isExcluded()` falls back to a raw
  `strings.Contains(path, pattern)`, so the template's bare `".git"` matched
  `.github/workflows/*.yml` and **all 8 CI workflows went unscanned** — the one place a
  real credential would plausibly sit. Bare `"out"` likewise skipped `About.kt` and
  `AboutView.swift`; bare `"bin"` skipped `bind.sh`. `ferret.yaml` uses the
  slash-anchored `.git/` specifically to avoid this and documents why at `:60-64`.
  Fixed by the config swap; the local override now uses slash-anchored patterns too.
- **Security-audit scope includes `ios/DerivedData*/`** — the six stale trees are
  DELETED (~3.1 GB, regenerable); the scope config is still open, so a future build
  recreates them and the next audit re-reports all 12.
  _Detail:_ — the 2026-08-19 audit spent
  12 of its 12 HIGH findings on `ios/DerivedData*/SourcePackages/checkouts/SwiftSDK/`
  workflow files: third-party TelemetryDeck SPM checkouts inside gitignored build
  output, which GitHub Actions never executes (only root `.github/workflows` runs).
  Every run will re-report them. Two fixes, both cheap: exclude `ios/DerivedData*/`
  in the audit tool's scope config (`ferret.yaml` already excludes it for
  ferret-scan itself, so this is the other scanner), and delete the stale trees —
  six of them, ~3.1 GB, all regenerable by a build.
- **`.ferret-scan-suppressions.yaml` needs an independent review** — ~82 self-declared
  rules. Two consecutive audits verified it stores only one-way digests
  (`hash:`/`context_hash:`/`match_text_hash:`, no `value:`/`match_text:` field exists)
  and that the sampled reasons match real placeholders, so this is hygiene rather than
  exposure — but a suppression DB is exactly the file that should not be self-attested
  forever. Read the rules against current tree contents and prune dead ones.
- **`test-build-android.yml` gates telemetry injection on a dispatch input** — the one
  place CKV_GHA_7 fired correctly across four sites: the `telemetry` boolean
  (`:60`) reaches `ORG_GRADLE_PROJECT_telemetryInDebug` (`:112`). Bounded to a
  debug-only lane dispatchable only by a repo-write principal, so low — but it is a
  workflow input influencing build output, unlike the `reason` inputs which only ever
  reach `printf`. Android owner.
- ~~**Widget could redact when the device is locked**~~ — **DONE (iOS).** The count
  and PII-type names are `.privacySensitive()`, so iOS blanks them on the Lock Screen.
  No macOS equivalent exists yet — the macOS widget target is still the deferred P5
  item, so this lands there when that does.
  _Original note:_ — the Home Screen widget shows
  exact finding counts and PII-type names. The audit REJECTED this as a
  vulnerability (the app-icon badge already publishes the count by design, the widget
  is opt-in, and lock-screen visibility is the user's own iOS setting) — recorded here
  as the hardening it is: `.privacySensitive()` so the values redact on the Lock
  Screen while the widget still renders.
- **Promote the UI suites to a CI gate** — mostly unblocked as of 2026-08-30.
  This item used to describe the suites as inherently flaky ("a rotating two or
  three fail") and told readers to re-run a red run on an idle machine. That
  diagnosis was wrong, and it hid a hard failure for weeks: on macOS the app
  launched by `XCUIApplication()` gets **no window at all**, so every window
  assertion burned its timeout while menu-bar assertions passed. Measured — AX
  reports `windows == 0`; `CGWindowListCopyWindowInfo` shows only menu-bar strips;
  SwiftUI's own `_TtC7SwiftUI11AppDelegate` carries an ivar
  `shouldPresentInitialWindowOnLaunch`, i.e. SwiftUI declines to present it under a
  testmanagerd launch. Fixed in `ios/FerretScanUITestsShared/AppUnderTest.swift`
  (`makeAppUnderTest()`: launch by built bundle URL on macOS). Read that file
  before touching this — it carries the full ruled-out list.
  The two prerequisites this item asked for are now done: (a) the shared
  activate-then-interact-then-verify helper is `revealAll(in:expecting:)`, moved to
  `extension XCTestCase` so the macOS-only suite can reach it (it had open-coded a
  bare `reveal.click()` and duly failed a full-suite run); (b) the
  poll-for-the-real-post-condition trap is fixed — `app.images` was one instance,
  and `testSourcePhotoAppearsOnceRevealed` was found passing VACUOUSLY in ~3s
  because waiting for an element to be ABSENT also succeeds against a blank screen.
  Current state: both suites now RUN IN CI (`tests-apple.yml`). iOS
  `FerretScanUITests` is a real gate and passes there. macOS `FerretScanMacUITests`
  is soft (`continue-on-error`) and is **17 passed / 1 failed** on the runner, versus
  19/19 locally across six full runs.
  The hosted-runner question is ANSWERED and the pessimistic assumption was wrong: a
  GitHub macOS runner CAN run macOS XCUITest, with no Automation Mode prompt and no
  authorization error — `sudo DevToolsSecurity -enable` in the lane suffices.
  RESOLVED 2026-08-31: `PhotoFlowParityTests/testAIControlFollowsTheRevealState` was
  failing on CI because of a real PARITY bug, not flake. `-reportEverything` was applied
  in `RootTabView.onAppear` (iOS) only, so on macOS it was a silent no-op and the band
  came from container state — `ScanSettings.init` migrates a container with a
  `lastScanDate` to `.everything` and gives a virgin one `.highOnly`. CI's first test met
  a fresh container, its seeded MEDIUM/LOW findings were filtered out, and no Reveal
  control existed; later tests passed because that first scan wrote `lastScanDate`.
  Fixed in `MacRootView.onLaunch`, mutation-verified against a cleared container, pinned
  by `testReportEverythingIsHonouredOnBothShells`. Local macOS UI suite is 20/20.
  Diagnosis came from the xcresult AX dump, not guesswork — two earlier hypotheses
  (a slow runner, then the notification-permission prompt) were both wrong.
  Still open before macOS can gate:
  - that first-launch failure above.
  - LOCALLY (not in CI) the suite still needs `sudo DevToolsSecurity -enable` plus an
    Automation Mode grant and an unlocked idle screen — `make -f Makefile.macos
    test-ui`. It also fails outright with LAError -4 "System authentication is
    running" whenever another LocalAuthentication session owns the UI, which is
    environmental and not a product or test fault.
  - the iOS walkthrough harness depends on a scannable source; it now SKIPS with a
    reason instead of failing, but a CI gate wants a seeded fixture rather than a
    skip, which is the committed-golden-fixture item elsewhere in this file.
  - decide whether the walkthrough/review harnesses belong in a gate at all: they
    are exploratory by design and assert only that each step went somewhere.
- **Demo build for screen sharing (macOS)** — the window carries
  `NSWindow.sharingType = .none`, so it is invisible to screen recording and to
  Zoom/Slack sharing. That is the point: it keeps a window full of revealed
  findings out of another process's capture (§5.2). An `-allowScreenCapture`
  flag was tried and **rejected** — a demo switch on the one protection whose
  value is being absolute, on a build that can also open real files. It is now
  pinned by `WindowCaptureExclusionTests` (behaviour + a source guard that
  forbids any `LaunchOptions` / `#if DEBUG` bypass in `MacWindowPrivacy`).
  The need is real though, so if presenting the Mac app is wanted, build a
  **separate demo target** that can ONLY scan bundled synthetic fixtures — no
  NSOpenPanel, no drag-and-drop, no Photos access, no bookmark restore — and let
  THAT target be capture-visible. The protection stays absolute on the shippable
  app; the demo cannot show anyone's real data because it cannot open any.
  Alternative if that is too much: present from the iOS app in the simulator, or
  screen-share a recording made with the built-in screenshot tool (a
  user-initiated capture is not blocked by `sharingType`, only other processes'
  capture is).

- **Android parity — remaining after the quick-wins pass:**
  **Photo/OCR scan (ML Kit)** and the **AI second opinion (Gemini Nano /
  ML Kit GenAI, capability-gated)** — deliberately deferred from the items 1-7
  pass. ~~Insights refactor, clipboard auto-clear, pull-to-refresh + delta
  banner~~ shipped (see "Recently shipped (Android)"). ~~Window-level
  appearance~~ done — Android applies System/Light/Dark at the activity
  composition root (`FerretScanTheme(mode:)` in MainActivity), the Compose
  equivalent of iOS's window-level apply.
- **Upstream migration** — `pkg/scan` has landed on `github.com/awslabs/ferret-scan`,
  so `mobile-shared/` could get its own `go.mod` + `require` and drop the
  `bind.sh` inject step (see UPSTREAM.md). _(Still open: `mobile-shared/` has no
  `go.mod`; `bind.sh` still injects the facade into a pinned engine checkout.
  The engine remote is now the public GitHub repo, not the old internal fork.)_
- ~~**Android security fixes**~~ DONE — the 2026-07 adversarial sweep findings
  (A-1 `safe()` `..` traversal, A-2 exported `EXTRA_ROUTE`, A-3 fail-silent
  engine decode, A-4 `dataExtractionRules`, A-5 `deleteMirror` prefix, A-6
  history filename retention) are all remediated and merged to `main`
  (`fix(android): remediate 2026-07 security findings`), each with a regression
  test. The old recursion-DoS note was stale: `SafImporter` already caps depth
  via `MAX_TREE_DEPTH`. See `docs/android-security-findings-2026-07.md`.
- ~~**OCR caching**~~ DONE (`feature/ios-photo-scan-caching`) — session-only
  `PhotoScanCache`: OCR text cached per image-bytes hash (Vision pass skipped on
  re-scan; textless photos negative-cached) + AI verdicts cached per content
  identity (Re-check bypasses). In-memory only, background/memory-pressure wipe,
  size-capped. The asset-id + mtime **persistent** variant remains a follow-on
  for the whole-library scan (differential scan across relaunches).
- **Full photo-library scan with Select All / Deselect All** — the system
  `PhotosPicker` (PHPicker) has no "select all" and is out-of-process. For a
  "scan my whole camera roll" flow we'd need the PhotoKit route (full library
  permission) with our own grid + Select All / Deselect All controls. Bigger
  feature; current picker is capped at 100 and uses ordered selection. Now recorded
  as an **Enhanced** (Pro-tier) feature requiring PhotoKit full-library access
  (`PHAsset`/`PHFetchOptions`); Basic stays on the permission-free `PhotosPicker`.
  See FEATURES.md "Photo scan by date / whole-library".
- **Insights store schema migrations** — ~~non-destructive load~~ DONE on both
  platforms (iOS: per-record salvage + `scan_history.corrupt.json` backup before
  any drop; Android: per-record `runCatching` salvage, pre-confidence records
  default LOW). Remaining idea: an explicit versioned schema field for future
  format changes — nice-to-have, low priority now that loads are non-destructive.

## Upstream engine asks (ferret-scan)

- ~~New consumer-PII validators: BANK_ACCOUNT / IBAN / routing, TWO_FACTOR / OTP
  secrets, DATE_OF_BIRTH, PHYSICAL_ADDRESS, DRIVERS_LICENSE, MEDICAL_ID~~
  **SHIPPED upstream** (`github.com/awslabs/ferret-scan`, 19 validators total).
  iOS display metadata added (`feature/ios-new-validators`); they scan
  automatically once the app is built against the new engine (`UPSTREAM_REF` at
  or after github `17d68e0`). The pin is now in place: `engine.lock` targets
  ferret-scan **v2.1.2** (commit `68a89e2b8d…`), so the 19 validators scan
  automatically in the current build. Android gets them for free at runtime once its
  `.aar` is rebuilt (no code change — labels fall back to the engine ID until
  Android ports the `ValidatorLabels` entries).
- Still open: `.pkpass` / `.vcf` / `.ics` format routing in
  `router.CanProcessFile` (pkpass = zip+JSON).
- ~~**Embedded-media metadata differs in the macOS gomobile slice (75 vs 68)**~~
  **FIXED (2026-08-18).** macOS now matches iOS at **75** on the reference docx.
  Root cause, proven by isolation: the engine extracts images embedded in an
  Office doc to a temp file (`os.CreateTemp("")` → `os.TempDir()`) to read their
  EXIF. Under the macOS **App Sandbox** the gomobile Go runtime had **snapshotted
  a pre-sandbox `$TMPDIR`** (`/var/folders/.../T`, the system temp) at load —
  before the sandbox rewrote `$TMPDIR` to the container tmp — so Go's
  `os.TempDir()` returned the system path the sandbox then **denied** ("operation
  not permitted"), and every embedded-image metadata finding was silently dropped
  (`extractImageToTemp` errors → caller `continue`s). It was NOT a build tag/CGO
  (nothing reads the `macos` tag; no CGO), NOT concurrency (`GOMAXPROCS` 1/2/14 →
  75), and NOT the engine source (native `go test` and the iOS slice both = 75;
  the macos slice even read the SAME images perfectly as *standalone* files).
  Proven by a direct probe: Go's `os.TempDir()` in the sandboxed slice was
  `/var/folders/.../T` (create → "operation not permitted") while Swift's
  `$TMPDIR` was the writable container tmp. **Fix:** `mobile-shared/config.go`
  `SetScratchDir(path)` → `os.Setenv("TMPDIR", path)` (os.Setenv DOES update Go's
  own env view; a C setenv after runtime start does not), called at launch via
  `Scanner.configureScratchDir()` with `FileManager.temporaryDirectory` on both
  Apple targets. Works **sandboxed** (redirects to the writable container tmp)
  **and non-sandboxed** (pins the already-writable per-user temp). Tests:
  `config_test.go` (SetScratchDir redirects `os.TempDir`), `MacHardeningTests`
  (the handed-off temp is writable in this sandbox mode), and `RealDocScanTests`
  now asserts 75 on BOTH platforms (end-to-end, fixture-gated).
- **PII reaches stdout, bypassing `ScanConfig.LogWriter`** — 🟡 **re-ranked: low for
  iOS, real for the desktop agent.** `internal/preprocessors/error_handling.go:309`
  ends in a bare `fmt.Printf("%s\n", message)` (its own comment: "In a real
  implementation, this would use a proper logging framework"). It never consults
  `ScanConfig.LogWriter`, which `mobile-shared/scan.go` sets to `io.Discard` precisely
  to guarantee no payload reaches a log, and the message embeds the **full file path** —
  so any PII in a filename goes with it. Confirmed by capturing fd 1 while scanning
  `SSN-449-87-4100-jane.doe@example.com.jpg`: both the SSN and the email appeared.
  Triggered by any file whose media/EXIF extraction fails, so an ordinary folder of
  photos hits it. Still unfixed upstream as of `origin/main` `0a9d9334` (2026-08-13);
  8 commits since our pin, none touching that file.
  **Why it is NOT high severity on iOS:** measured, not assumed. Scanning that file in
  the Simulator and capturing 14,664 lines of the unified log found **zero**
  occurrences of the engine's message — a gomobile framework's stdout is not wired into
  the iOS unified log, so the write goes nowhere. An earlier note here claimed "on iOS
  fd 1 is the device log"; that was asserted without testing and is wrong. The exposure
  is real for the planned **desktop agent**, where stdout is a terminal. Ask upstream to
  route it through the configured writer (or drop it) — a one-line fix.
  **Android status (2026-08-20): MEASURED, and inert.** The open question was never
  "Android lacks a guard" — it was whether Android's native fd 1/2 reaches logcat, which
  nobody had checked. It has now been run: scanning a file named
  `i9probe-SSN-449-87-4100-jane.doe@example.com.jpg` in the real app process on an
  emulator (Pixel 8 AVD, Android 16 / API 36, arm64) produced **zero** occurrences of
  the engine's message and **zero** of the PII-carrying filename across the captured
  log, from 332 lines of logcat — so the buffer was not merely empty. Consistent with
  `log.redirect-stdio` being unset, which is the default under which an app process's
  stdout and stderr go to /dev/null.
  Pinned by `android/app/src/androidTest/.../EngineLogExposureTest.kt` rather than
  recorded only here, because this answer can go stale without anyone touching this
  repo: the leaking write already MOVED from stdout to stderr between engine pins, and a
  future platform or OEM build could redirect app stdio. A doc goes stale silently; a
  test fails. Not run by CI — GitHub's runners have no device — so re-run it with
  `make -f Makefile.android test` after an engine bump.
  Caveat worth keeping: this was an EMULATOR, not physical hardware, and an OEM build
  could differ. It is the same class of scoping the iOS result carries.
  An earlier scan re-raised it as HIGH for the absence of
  an `EngineStdoutGuard` equivalent. Correcting an earlier rebuttal here, which claimed
  no such symbol exists in this repo: it DOES —
  `ios/FerretScan/Platform/EngineStdoutGuard.swift`, tracked, and since PR #12 it dup2's
  fd 1 **and** fd 2 around every engine call (v2.3.2 moved the leaking write to stderr).
  It is Swift, so it covers the iOS/macOS targets only; `android/` has no analog, which
  is the finding's actual and correct point. What the finding does NOT establish is
  exposure: the iOS "measured inert" result was scoped to a gomobile framework's wiring
  and does not transfer to Android's JNI/bionic binding by inspection. So the rank still
  turns on the one measurement below, not on the missing guard — but do not dismiss the
  finding on the false premise that the guard is absent everywhere.


## Ideas to investigate

### On-device LLM to enhance / verify detection

> **Update: shipped (iOS) as the AI second opinion — see "Recently shipped" and
> SPEC §2.13.** The notes below captured the original framing; remaining ideas
> (context enrichment, NL explanations, entity extraction, Android parity) are
> still open follow-ups.

**Question:** can we use the iPhone's on-device foundation model (Apple
Intelligence / the Foundation Models framework introduced at WWDC 2025) to
improve detection quality — either as a **second-pass verifier** on the engine's
findings or as a **context enricher**?

Candidate uses:

- **False-positive reduction** — after the engine flags a candidate, ask the
  on-device model "is this string, in this surrounding context, actually a real
  SSN / credit card / secret, or a test value / example / unrelated number?"
  Raises confidence precision without sending anything off-device.
- **Context-aware verdicts** — enrich the `likely_real / likely_test / uncertain`
  verdict using the model's understanding of surrounding text.
- **Natural-language explanations** — generate the "why this was flagged"
  rationale in plainer language, or answer user questions about a finding.
- **Entity extraction the regex engine misses** — names, addresses, medical
  context — as a complement to (not replacement for) the deterministic engine.

Constraints / open questions to research:

- Availability: Foundation Models framework requires Apple Intelligence–capable
  devices (A17 Pro / M-series and later) — needs a graceful fallback path.
- Privacy: must stay fully on-device (no Private Cloud Compute for scan content)
  to preserve the on-device-only invariant. Verify the framework can guarantee
  local-only inference.
- Architecture: detection stays the Go engine's job (SPEC invariant); the LLM
  would be an **iOS-layer post-processor over findings**, not a reimplementation
  of detection. Android analog: ML Kit / Gemini Nano for parity.
- Cost/latency: on-device inference per finding — batch, and only run on
  MEDIUM/uncertain findings where it adds value.
- Determinism: LLM output varies; keep the engine's result authoritative and use
  the model only to *adjust confidence / add annotations*, never to create or
  suppress findings silently.

Tier: likely **Enhanced** (compute-heavy, high perceived value, device-gated).

### Test tiny on-device PII/NER models: GLiNER-PII + Piiranha

**Idea:** evaluate small, purpose-built PII/NER models running fully on-device as
a complement to the deterministic engine — for recall the regex/validator engine
misses (names, addresses, free-text PII) and as a cheaper, more predictable
alternative to the general foundation model for the second-opinion pass.

Candidates to benchmark on-device:

- **GLiNER-PII** — a compact generalist NER that extracts arbitrary entity types
  from a prompt-supplied label set (SSN, name, address, DOB, etc.) without
  retraining. Attractive for the "entity extraction the regex engine misses"
  follow-up above.
- **Piiranha** — a small encoder fine-tuned specifically for PII token
  classification; strong PII recall at a tiny footprint.

What to measure (mirror the AI-second-opinion experiment harness in
`tools/ai-experiment/`):

- **Feasibility on device** — convert to Core ML / run via an on-device runtime;
  model size, memory, cold-start, and per-scan latency on a real iPhone.
- **Accuracy** — precision/recall on a labeled corpus vs the current engine and
  vs the Foundation Models second opinion (does it catch what regex misses
  without flooding false positives?).
- **Role** — additive recall pass (surface new candidate findings for the engine
  to confirm) vs. verifier (down/up-rank existing findings). Keep the engine
  authoritative either way (SPEC invariant).
- **Privacy** — must run 100% on-device (no server inference), same invariant as
  the rest of the app.

Relationship to shipped work: the Foundation Models second opinion is now
raise-only — it up-ranks clearly high-risk values and shows suspected
test/placeholder data as an advisory flag only, deliberately no longer
down-ranking findings. These small models are interesting both for _recall_
(finding PII the deterministic engine structurally can't) and for revisiting the
confident false-positive down-ranking the second opinion no longer performs — see
the "Entity extraction the regex engine misses" bullet above. Tier: **Enhanced**.
