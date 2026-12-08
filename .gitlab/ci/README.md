# GitLab CI

This is the GitLab version of the GitHub Actions workflows in `.github/workflows/`
(`.gitlab-ci.yml` and `.gitlab/ci/`), for a copy or mirror of this repository on a GitLab
instance. GitHub Actions is the project's CI: GitHub does not read these files, and nothing here
runs there.

**Keeping the two in step.** The step bodies under `.gitlab/ci/scripts/` are copies of the
workflows' `run:` blocks, and nothing checks that they still match. Each script's header names the
workflow, job and step it came from. A pull request that changes a workflow step should make the
same change in the matching script.

The pipelines use nothing that belongs to one GitLab installation: no instance-specific runner
tags, images, registries or settings. Everything an installation has to provide is listed under
[Setting up a new GitLab](#setting-up-a-new-gitlab).

## Which workflow became which job

| GitHub workflow | GitLab file | Jobs | Runs on |
|---|---|---|---|
| `tests-apple.yml` (go-tests) | `go.yml` | Go facade tests | Linux |
| `tests-apple.yml` (apple-tests) | `apple.yml` | iOS/macOS Unit tests, iOS/macOS UI tests | macOS |
| `tests-android.yml` | `android.yml` | Unit tests (JVM) | Linux |
| `release-android.yml` | `android.yml` | Android Release Build (tag, or manual) | Linux |
| `test-build-android.yml` | `android.yml` | Android Test Build (manual) | Linux |
| `changelog-check.yml` | `changelog.yml` | Check the release note (merge requests) | Linux |
| `changelog-promote.yml` | `changelog.yml` | Promote CHANGELOG on release (tag `v*`, or manual) | Linux |
| `release-apple.yml` | `apple.yml`, `release.yml` | Build iOS, Build macOS, Assemble the release, Publish the release | macOS, then Linux |
| `codeql.yml`, `codeql-android.yml` | not converted | | |

The Apple and Android step bodies are the GitHub `run:` blocks, extracted into
`.gitlab/ci/scripts/` and `.gitlab/ci/scripts/apple/` with only the GitHub-specific parts
changed (annotations, the step summary, the temp folder).

## What has run, and what has not

Run on a private GitLab 19.5 installation with Linux Kubernetes runners, and green:

- Go facade tests, in merge request, branch, manual and tag pipelines
- Unit tests (JVM), 475 tests
- Android Test Build and Android Release Build, including the APK telemetry check, both with no
  telemetry ID and with one supplied (the ID was injected and appeared nowhere in the log)
- A real `vX.Y.Z` tag pipeline: Go tests, the Android release build (about 5 minutes, the unsigned
  APK and mapping file as artifacts) and Promote CHANGELOG start by themselves; with nothing to
  promote, nothing is pushed. A `v*` tag that is not `vX.Y.Z` makes Promote CHANGELOG fail, as on
  GitHub.
- Check the release note, for a merge request that needs no note
- Assemble and Publish, with stand-in files in place of the Apple builds: the release was created
  with its five files, and a second run refreshed it instead of failing
- `image:` taken from a job variable, and overridden by a pipeline variable (the way `MACOS_IMAGE`
  works)

**Dry run of the macOS jobs on Linux.** The four test jobs, Build iOS, Build macOS and Assemble
were run as GitLab would run them (variables, `extends`, before/after scripts, artifacts and the
`sandbox.env` hand-over) inside the CI image, with the scripts under bash 3.2.57, the shell macOS
ships, and with stand-ins for `xcodebuild`, `xcrun`, `codesign`, `ditto`, `PlistBuddy`, `xcodegen`,
`DevToolsSecurity` and the Go toolchain. The stand-ins build their output from the repository's
real Info.plists, entitlements, privacy manifest and version numbers. 16 scenarios, 24 job runs,
all as expected: tests passing and failing, no simulator, SDK too old, Xcode build mismatch and
`any`, a missing Xcode, developer mode on and off, a release with and without telemetry (the ID
redacted from the log, the credential file removed even when the build fails), a wrong tag, a
manual run, a stub framework in the bundle, a missing hardened runtime. Three deliberate
breakages (a wrong artifact path, a missing cleanup step, a missing redaction) were each caught. This
proves the scripts, the job wiring and the checks; it proves nothing about Xcode itself. The
stand-ins are not part of this repository.

**Never run on a macOS runner:** the real `xcodebuild`, simulators, `codesign` and the Gatekeeper
and sandbox behaviour of the built apps. The first run on a macOS runner is the real test, so
expect to fix something (see the next section). Not run either: a release-note check that demands
a fragment, the `no-changelog` label, and a changelog push that succeeds (the push needs a token,
see below).

Pins verified against their publishers: Go 1.27.4 darwin archives (go.dev's published sha256),
xcodegen 2.46.0 (downloaded and checked), the Go image digest, Corretto 21, the Android
command-line tools, and the Gradle wrapper.

## Setting up a new GitLab

### 1. Linux jobs

Any runner that takes untagged jobs and runs a Linux container (Docker or Kubernetes executor)
and can pull `public.ecr.aws/docker/library/golang` (or the image you name in `GO_IMAGE`). If
your Linux runners only take tagged jobs, either let them take untagged ones or add
`default: tags: [...]` in `common.yml`.

The Android jobs install the JDK, SDK and NDK themselves and need about 4 CPUs and 6 GiB. On a
1 CPU, 1 GiB job container they do not pass: one run was OOM-killed and another hit the 45-minute
timeout in the Kotlin compile, against 4 minutes with the resources. `android.yml` asks a
Kubernetes runner for them with GitLab Runner's `KUBERNETES_CPU_REQUEST`, `KUBERNETES_CPU_LIMIT`,
`KUBERNETES_MEMORY_REQUEST` and `KUBERNETES_MEMORY_LIMIT` variables. The
[runner documentation](https://docs.gitlab.com/runner/executors/kubernetes/) says the values are
restricted to the maximum the runner's administrator set and are not used when no maximum is
set; other executors do not read them. So on any other kind of runner, or a Kubernetes runner
that does not allow overrides, the job gets whatever that runner gives by default: check the
`Runner resources:` line that `setup-android.sh` prints, and size the runner if it is too small.
To ask for other numbers, set the same four names as project variables.

The project needs CI/CD, Releases and the Package registry turned on. The pipelines were tested
only on GitLab 19.5; an older installation may reject newer keywords (`workflow:auto_cancel`,
`allow_failure:exit_codes`, variables in `tags`), and the CI lint in the project's pipeline editor
says which.

### 2. macOS jobs

They stay out of the pipeline until the project variable `MACOS_RUNNER_TAG` is set. Two ways to
get a runner:

**A. GitLab's hosted macOS runners** (GitLab.com Premium or Ultimate, or open-source programs; the
documentation calls them beta). Set:

| Variable | Value |
|---|---|
| `MACOS_RUNNER_TAG` | `saas-macos-medium-m1` |
| `MACOS_IMAGE` | `macos-26-xcode-26` (the default in `apple.yml`, chosen because GitHub builds with Xcode 26.6; the tests refuse an SDK older than 26) |
| `APPLE_UI_TESTS` | `false`: the hosted runners are headless and the documentation says UI-driven test workloads are not supported, so the two UI suites cannot run there |
| `XCODE_BUILD` | `any`, unless the image's Xcode is build 17F113 |
| `XCODE_APP` | only if the image's Xcode is not at one of the default paths; the jobs print the Xcode apps that exist when none matches |

Limits the documentation lists: no bring-your-own image, long queues are possible when machines
are scarce, and jobs sometimes hang until the timeout. See
[Hosted runners on macOS](https://docs.gitlab.com/ci/runners/hosted_runners/macos/).

**B. A Mac you own** (shell executor). Install and register it by the
[GitLab Runner macOS instructions](https://docs.gitlab.com/runner/install/osx/): use a local GUI
terminal (not SSH), the shell executor, and turn on automatic login so the runner is back after a
reboot (it runs as a user LaunchAgent, which needs that user's login session). Give it one tag and
set `MACOS_RUNNER_TAG` to it. The Mac needs Xcode 26.6 (build 17F113) at
`/Applications/Xcode_26.6.app`, the iOS and macOS 26 SDKs and an iPhone simulator runtime,
`curl`, `python3`, `unzip` and `shasum`, and for the macOS UI suite either developer mode already
on (`DevToolsSecurity -status`) or passwordless `sudo` for `DevToolsSecurity -enable`. Register it as
a project runner locked to this project: a shell runner runs merge request jobs as your user, with
your keychain and files.

### 3. Variables (Settings > CI/CD > Variables)

| Variable | Needed for | Notes |
|---|---|---|
| `MACOS_RUNNER_TAG` | every Apple job and the release jobs | Tag of the macOS runner. Unset: those jobs are not created. |
| `MACOS_IMAGE` | hosted macOS runners | Image name, default `macos-26-xcode-26`. The shell executor has no `image` support, so on a Mac of your own it should have no effect (untested). |
| `APPLE_UI_TESTS` | the two UI suites | `false` leaves them out. |
| `XCODE_APP`, `XCODE_BUILD` | a runner with another Xcode | Defaults: three candidate paths for Xcode 26.6 and build 17F113. `XCODE_BUILD=any` skips the build check. |
| `GO_IMAGE` | Linux jobs | Another image or registry for Go. |
| `TELEMETRY_DECK_APP_ID_IOS`, `TELEMETRY_DECK_APP_ID_MACOS`, `TELEMETRY_DECK_APP_ID_ANDROID` | telemetry in release builds | Masked, and protected if you also protect the `v*` tags (below). Unset: the builds ship with telemetry off and say so in the log. |
| `PROMOTE_PUSH_TOKEN` | Promote CHANGELOG on release | A project access token with `write_repository` and a role that may push to the default branch, masked. Without it the job tries the job token, which needs Settings > CI/CD > Job token permissions > "Allow Git push requests to the repository". If the push is refused the job ends with a warning (exit 42) and the CHANGELOG is not promoted; it is safe to run again. **On a mirror of the GitHub repository, leave this unset and the job-token push off:** GitHub's own workflow promotes the changelog and the commit arrives through the mirror, and a second promotion made on the GitLab side would give the two default branches different commits. |

Project variables outrank the defaults in these files, so none of the files needs editing.

### 4. Cutting a release

How the project cuts a release is in `CONTRIBUTING.md` (Cutting a release). This is what the same
`vX.Y.Z` tag does on a GitLab project, and what the project needs for it.

1. `MARKETING_VERSION` and the build number in `ios/project.yml` are bumped and merged first.
2. Protect the `v*` tags (Settings > Repository > Protected tags), so protected variables reach tag
   pipelines and not anyone's branch.
3. The tag `vX.Y.Z` arrives, pushed or mirrored. The tag pipeline runs the Go and Apple tests, then the iOS and macOS
   release builds (a build fails if the tag differs from `MARKETING_VERSION`), assembles
   `checksums.txt` and the notes, and creates the GitLab release. The files go to the Package
   registry and are linked on the release page. The Android release build and the CHANGELOG
   promotion run beside that and do not wait for the tests, as on GitHub.
4. To rehearse without a tag, start a pipeline on a branch with Build > Pipelines > New pipeline:
   it runs the tests, the Apple builds and the assembly, and publishes nothing.

## What to watch on the first macOS run

Nothing below has run on a Mac yet. These are the places a first run is most likely to need a fix.

- **Unit tests on a headless runner.** GitLab's hosted macOS runners are headless, and its
  documentation says workloads that need UI interaction, such as `testmanagerd`, are not
  supported. The iOS suites run inside a simulator and the macOS unit tests run inside the Mac
  app, so any of the four test jobs could fail there for that reason. If so, use a Mac of your own
  (option B), or keep `APPLE_UI_TESTS=false` and treat the unit-test jobs as advisory by adding
  `allow_failure: true` to `.apple-tests` in `apple.yml` until they are understood.
- **Xcode app paths.** The two paths in `XCODE_APP` that follow GitLab's documented naming are
  inferred, not seen. The job lists the Xcode apps it finds when none matches, and
  `XCODE_BUILD=any` skips the build number. Paths must not contain spaces.
- **Simulator runtimes.** `pick-simulator.sh` takes the newest iPhone simulator whose iOS is not
  newer than the SDK. If an image has no iOS 26 runtime the iOS jobs fail with a clear message.
- **Time on one Mac.** A shell runner takes one job at a time, so the four test jobs run one after
  the other (GitHub ran them side by side). Register more runners with the same tag, or raise
  `concurrent` in the runner's `config.toml`, if that is too slow.
- **Leftover simulators.** A Mac you own keeps the booted simulator after a job ends. It does no
  harm, and `xcrun simctl shutdown all` clears it.

## Network access the jobs need

`public.ecr.aws` (the Go image), `proxy.golang.org` and `sum.golang.org` (Go modules),
`go.dev` (Go on the Mac), `github.com` (xcodegen, and the TelemetryDeck Swift package that Xcode
resolves, pinned by commit), `corretto.aws`, `dl.google.com` and `services.gradle.org` (JDK,
Android SDK, Gradle wrapper check), and Gradle's dependency repositories (`repo.maven.apache.org`,
`plugins.gradle.org`, `dl.google.com/dl/android/maven2`). A network that blocks any of them needs
a mirror and the matching change to the download URLs in `scripts/`.

## Pins

Images and downloads are pinned by digest or sha256, as the GitHub actions were pinned by commit:
the Go image (`common.yml`), Corretto 21, the Android command-line tools, the Android NDK 27.3 and
the Gradle wrapper (`android.yml` and `scripts/`), and the Apple tools (`apple.yml`,
`scripts/apple/setup-toolchain.sh`).

## Not converted

CodeQL is a GitHub code-scanning product. GitLab's counterpart is the SAST template
(`Security/SAST.gitlab-ci.yml`); adding it is a separate decision.
