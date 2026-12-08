<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Contributing Guidelines

Thank you for your interest in contributing to our project. Whether it's a bug
report, new feature, correction, or additional documentation, we greatly value
feedback and contributions from our community.

Please read through this document before submitting any issues or pull requests
to ensure we have all the necessary information to effectively respond to your
bug report or contribution.

## Reporting Bugs/Feature Requests

We welcome you to use the issue tracker to report bugs or suggest features.

When filing an issue, please check existing open, or recently closed, issues to
make sure somebody else hasn't already reported the issue. Please try to include
as much information as you can. Details like these are incredibly useful:

- A reproducible test case or series of steps
- The version of our code being used
- Any modifications you've made relevant to the bug
- Anything unusual about your environment or deployment

> **Never include real sensitive data** (actual SSNs, credit card numbers, API
> keys, personal information) in an issue, screenshot, or test fixture — this
> project is a sensitive-data scanner; use clearly fake placeholder values
> (e.g. `000-00-0000`, `4111 1111 1111 1111`, `AKIAIOSFODNN7EXAMPLE`).

## Contributing via Pull Requests

Contributions via pull requests are much appreciated. Before sending us a pull
request, please ensure that:

1. You are working against the latest source on the _main_ branch.
2. You check existing open, and recently merged, pull requests to make sure
   someone else hasn't addressed the problem already.
3. You open an issue to discuss any significant work — we would hate for your
   time to be wasted.

To send us a pull request, please:

1. Fork the repository.
2. Modify the source; please focus on the specific change you are contributing.
   If you also reformat all the code, it will be hard for us to focus on your
   change.
