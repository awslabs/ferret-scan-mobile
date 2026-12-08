#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Builds the ad-hoc signed macOS Release app.
#
# Carried over from the step "Build (Release)" of the build-macos job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs TELEMETRY_DECK_APP_ID_MACOS (may be empty).
set -euo pipefail
# The ID arrives via Base.xcconfig's #include? of the Local.xcconfig
# written above — not on the command line. The "Inject Engine SHA" script
# phase still dumps the build environment (one `export …=` line), so
# redact the value from the raw stream as defense-in-depth behind Actions'
# secret masking. pipefail preserves xcodebuild's exit status.
if [ -n "${TELEMETRY_DECK_APP_ID_MACOS:-}" ]; then
  REDACT="s|${TELEMETRY_DECK_APP_ID_MACOS}|***REDACTED***|g"
else
  REDACT="s|__no_secret_configured__|&|"   # no-op
fi
xcodebuild \
  -project ios/FerretScan.xcodeproj \
  -scheme FerretScanMac \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath ios/DerivedData \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_REQUIRED=NO \
  DEVELOPMENT_TEAM="" \
  build 2>&1 | sed -E "$REDACT"
