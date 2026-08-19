<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ferret Scan Mobile — Backlog

Working list of outstanding and proposed work. Feature tiers/status live in
[`FEATURES.md`](../FEATURES.md); this is the running to-do with ideas and notes.

## Recently shipped (iOS)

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

- **False "No sensitive data" on container formats the finder accepts but cannot
  extract** — the finder offers `.rtf` / `.pages` / `.epub` / `.tmp` as scannable, the
  scan then returns `findingCount: 0, incomplete: true, error: ""`, and
  `FileFindingsView` renders the green "No sensitive data detected in this file"
  Section **and** the amber "Scan did not fully complete" Section, because they are two
  independent `if`s (`FileFindingsView.swift:77` and `:81`). Verified: a file
  containing `449-87-4100` in plain text reports **0 findings under a green badge**.
  That is a false negative wearing a reassuring label, not just a cosmetic clash.
  Engine-side behaviour is correct — the CLI warns on the same file; the facade
  discards `IncompleteReason` at the bind boundary, and `mobile-shared/finder.go:123`
  builds its gate with `NewFileRouter(false)` (no preprocessor instances) while
  passing `enablePreprocessors: true` to `CanProcessFile`, so the finder promises
  extraction the scan cannot deliver. Fix: suppress the green banner whenever
  `incomplete` is set, and forward the engine's reason so the amber line can say
  _why_. Files: `ios/FerretScan/FileFindingsView.swift`, `mobile-shared/scan.go`,
  `mobile-shared/finder.go`.

- **Revealed clipboard value survives process death (Android)** — `SecureClipboard.copy`
  schedules its only clear with `mainHandler.postDelayed`
  (`SecureClipboard.kt:63-67`), so the timer dies with the process. Swipe the app away,
  or let a low-memory kill land, inside the auto-clear window and the raw revealed
  secret stays on the system clipboard indefinitely — readable by any app that looks,
  and by the next paste anywhere. `EXTRA_IS_SENSITIVE` (API 33+, `:52-54`) hides the
  preview toast; it does not clear anything. Verified by reading: `postDelayed` is the
  only path to `clearIfOurs`, and no other file in the app touches `ClipboardManager`.
  Android is the only one of the three targets with no survival mechanism — iOS uses
  OS-enforced `.expirationDate` + `.localOnly` (`SecureClipboard.swift:21-30`), macOS
  has terminate-clear plus a launch reaper. The app already reaps orphaned scratch files
  at launch for precisely this failure mode (`MainActivity.kt:86-90`); the clipboard was
  left out of that sweep.
  Fix: clear on stop/process exit and reap at launch, mirroring macOS. Note the launch
  reaper **cannot** use the existing token — `counter` is in-process state and resets, so
  a restarted process cannot recognise its own clip by token. Match on `LABEL` (or on
  `TOKEN_KEY` being present) instead, so a value the user copied from another app in the
  interim is still left untouched. Files:
  `android/app/src/main/java/com/awslabs/ferretscan/SecureClipboard.kt`,
  `MainActivity.kt`.

- **No bidi / Trojan-Source stripping on Android display paths** — a filename or finding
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

- **UI-test suite robustness + CI TCC** — the Swift UI suites
  (`FerretScanUITests`, `FerretScanMacUITests`, `ios/FerretScanUITestsShared`)
  pass test-by-test and are each mutation-verified, but as a whole suite on a
  developer machine a rotating two or three fail: repeated launch/terminate of
  the same bundle id, stale AX snapshots, clicks lost when focus moves, and
  reveal-dependent assertions defeated by the (correct) rule that a reveal
  resolving while the app is inactive is DISCARDED. `tests-apple.yml` therefore
  runs unit tests only. To promote them to a gate: (a) a shared
  activate-then-interact-then-verify helper instead of bare `click()`/`tap()`,
  (b) poll for the real post-condition rather than a proxy — one test waited on
  `app.images`, which SF Symbols satisfy instantly, (c) the macOS TCC /
  Accessibility grant P5 already tracks. Until then, treat a red UI run as
  "re-run it on an idle machine" and rely on the unit suites.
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
  **Android status (2026-08-19):** the genuinely open question is narrower than "Android
  lacks a guard". There is no guard on _any_ platform, because none was needed once the
  write was measured to go nowhere. What is unchecked is whether Android's native fd 1/2
  reaches logcat or a bugreport — one measurement: scan a file whose name carries PII,
  then `adb logcat -d | grep`. Until someone runs it this stays 🟡, at the same rank as
  iOS, for the same reason. A scan on 2026-08-19 re-raised it as HIGH citing a missing
  `EngineStdoutGuard`; no such symbol exists anywhere in this repo, and the exposure
  question had already been answered by the measurement above — which is the same mistake
  the retraction two paragraphs up exists to prevent.

- **Expose `IncompleteReason` across the bind boundary** — the CLI can say _why_ a
  scan was partial; the facade only forwards the boolean, so the app cannot explain
  it (see the false-"No sensitive data" defect above). Ask: surface the reason string
  on the result so a mobile consumer can render it.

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