3. Ensure local tests pass (see [Development](#development) below).
4. Add a release-note fragment under [changelog.d/](changelog.d/) if your change
   affects what a release ships (see [Changelog entries](#changelog-entries)
   below). Never edit `CHANGELOG.md` for it: that is what makes two open PRs
   conflict.
5. Commit to your fork using clear commit messages
   (this repo follows [Conventional Commits](https://www.conventionalcommits.org/),
   e.g. `feat(ios): …`, `fix(android): …`, `refactor(ios): …`).
6. Send us a pull request, answering any default questions in the pull request
   interface.
7. Pay attention to any automated CI failures reported in the pull request, and
   stay involved in the conversation.

## Development

Start with [`SPEC.md`](SPEC.md) — it is the source of truth for features,
architecture, and the iOS↔Android parity contract. In particular, contributions
must respect the project invariants (SPEC §7), including:

- **On-device only.** Never send anything off-device — no network calls, no
  analytics that transmit content.
- **Masked by default.** Raw values only behind an explicit Reveal; revealed
  values are never persisted.
- **Don't reimplement detection.** All detection/confidence/validator logic
  belongs to the [ferret-scan](https://github.com/awslabs/ferret-scan) Go
  engine (a pinned, compile-time dependency — engine changes go upstream, and
  engine sources are never committed here).
- **Keep the two apps at feature parity** (SPEC §5).

Build and test:

- iOS: `make -f Makefile.ios` targets; tests via
  `xcodebuild test -project ios/FerretScan.xcodeproj -scheme FerretScan`.
  The Xcode project is generated with [xcodegen](https://github.com/yonaskolb/XcodeGen) —
  run `xcodegen generate` in `ios/` after adding/removing files.
- Android: `make -f Makefile.android` targets; tests via `./gradlew test` (from `android/`).
- Pre-commit hooks (secret detection + SAST) run on every commit — install
  [pre-commit](https://pre-commit.com) and run `pre-commit install`.
- GitLab: `.gitlab-ci.yml` and `.gitlab/ci/` hold the same pipelines for a copy of this
  repository on a GitLab instance (see `.gitlab/ci/README.md`). GitHub does not run them.
  Their scripts are copies of the workflows' `run:` blocks, so a change to a workflow step
  needs the same change in the matching script under `.gitlab/ci/scripts/`.
- **Bumping the engine pin:** the engine is an ordinary Go module, so the pin is
  `go.mod`/`go.sum` (`go get github.com/awslabs/ferret-scan/v2@<tag>`; the
  `verify` target, `go mod verify`, runs before every build). The same version is
  also written in three more places that must move together, or the scanner that
  gates commits and the engine that ships disagree: the `ferret-scan` hook `rev:`
  **and** its `additional_dependencies: ["ferret-scan==X.Y.Z"]` in
  `.pre-commit-config.yaml`, and `EngineVersion.swift` for both platforms
  (`ios/FerretScan/Generated/` and `macos/FerretScanMac/Generated/`). Then run
  `scripts/check-third-party.sh` and, if it fails, update the Go list in
  `THIRD-PARTY` (see its header), and re-derive the golden-docx counts in
  `ios/FerretScanTests/RealDocScanTests.swift` locally (that test skips in CI).

### Changelog entries

`CHANGELOG.md` is hand-written prose, and the release notes are built from it. Each
pull request writes its entry as a file of its own under [changelog.d/](changelog.d/)
instead of editing `## [Unreleased]`: every open pull request used to edit the same
lines, so any two of them conflicted, and resolving those conflicts by hand is how
notes got lost. A `v*` tag renders the fragments into a dated section below
`[Unreleased]` and removes them, in one commit on `main`.

A pull request **needs a fragment** when it changes something a user runs: files
under `ios/`, `macos/`, `android/` or `mobile-shared/` (tests and test directories
excluded), `go.mod`, `go.sum`, or `scripts/bind.sh`. Documentation, CI, the other
scripts, the Makefiles and test-only changes need none. The `CHANGELOG` check on
the pull request computes the list and names your files. A change that is real but
not user-visible (a pure refactor) takes the `no-changelog` label instead; that
records the decision on the pull request, and it does not allow a direct edit of
`[Unreleased]`.

Name the file `changelog.d/NNNN-slug.md`, where `NNNN` is the issue number
zero-padded to four digits and the slug is lowercase kebab-case. A pull request
without an issue names the pull request: `changelog.d/pr123-some-fix.md`. Its
content is exactly the entry you would have written under `[Unreleased]`: one
heading (`### Added`, `### Changed`, `### Fixed`, `### Security`), a blank line,
then `- ` bullets with continuation lines indented two spaces, and nothing else.
An entry that belongs under two headings is two fragments. `changelog.d/README.md`
has the full rules and an example, and `make changelog-preview` prints the section
the next release would add.

### Cutting a release (iOS and macOS)

iOS and macOS share one version line: `MARKETING_VERSION` in `ios/project.yml`
(pre-1.0 [SemVer](https://semver.org): new features bump the middle number, fixes
the last) and `CURRENT_PROJECT_VERSION`, the build number, which goes up by one
per release. Android keeps its own `versionName`/`versionCode` on purpose (SPEC §5).
Nothing is signed with a certificate or notarized; every release build is untrusted.

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `ios/project.yml`.
2. Open a PR with that change, label it `no-changelog` (the bump is not a release
   note, and the changelog check otherwise asks for a fragment because
   `ios/project.yml` changed), get it reviewed and merged. Do **not** edit
   `CHANGELOG.md`: the entries are already in `changelog.d/`, one file per pull
   request, and the tag promotes them.
3. Tag the merge commit `vX.Y.Z` and push the tag. A `v*` tag runs
   `release-apple.yml`: the Apple suites once, then both Release builds side by
   side (the Mac one verifies the App Sandbox, the iPhone one packages the unsigned
   `FerretScan.ipa`), then one job that **publishes** a GitHub release named after
   the tag with `FerretScanMac.zip`, `FerretScan.ipa`, one `checksums.txt` and the
   two READMEs. Its notes are the platform sections (what "unsigned" means, how to
   install) followed by GitHub's generated "What's Changed" list, the shape the
   engine's releases have. `release-android.yml` also fires, so tell the Android
   maintainer before the first tag of a cycle.
4. The same tag runs `changelog-promote.yml`, which renders the `changelog.d/`
   fragments into `## [X.Y.Z] - YYYY-MM-DD` below `[Unreleased]` (this project drops
   the `v` in headings), updates the compare links, and deletes the fragments in one
   commit on `main`. Check that commit before announcing the release; if it is
   missing, run the workflow by hand with the tag.

The release is published, not left as a draft, as a normal release, so it shows on
the repository's front page as the latest, the way the engine's does. This
repository is public, so anyone can download it, and the builds are unsigned: the
release notes say what that means on each platform before anything else. Signing and
notarizing the builds is what removes the extra steps for the person installing
them; the publish step does not change when that happens. The header of
`release-apple.yml` has the decision and its history.

To rehearse a release without publishing anything, start `release-apple.yml` by hand
from the Actions tab: it runs everything up to the assembled release and stops. A
pull request that edits that file gets the same rehearsal automatically.

The release workflow refuses a tag that does not equal `vMARKETING_VERSION`,
and after building it reads the version back out of each app (and the widget) and
fails if it is not the one in `project.yml`. It also fails if the built bundles lost
the privacy manifest, `ios/FerretScan/Shared/PrivacyInfo.xcprivacy`: App Store
Connect rejects an iOS upload that uses UserDefaults, file timestamps or the
monotonic clock without one. The file's header comment maps every declared reason
to the code that needs it; a change that starts using a new required-reason API
category (disk space, active keyboards) must add it there.

## Finding contributions to work on

Looking at the existing issues is a great way to find something to contribute
on. As our projects, by default, use the default issue labels
(enhancement/bug/duplicate/help wanted/invalid/question/wontfix), looking at any
'help wanted' issues is a great place to start.

## Code of Conduct

This project has adopted the
[Amazon Open Source Code of Conduct](https://aws.github.io/code-of-conduct).
For more information see the
[Code of Conduct FAQ](https://aws.github.io/code-of-conduct-faq) or contact
<opensource-codeofconduct@amazon.com> with any additional questions or comments.

## Security issue notifications

If you discover a potential security issue in this project we ask that you
notify AWS/Amazon Security via our
[vulnerability reporting page](https://aws.amazon.com/security/vulnerability-reporting/).
Please do **not** create a public issue.

## Licensing

See the [LICENSE](LICENSE) file for our project's licensing. We will ask you to
confirm the licensing of your contribution.
