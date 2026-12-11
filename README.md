<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ferret Scan Mobile

Native **iOS**, **macOS** and **Android** apps that find and review sensitive data
(PII, secrets, credit cards, SSNs, document/image metadata) **on-device, no network**.

All three are thin UI over the same [ferret-scan](https://github.com/awslabs/ferret-scan)
Go engine, bound with [gomobile](https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile):
an `.xcframework` for iOS and macOS, an `.aar` for Android. Detection is never
reimplemented per platform, and everything runs on the device (no accounts, no
backend).

> **New here? Read [`SPEC.md`](SPEC.md).** It is the source of truth for features,
> architecture, the iOS↔Android parity contract, and future work.

## Screenshots

### iOS

| Home                                                               | Scan results                                               | Dashboard                                            | All findings                                           |
|--------------------------------------------------------------------|------------------------------------------------------------|------------------------------------------------------|--------------------------------------------------------|
| ![iOS Home](docs/screenshots/ios-home.png)                         | ![iOS scan results](docs/screenshots/ios-scan-results.png) | ![iOS dashboard](docs/screenshots/ios-dashboard.png) | ![iOS all findings](docs/screenshots/ios-findings.png) |
| Latest-scan and all-time risk rings, scan launch pad, recent scans | Per-file verdicts with severity counts and a risk banner   | Threat gauge, stat tiles, findings-by-type breakdown | Grouped by severity — **values masked by default**     |

Note the masking in **All findings**: values render as dots with only the shape
preserved (`@` in an email, group dashes in a card number). Raw values appear only
after an explicit per-finding Reveal — see [Privacy](#privacy).

### Android

The same four screens, Material 3 and drawer-navigated — same feature surface,
same masked-by-default safety, same engine underneath ([SPEC §5](SPEC.md#5-uifeature-parity--the-alignment-contract)).

| Home                                                                | Scan results                                                       | Dashboard                                                    | All findings                                                   |
|---------------------------------------------------------------------|--------------------------------------------------------------------|--------------------------------------------------------------|----------------------------------------------------------------|
| ![Android Home](docs/screenshots/android-home.png)                  | ![Android scan results](docs/screenshots/android-scan-results.png) | ![Android dashboard](docs/screenshots/android-dashboard.png) | ![Android all findings](docs/screenshots/android-findings.png) |
| Latest-scan and all-time risk rings, Quick Scan tiles, recent scans | Per-file verdicts with severity counts and a review-now footer     | Threat gauge, stat tiles, findings-by-type breakdown         | Grouped by confidence — **values masked by default**           |

Android has one thing iOS cannot: an opt-in **Deep scan** (Android's all-files
permission) that lets its **Quick Scan tiles** read a whole public folder such as
Downloads or Camera in one tap. iOS and macOS offer no such permission, so they use
**Places** instead: each common folder is allowed once with one tap and kept between
launches (see [Status](#status)). Both platforms have a home-screen widget. Insights
is a full page with a native Compose trend chart:

| Insights                                                                                            |
|-----------------------------------------------------------------------------------------------------|
| ![Android insights](docs/screenshots/android-insights.png)                                          |
| Active vs. all-time findings, risk trend across scans, all-time breakdown by type / risk / location |

<!-- Screenshots are captured from a real debug build on an Android emulator against
     synthetic fixture files (fake names, AWS-reserved example keys, test card numbers
     — nothing real). The app sets FLAG_SECURE on every screen, which blanks
     `adb screencap`, so capturing these requires temporarily disabling that flag in
     a LOCAL, uncommitted build. Never commit such a change: FLAG_SECURE is what keeps
     scan results out of screenshots and the recents thumbnail. -->

## What it detects

20 validators as of engine v2.9.0, all running on-device via the Go engine. The app
reads the list from the linked engine at run time (`Scanner.availableChecks()`), so
Settings always shows what the build actually ships; this table is the v2.9.0 list:

| Validator | What it finds |
|---|---|
| `BANK_ACCOUNT` | bank account and routing numbers, IBANs, SWIFT/BIC codes |
| `CLOUD_RESOURCES` | cloud resource identifiers (ARNs, resource IDs, OCIDs) |
| `CREDIT_CARD` | card numbers from the major providers |
| `DATE_OF_BIRTH` | dates of birth in a PII context |
| `DRIVERS_LICENSE` | driver's license numbers (US states, GB DVLA, Ontario, Quebec) with keyword context |
| `EMAIL` | email addresses, with the provider identified |
| `INTELLECTUAL_PROPERTY` | confidential/proprietary markers and internal references |
| `IP_ADDRESS` | IPv4 and IPv6 addresses |
| `MEDICAL_ID` | NPI, DEA, MRN, insurance IDs, Medicare MBI, UK NHS and Scottish CHI numbers |
| `METADATA` | PII and PHI in file metadata (EXIF, document properties, audio/video tags) |
| `NATIONAL_ID` | labelled national IDs of the Americas, Europe and Asia-Pacific: BR CPF, CL RUT, AR CUIL, CA SIN, MX CURP and RFC; ES DNI/NIE, IT codice fiscale, FI HETU, CH AHV, PL PESEL, DE Steuer-ID, FR NIR, SE personnummer, NL BSN, HR OIB, DK CPR, GB NINO, BE NRN, NO fødselsnummer, TR kimlik, BG EGN, RO CNP and EE isikukood; AU TFN/ABN/ACN, NZ IRD, IN Aadhaar/PAN/GSTIN/voter ID, SG NRIC/FIN, TW national ID, HK identity card, JP My Number, KR RRN, CN resident ID, TH national ID, MY MyKad, PK CNIC and ID NIK |
| `OTP` | two-factor secrets, provisioning URIs and recovery codes |
| `PASSPORT` | passport numbers from various countries |
| `PERSON_NAME` | people's names, by pattern and name databases |
| `PHONE` | phone numbers in international formats |
| `PHYSICAL_ADDRESS` | US street and PO Box addresses |
| `SECRETS` | API keys, tokens and passwords, by pattern and entropy |
| `SOCIAL_MEDIA` | profiles, usernames and handles on the major platforms |
| `SSN` | US Social Security Numbers and ITINs |
| `VIN` | vehicle identification numbers |

Descriptions are the engine's own (`ferret-scan --help checks`); the engine's
[checks reference](https://github.com/awslabs/ferret-scan/blob/main/docs/checks.md) has
the detail per validator.

**File types.** What a folder scan reads is decided by the engine's own gate, the same
one its CLI uses:

- text, structured data and source code (`.txt` `.csv` `.tsv` `.json` `.yaml` `.xml`
  `.md` `.html` `.rtf` `.svg`, config files, scripts and code);
- PDFs;
- Office documents: modern OOXML (`.docx` `.xlsx` `.pptx`, including the macro-enabled
  `.docm` `.xlsm` `.pptm`), OpenDocument (`.odt` `.ods` `.odp` and their templates) and
  **legacy OLE (`.doc` `.xls` `.ppt`)**; document properties are scanned in addition to
  body text, and files embedded in a document are scanned too: the pictures in Word,
  PowerPoint and Excel files, and, since engine v2.9.0, the pictures in OpenDocument files
  and the JPEG pictures a PDF stores. A picture in an RTF file is not read;
- image metadata (`.jpg` `.png` `.gif` `.bmp` `.webp` `.tiff`, and since engine v2.8.0
  `.heic` `.heif` `.avif`), audio metadata (`.mp3` `.wav` `.m4a` `.flac`) and video
  metadata (`.mp4` `.m4v` `.mov` `.3gp`).

A file of any other kind (RAW images included) is listed as skipped, never
reported as clean. **Photos** are a separate path: the app reads them from your photo
library in whatever format it holds them, extracts the text on-device with Vision OCR,
and runs that text through the same engine. On iOS a device scan also counts the photos
that store where they were taken, HEIC included: the app reads each photo's position
(the place Photos has for it, else the GPS tags in its file) and the engine decides
whether it is a location. The scan details screen, one tap from Home, shows the count
and the photos themselves. No finding is added, and no coordinate or copy of a photo is
kept.

## Privacy

The properties the app is built to hold, in one place:

| Property | How |
|---|---|
| No network for scanning | Detection is a local Go call. The only sanctioned egress is anonymous usage telemetry ([SPEC §2.14](SPEC.md#214-anonymous-usage-telemetry-telemetrydeck--the-one-network-exception)), dormant unless an App ID is injected at build time. |
| Masked by default | Findings carry a shape-preserving mask, never the raw value, until an explicit per-finding Reveal. |
| Temp copies deleted | Scanned content is materialized, scanned, then deleted — the same lifecycle for files and photos. |
| Screen-capture protection | Every value-revealing sheet gets an app-switcher privacy cover. |
| Clipboard auto-clear | Copied values clear on a configurable timer (Never / 30s / 1m / 2m). |
| Only the folders you allow | Apple gives an app no way to read Downloads, iCloud Drive, Desktop or Documents on its own. Each place is allowed once by you (the Files screen on iOS, the open panel or macOS's own Downloads question on the Mac), kept as a security-scoped bookmark, and shown with its status; access that is revoked in Settings > Privacy & Security > Files and Folders or lost to a moved folder is reported and re-asked, never assumed. The Mac app runs in the App Sandbox in every build. |
| Privacy manifest | `ios/FerretScan/Shared/PrivacyInfo.xcprivacy`, shipped in the iOS app, the widget and the Mac app, declares the required-reason APIs used and the two data types telemetry collects (product interaction, a per-install ID); no tracking. |
| No access to where you are | The app asks for no location permission and never asks where the device is. A photo's own stored location is read during a device scan and not kept (Photo locations, below). On iOS the scan details screen reads one switch, whether Location Services is on for the device (`CLLocationManager.locationServicesEnabled()`), to say whether the camera can add a location to new photos. |
| No accounts, no backend | Nothing to sign into; results stay on the device. |

See [`docs/threat-model.md`](docs/threat-model.md) for the STRIDE analysis and
[`docs/telemetry.md`](docs/telemetry.md) for exactly what telemetry would send.

The engine is **not committed here** — ferret-scan is an ordinary pinned Go module
dependency (`go.mod`), and `mobile-shared/` imports its public `pkg/scan`
(see [SPEC §8](SPEC.md#8-engine-dependency-an-ordinary-pinned-go-module)):

```text
   ferret-scan (go.mod dependency)  +  mobile-shared/ facade
                         │  gomobile bind ./mobile-shared
             ┌───────────┴────────────┐
             ▼                         ▼
     Mobile.xcframework           mobile.aar
        (SwiftUI, ios/)     (Compose, android/)
```

## Layout

| Path | What |
|---|---|
| `mobile-shared/` | gomobile facade: `FindDocuments`, `FindDocumentsWithProgress`, `ScanDocuments`, `CheckNames`, `SetScratchDir` (JSON in/out, plus a progress listener). The only Go here. |
| `scripts/bind.sh` | Runs `gomobile bind ./mobile-shared` for iOS, macOS and Android |
| `scripts/check-third-party.sh` | CI check that `THIRD-PARTY` matches the Go modules `go.mod` links |
| `scripts/seed-sim-testdata.sh` | Writes a synthetic test corpus (fake PII only) into the iOS Simulator for manual testing |
| `scripts/make-mac-icons.py` | Derives the macOS app-icon set from `icon-1024.png` |
| `ios/` | SwiftUI app (`FerretScan/`, the `FerretScanWidget/` extension, unit and UI tests, `project.yml`). The Mac app compiles everything in `FerretScan/` except the iOS shell (app, tab bar, scan screen, folder picker), so most of the Swift is shared |
| `macos/` | native macOS SwiftUI app (`FerretScanMac/`, plus unit and UI tests); its Xcode project is generated from `ios/project.yml` |
| `android/` | Jetpack Compose app |
| `Makefile.ios`, `Makefile.macos`, `Makefile.android` | build pipelines |
| `.github/` | CI: `tests-apple.yml` (unit + UI suites for iOS and macOS), `release-apple.yml` (the tag-triggered release: the suites once, both apps built and verified, the release published), CodeQL, the Android equivalents, and the pinned-toolchain actions |
| `go.mod` / `go.sum` | the pinned engine version every build resolves to (`go mod verify` checks it) |
| `THIRD-PARTY` | attribution + license texts for the Go modules linked into the binding |

### Docs

| Doc | What |
|---|---|
| [`SPEC.md`](SPEC.md) | source of truth: features, architecture, parity contract |
| [`FEATURES.md`](FEATURES.md) | feature list and implementation status |
| [`UPSTREAM.md`](UPSTREAM.md) | history of the ask to ferret-scan for a public file-scan API — **landed; the inject step is gone** |
| [`docs/ios-issues-coverage-and-remediation.md`](docs/ios-issues-coverage-and-remediation.md) | open iOS parity issues: the exported report makes an unqualified clean claim, the Insights delta never re-reports a returning finding, and remediation tracking is absent (all fixed/added on Android) |
| [`docs/upstream-request-pkg-scan-context.md`](docs/upstream-request-pkg-scan-context.md) | the match-context ask (**shipped** in engine `aed0678`), kept as the rationale |
| [`docs/macos-design.md`](docs/macos-design.md) | the macOS app: decisions (native SwiftUI, App Sandbox in every channel, one standing read-only grant for Downloads), what shipped and what is left (notarization) |
| [`docs/threat-model.md`](docs/threat-model.md) | STRIDE threat model |
| [`docs/telemetry.md`](docs/telemetry.md) | what the opt-in telemetry sends |
| [`docs/backlog.md`](docs/backlog.md) | shipped / in-flight / not-yet-built |
| [`docs/iphone-data-surface.md`](docs/iphone-data-surface.md) | what is reachable on iOS and what is sandboxed away |
| [`docs/ios-sensitive-data-lifecycle-parity.md`](docs/ios-sensitive-data-lifecycle-parity.md) | the materialize → scan → delete contract |
| [`docs/android-design-guide.md`](docs/android-design-guide.md) | Android UI conventions |
| [`docs/android-security-findings-2026-07.md`](docs/android-security-findings-2026-07.md) · [`docs/android-ux-audit-2026-07.md`](docs/android-ux-audit-2026-07.md) | the July 2026 Android security review and UX audit |
| [`CHANGELOG.md`](CHANGELOG.md) · [`CONTRIBUTING.md`](CONTRIBUTING.md) · [`SECURITY.md`](SECURITY.md) | notable changes · how to contribute · how to report a vulnerability |

## Prerequisites

**Shared (both platforms) — the Go → native bind toolchain:**

| Need | Why | Install |
|---|---|---|
| **Go 1.27** | builds the engine + `mobile-shared/` facade | [go.dev/dl](https://go.dev/dl/) or `brew install go` (the `go` line in [`go.mod`](go.mod)) |
| **`gomobile` + `gobind`** | binds Go to `.xcframework` / `.aar` | **Nothing to install.** [`scripts/bind.sh`](scripts/bind.sh) runs `go tool gomobile` from the `tool` directive in `go.mod` and builds `gobind` from the same locked `golang.org/x/mobile` version, so `go mod verify` covers the code generator that produces the shipped binary. A `gomobile` in `$GOPATH/bin` is never used (never `go install … @latest` one: the CLI generates the shipped binary). `gomobile init` is not needed for iOS or macOS. |
| `git` | Go module fetches | preinstalled on macOS |

**iOS and macOS additionally need:** full **Xcode** (not just Command Line Tools — the build
runs `xcodebuild` and the Simulator). After installing it, point the command-line tools at
it and fetch the iOS Simulator runtime, which Xcode no longer bundles:

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -license accept
xcodebuild -runFirstLaunch
xcodebuild -downloadPlatform iOS
```

CI pins Xcode 26.6 (17F113) and xcodegen 2.46.0 in
[`.github/actions/setup-apple-toolchain`](.github/actions/setup-apple-toolchain/action.yml);
any Xcode 26 or newer builds the project (the deployment targets are iOS 16 and macOS 14),
and CI is the arbiter when a local result differs. Xcode 27 shows simulated devices in
**Device Hub** (`Xcode.app/Contents/Applications/DeviceHub.app`) instead of Simulator.app;
`make -f Makefile.ios run` opens whichever one your Xcode has. **xcodegen** (`brew install xcodegen`)
generates the `.xcodeproj` from `project.yml`; a newer release than CI's pin is fine. The
macOS app builds and runs directly on this Mac (no Simulator); see
[`Makefile.macos`](Makefile.macos).

**Android additionally needs:** **JDK 17** (`brew install --cask corretto@17` — the
version the Android Gradle Plugin requires; if a committed
`gradle/gradle-daemon-jvm.properties` pins a different daemon JVM it will be
auto-provisioned), the **Android SDK + NDK** (via Android Studio's SDK Manager:
SDK Platform 36, Build-Tools, **NDK (Side by side)** — gomobile needs it — and
CMake), and a **Gradle** wrapper (`android/gradlew`; generate the wrapper jar once
with a system `gradle`, or open `android/` in Android Studio). gomobile needs no
`init`: setting `ANDROID_NDK_HOME` is enough for the bind.
Env: `ANDROID_HOME`, `ANDROID_NDK_HOME`. See [`android/README.md`](android/README.md)
for the full one-time setup.

## Build

```bash
# iOS
make -f Makefile.ios all       # verify → bind → xcodegen → build → run in Simulator

# macOS
make -f Makefile.macos all     # verify → bind → xcodegen → build → run on this Mac

# Android
make -f Makefile.android all   # verify → bind → assemble → install → launch

# Verify the dependency graph (go mod verify + go vet), either platform:
make -f Makefile.ios verify
```

> **The engine pin lives in [`go.mod`](go.mod)** — ferret-scan is an ordinary
> versioned Go module dependency, so a fresh clone builds the exact same engine and
> `go mod verify` (the `verify` target that gates every build) checks every
> dependency's contents against the hashes in `go.sum`. The same version is parsed
> out of `go.mod` for the About screen on both platforms, so what is displayed can
> never disagree with what was linked. To build against a different engine:
>
> ```bash
> go get github.com/awslabs/ferret-scan/v2@<tag-or-commit>
> ```

## Test

```bash
# Go facade — a normal module now, so just run them (no engine checkout needed):
go test ./mobile-shared/

# iOS — unit + UI tests. `make … test` binds the framework + regenerates the
# .xcodeproj (via xcodegen) first, so it works on a fresh clone. It defaults to
# SIMULATOR="iPhone 17" IOS_VERSION=26.5; pass a device and runtime from
# `xcrun simctl list devices available` / `xcrun simctl list runtimes` if yours differ:
make -f Makefile.ios test
make -f Makefile.ios test IOS_VERSION=27.0 SIMULATOR="iPhone 17"
# (equivalent raw run, once the framework + project exist:
#  xcodebuild -project ios/FerretScan.xcodeproj -scheme FerretScan \
#    -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' test)

# macOS — unit tests run natively on this Mac. The Mac unit bundle also compiles and
# runs the whole iOS unit suite, so it is the quick cross-platform check:
make -f Makefile.macos test
# macOS UI suite — needs an unlocked, idle screen and, once, `sudo DevToolsSecurity -enable`:
make -f Makefile.macos test-ui

# One test, RealDocScanTests, needs a local fixture and SKIPS in CI. Stage it outside
# ~/Downloads so the Simulator never stalls on a privacy consent prompt (see the test):
mkdir -p /tmp/ferret-scan-fixtures && cp ~/Downloads/10-MB-Test.docx /tmp/ferret-scan-fixtures/

# Android — JVM unit tests + instrumented tests (engine runs in the Android runtime)
cd android && ./gradlew test            # unit (e.g. FindingKeyTest, RememberFolderTest)
make -f Makefile.android test           # instrumented (needs a device/emulator)
```

## Security scanning (pre-commit)

`.pre-commit-config.yaml` runs checks on commit. The only host requirement is
[`pre-commit`](https://pre-commit.com) (`brew install pre-commit`); each hook is
fetched at the version the config pins.

| Hook | Covers |
| --- | --- |
| [pre-commit-hooks](https://github.com/pre-commit/pre-commit-hooks) | large files, JSON/YAML validity, private keys, test file names, no direct commits to `main`/`master` |
| [ferret-scan](https://github.com/awslabs/ferret-scan) | sensitive-data scan of the staged files, using the same engine this app ships |

```bash
pre-commit install            # activate the git hook (one time per clone)
pre-commit run --all-files    # scan the whole repo on demand
```

**External contributors: the `ferret-scan` hook needs a file you do not have.** It is
configured with `--config .devsecops/ferret-scan.yaml`, which is gitignored (it holds
internal-URL patterns), and ferret-scan exits 1 on every file when that path is
missing. Skip that one hook, for example `SKIP=ferret-scan git commit`, or drop the
`--config` argument in a local, uncommitted edit so it falls back to the root
[`ferret.yaml`](ferret.yaml). The other hooks run as normal.

Do not run `pre-commit autoupdate`: it would move the LicenseCheck hook past
2025.1.0 (deliberately held, reasons are in the config) and the ferret-scan `rev:`
on its own, which has to move together with `go.mod` (see
[CONTRIBUTING.md](CONTRIBUTING.md)).

## Unsigned, untrusted builds

Nothing here is signed with a certificate or notarized, so every build is
untrusted. The macOS build is ad-hoc signed (`CODE_SIGN_IDENTITY "-"`), which
uses no certificate and vouches for nobody. It is there only so macOS embeds the
app's entitlements and enforces the App Sandbox; CI fails a release build that
lacks them. Under the sandbox the Mac app reads only the folders you allow in the
open panel, plus your Downloads folder once you say yes to macOS's question (turn
that off in System Settings > Privacy & Security > Files and Folders). macOS
Gatekeeper will still block the app on first launch. Run only a
build you made yourself from source you have read, or one you downloaded from this
repository's [Releases](https://github.com/awslabs/ferret-scan-mobile/releases) page
and checked against its `checksums.txt`. Do not run a build that reaches you any
other way.

Releases are `vX.Y.Z` tags; the version is `MARKETING_VERSION` in
[`ios/project.yml`](ios/project.yml), shared by iOS and macOS, and the release
workflow refuses a tag that disagrees with it. A tag publishes a GitHub release with
the macOS zip, the unsigned iOS IPA and their checksums, and its notes open with what
"unsigned" means on each platform. The IPA installs on an iPhone only after you sign
it with your own Apple ID (a free Personal Team and Developer Mode are enough; the
signature lasts 7 days), and macOS blocks the Mac app until you allow it. Both stay
so until the builds are signed and notarized. See
[`CONTRIBUTING.md`](CONTRIBUTING.md#cutting-a-release-ios-and-macos).

## Status

- iOS and Android must stay at feature parity — see [SPEC §5](SPEC.md#5-uifeature-parity--the-alignment-contract).
- The feature list and full implementation status are in
  [`FEATURES.md`](FEATURES.md).

### Recently shipped (iOS)

- **Scan details** — after a device scan, Home shows one row under Review instead of
  up to five lines of small text. The row says in amber how much the scan could not
  check ("2 files and 37 photos not checked"), and opens a screen with what was
  scanned, what was not checked and why, the photos that store a location, and the
  settings the scan ran with. A setting changed since the scan is named with both
  values, above a Scan again button.
  (`ScanDetails.swift`, `Components/ScanDetailsView.swift`)
- **Results keep the settings they were scanned with** — the "Scanned with" line
  describes the scan on screen, so changing a setting afterwards no longer changes
  what the results say about themselves. The Scan tab leaves a device scan's results
  alone, as Home does: it names the changed setting, and its Scan again runs the
  device scan, files and photos together.
  (`ScanOptions.swift`, `ScanViewModel.swift`, `ContentView.swift`)
- **Photo locations** — a device scan says how many of the photos it checked store
  where they were taken ("143 of 200 photos store where they were taken") and the scan
  details screen shows them as a grid of pictures you can tap, photos with no text and
  HEIC photos included. The app reads each photo's position and hands it to the engine as a
  one-pixel JPEG; the engine's `METADATA` check decides, so the detector switch and the
  report level apply. A count and the pictures only: no finding, nothing in the totals
  or in Insights, no coordinate and no copy of a photo kept. A photo that also has
  findings stays hidden until you ask to see it.
  (`PhotoLocation.swift`, `PhotoLocationViews.swift`)
- **Camera location** — when photos store a location, the scan details screen also
  says whether the camera is probably still adding one to new photos, and what that
  was read from ("8 of your 10 newest camera photos store one"). iOS gives an app no
  way to read the Camera's own setting, so it is worked out from the newest camera
  photos and from whether Location Services is on for the device. While the camera is
  probably still adding it, the screen gives Apple's steps for stopping it; the steps
  for sending a photo without its location and for removing it show whenever photos
  have one. The app asks for no location permission and never asks where the device is.
  (`CameraLocation.swift`, `Platform/LocationServicesSwitch.swift`)
- **Places** (#78) — iOS cannot read Downloads, iCloud Drive or On My iPhone without
  the user confirming each folder once in the Files screen, so the app makes that one
  tap: the first launch asks "Where should Ferret Scan look?", lists Photos and each
  folder place with a status and one button (Allow, Allow again, Open Settings), and
  **Allow everything** walks through the prompts in turn. Every grant is kept between
  launches; access that is revoked in Settings or lost to a moved folder shows as
  "Needs attention" with a one-tap fix, and a device scan that had to skip a place
  reads as partial, never as clean. The list has a row only for a place that adds
  something to a scan: Downloads has none once iCloud Drive and On My iPhone, which
  hold it, are both allowed, and the app's own folder is listed only in a build that
  shares it with the user, which a released build does not. (`Places.swift`,
  `PlacesFlow.swift`, `PlacesListView`, `PlacesCard`)
- **Legacy MS Office support** (engine v2.3.0) — `.doc` / `.xls` / `.ppt` (OLE
  Compound File) now scan, both body text and document properties. Before this the
  engine rejected them outright, so nothing in such a file was examined at all.
- **3-tab Home shell** — Home / Scan / Insights with a persistent Home landing
  (risk cards, "Scan Something" launch pad, recent scans; Settings in the nav bar).
  Cross-area moves are one tap; the post-scan dashboard auto-opens only for
  user-initiated Scan-tab scans. (`RootTabView`, `HomeView`)
- **Photo / OCR scan** — Pick images; text is extracted on-device with Vision and
  run through the engine. Content-hash finding identity; same materialize → scan →
  delete lifecycle as file scans. (`PhotoScanView`, `PhotoOCRScanner`)
- **On-device AI second opinion** (iOS 26+, Apple Intelligence) — an optional
  per-finding "Double-check with AI" that runs Apple's Foundation Models entirely
  on-device (no network). It is **raise-only**: it can up-rank a finding to High when
  a value looks genuinely high-risk, shows an advisory "AI suspects test" flag for
  likely test/placeholder values _without changing the risk band_, and never lowers
  confidence, hides, or creates findings. Judgment is per-item and scoped to revealed
  findings. (`FindingVerifier.swift`, `AISecondOpinionView`)
- **Dashboard** — AV-style threat gauge, stat tiles (with chevrons), findings-by-type
  breakdown, file-health bar. Every element is a clickable, filterable drill-down.
- **Insights** — Persistent deduplicated history (1000-record cap, non-destructive
  load). **Active Findings** vs **All-Time Total** tiles; **Risk Trend** chart plots
  active findings over time (rises/falls, not cumulative-only); **Scan History**
  groupable flat / by week / by month.
- **Appearance (System / Light / Dark)** — Applied at the window level so it
  cascades to sheets and reverts to System correctly.
- **Clipboard privacy** — Copy a finding's value (raw only after Reveal) with a
  configurable auto-clear (Never / 30s / 1m / 2m); every value-revealing sheet has
  an app-switcher privacy cover.
- **Delta banner** — Non-blocking "3 new · 1 removed" capsule on file-list refresh.
- **Export Report** — On-device PDF + CSV (never raw values), via the share sheet.
- **App icon badge**, **scan reminder**, **home-screen widget** (WidgetKit, 3 sizes),
  **Quick Actions**.
- **Scan honesty / Android-parity guardrails** — refuses to scan when every detector
  is disabled (with a clear message); a "Save scan history" opt-out; a coverage caveat
  that NAMES the bands withheld ("Scanned with N of M detectors · high-risk findings
  only") on the risk banner and dashboard, written from what the scan on screen ran
  with and not from the settings as they are now; and fail-loud handling of files
  that can't be decoded (marked Skipped ·
  "Could not be read", with a partial-results banner).

### macOS

- **Native Mac app** (`macos/`), not Catalyst: the same engine and most of the same
  Swift as iOS, with AppKit doors (open panel, drag-and-drop, Dock badge, a Settings
  window) where the Mac idiom differs. Design and status in
  [`docs/macos-design.md`](docs/macos-design.md).
- **App Sandbox in every build.** The app reads only what you allow: folders through
  the open panel, kept as security-scoped bookmarks, plus **Downloads** through the
  sandbox's read-only Downloads entitlement, which makes macOS ask its own Files and
  Folders question once (turn it off in System Settings > Privacy & Security > Files
  and Folders). A **Places** pane in Settings shows each place with its status and one
  button; every allowed place is restored at launch and covered by Scan My Mac.
- **Release lane checks the built app**, not the project: version, privacy manifest,
  icon and category, the sandbox and Downloads entitlements, hardened runtime without
  `get-task-allow`, and a ten-second launch of the Release binary
  ([`release-apple.yml`](.github/workflows/release-apple.yml)). Signing and
  notarization are the open items; see [Unsigned, untrusted builds](#unsigned-untrusted-builds).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to report issues and submit
changes, and [CHANGELOG.md](CHANGELOG.md) for notable changes. This project has
adopted the [Amazon Open Source Code of Conduct](https://aws.github.io/code-of-conduct).

## Security

If you discover a potential security issue, please notify AWS/Amazon Security
via the [vulnerability reporting page](https://aws.amazon.com/security/vulnerability-reporting/)
— do **not** create a public issue. See
[CONTRIBUTING.md](CONTRIBUTING.md#security-issue-notifications).

## License

Apache-2.0 — see [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).

The Go engine is statically linked into the native binding, so its dependencies are
redistributed with the app. [`THIRD-PARTY`](THIRD-PARTY) carries their attributions
and full license texts (all Apache-2.0 / MIT / BSD — no copyleft).
