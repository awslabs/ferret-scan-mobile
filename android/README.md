# Ferret Scan — Android

A native Android app for finding & reviewing sensitive data on-device, mirroring
the iOS app under [`../ios`](../ios). Both apps are thin UI layers over the **same
Go scanning engine**: the [`mobile-shared/`](../mobile-shared) facade is injected
into a pinned upstream [ferret-scan](https://github.com/awslabs/ferret-scan)
checkout at build time and bound with
[gomobile](https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile) into a native
library — an `.xcframework` for iOS, an `.aar` for Android — and the platform UI
calls into it. The engine itself is **not committed here** (see
[SPEC §8](../SPEC.md#8-engine-dependency-compile-time-pinned-one-way)); the
detection logic is never reimplemented per platform.

```
   pinned upstream ferret-scan engine  +  mobile-shared/ facade
              (fetched at build, not committed)     JSON in / JSON out
                         │  gomobile bind (same Go source)
          ┌──────────────┴──────────────┐
          ▼                              ▼
   Mobile.xcframework              mobile.aar
     (SwiftUI app)           (Jetpack Compose app, here)
```

## Architecture

| Concern                                                      | Where it lives                                                                                                                                                                                                                                    |
| ------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Deciding which files are scannable; detecting sensitive data | Go facade [`../mobile-shared`](../mobile-shared) over the pinned upstream engine (unchanged)                                                                                                                                                      |
| Bridge over the bound library                                | [`Bridge.kt`](app/src/main/java/com/awslabs/ferretscan/Bridge.kt) (`DocumentFinder`, `Scanner`) — the Kotlin counterpart to the iOS `DocumentFinder`/`Scanner` facades                                                                            |
| Data models                                                  | [`ScanModels.kt`](app/src/main/java/com/awslabs/ferretscan/ScanModels.kt) — mirrors `ScanModels.swift`                                                                                                                                            |
| State / flow                                                 | [`ScanViewModel.kt`](app/src/main/java/com/awslabs/ferretscan/ScanViewModel.kt) — `StateFlow`, mirrors the iOS `ScanViewModel`                                                                                                                    |
| UI                                                           | [`MainActivity.kt`](app/src/main/java/com/awslabs/ferretscan/MainActivity.kt), [`FindingViews.kt`](app/src/main/java/com/awslabs/ferretscan/FindingViews.kt), [`Sheets.kt`](app/src/main/java/com/awslabs/ferretscan/Sheets.kt) — Jetpack Compose |
| File access                                                  | [`SafImporter.kt`](app/src/main/java/com/awslabs/ferretscan/SafImporter.kt) — Android-specific                                                                                                                                                    |

### The one real platform difference: file access

The iOS app hands the Go finder a **real filesystem path** obtained from a
security-scoped folder URL. On Android, the Storage Access Framework returns
opaque `content://` URIs that have no filesystem path for Go to `os.Stat` /
`filepath.Walk`. So `SafImporter` enumerates the SAF selection to **metadata
only** and then, **one file at a time**, materializes a single file into the app's
private no-backup scratch dir (`noBackupFilesDir/scan-import`), passes that real
path to the _unchanged_ Go finder, and **deletes the copy before the next file**.
Peak on-disk plaintext is ~one file, and nothing is left behind after a scan (see
[the sensitive-data lifecycle doc](../docs/ios-sensitive-data-lifecycle-parity.md)).

Consequence worth knowing: **Remove** drops a file from the **current scan
session** — because the transient scratch copy is already deleted after each scan,
there is no persistent copy to remove, and the app never touches the user's
original file (it never requests write access to the source). A rescan re-lists
the file. If you want true source deletion later, switch the folder picker to a
writable `DocumentFile`-based delete against the SAF tree.

No storage permissions are declared in the manifest — the app only ever reads
what the user explicitly picks (plus, opt-in, photos and All-files access for Deep
scan). "Remember folders" (Settings, on by default) keeps a _persistable_ read grant
for each picked folder so Scan My Device covers them all; each is listed in Settings
with a remove control. Turning it off releases every grant, so the app then holds
**no standing access** across launches.

## Prerequisites (one-time)

```bash
# JDK 17 — required by the Android Gradle Plugin.
# Amazon Corretto is Amazon's own no-cost, production-ready OpenJDK build.
brew install --cask corretto@17

# Android Studio — bundles SDK, emulator, and Device Manager
brew install --cask android-studio
#   Launch once, finish the setup wizard, then in SDK Manager install:
#     - SDK Platform 36
#     - Android SDK Build-Tools
#     - NDK (Side by side)      <- gomobile needs this
#     - CMake

# Environment (add to ~/.zshrc)
export ANDROID_HOME="$HOME/Library/Android/sdk"
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/<installed-version>"
export PATH="$PATH:$ANDROID_HOME/platform-tools"
```

Nothing to install for gomobile. `scripts/bind.sh` runs `go tool gomobile` from the
`tool` directive in `go.mod` and builds `gobind` from the same locked module, so the
code generator is the version `go mod verify` checks (a `go install ...@latest` copy
would not be, and would not be used anyway). No `gomobile init` either:
`ANDROID_NDK_HOME` is all the bind needs.

You need **Go 1.26** (the version the pinned engine checkout pins in its own
`.go-version`), which is all the Go side needs.

### Gradle wrapper

The wrapper is committed (`gradle/wrapper/gradle-wrapper.jar` +
`gradle-wrapper.properties`), so `./gradlew` works out of the box — no system
Gradle needed. To bump the Gradle version later:

```bash
cd android
./gradlew wrapper --gradle-version <x.y.z>
```

## Build & run

From the repo root:

```bash
make -f Makefile.android verify # check engine.lock integrity (runs first below)
make -f Makefile.android aar    # gomobile bind -> android/libs/mobile.aar
make -f Makefile.android app    # assemble the debug APK
make -f Makefile.android run    # install + launch on a device/emulator
make -f Makefile.android all    # aar + app + run
```

The engine pin lives in [`../engine.lock`](../engine.lock) and is guarded by
`scripts/check-engine-lock.sh` (the `verify` target above, which `aar` depends on):
it validates the 40-hex SHA, requires the `# Engine version: vN.N.N` comment, and
cross-checks the upstream tag online (`SKIP_ENGINE_REMOTE_CHECK=1` to skip offline).
The engine version is injected into `BuildConfig.ENGINE_SHA_SHORT` at Gradle
configure time and shown in **Settings ▸ About ▸ Engine** as the short SHA.

### Testing on a device or emulator

- **Emulator**: create an AVD in Android Studio → Device Manager (an `arm64`
  system image runs natively on Apple Silicon), then
  `make -f Makefile.android emulator` to boot it.
- **Physical device**: enable Developer Options → USB debugging, connect, confirm
  with `adb devices`, then `make -f Makefile.android run`.
- **Instrumented tests** (run the Go engine inside the Android runtime):
  `make -f Makefile.android test`.

## Status

This app covers the iOS app's core flow: pick a folder, list scannable files
(with a skipped-files breakdown), scan for sensitive data with per-file findings,
reveal masked values on demand, aggregate findings, and configure detectors/scan
options. Scan settings persist, the sensitive-data lifecycle is hardened (per-file
scratch copies, session/launch wipes, re-mask on leave, `FLAG_SECURE`; see the
[lifecycle doc](../docs/ios-sensitive-data-lifecycle-parity.md)), and "Remember
last folder" is an opt-in (default off).

A few iOS surfaces are **not yet ported** — see the ranked parity gaps in
[SPEC §5](../SPEC.md#5-uifeature-parity--the-alignment-contract): the "not yet
scanned" tap affordance, document-list search/group/sort, and finding-level
All Findings (plus some LOW items).

Build the AAR per the steps above to exercise it end-to-end; it has not been
compiled against a real `mobile.aar` on this host.
