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
4. Commit to your fork using clear commit messages
   (this repo follows [Conventional Commits](https://www.conventionalcommits.org/),
   e.g. `feat(ios): …`, `fix(android): …`, `refactor(ios): …`).
5. Send us a pull request, answering any default questions in the pull request
   interface.
6. Pay attention to any automated CI failures reported in the pull request, and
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

### Cutting a release (iOS and macOS)

iOS and macOS share one version line: `MARKETING_VERSION` in `ios/project.yml`
(pre-1.0 [SemVer](https://semver.org): new features bump the middle number, fixes
the last) and `CURRENT_PROJECT_VERSION`, the build number, which goes up by one
per release. Android keeps its own `versionName`/`versionCode` on purpose (SPEC §5).
Nothing is signed with a certificate or notarized; every release build is untrusted.

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `ios/project.yml`.
2. In `CHANGELOG.md`, rename `## [Unreleased]` to `## [X.Y.Z] - YYYY-MM-DD`, add an
   empty `## [Unreleased]` above it, and add the two link references at the bottom.
3. Open a PR with both, get it reviewed and merged.
4. Tag the merge commit `vX.Y.Z` and push the tag. A `v*` tag runs all three release
   workflows: `release-macos.yml` builds, verifies the App Sandbox, and attaches
   `FerretScanMac.zip` plus checksums to a **draft, prerelease** GitHub release named
   after the tag, which a human then decides to publish or not; `release-ios.yml`
   uploads the unsigned `.app` as a run artifact; `release-android.yml` also fires,
   so tell the Android maintainer before the first tag of a cycle.

Both Apple release workflows refuse a tag that does not equal `vMARKETING_VERSION`,
and after building they read the version back out of the app (and the widget) and
fail if it is not the one in `project.yml`. They also fail if the built bundles lost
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
