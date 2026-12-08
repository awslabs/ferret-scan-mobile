#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Builds the unsigned iPhone Release app.
#
# Carried over from the step "Build (Release)" of the build-ios job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs TELEMETRY_DECK_APP_ID_IOS (may be empty).
set -euo pipefail
# No TELEMETRY_DECK_APP_ID_IOS on the command line on purpose: it arrives via
# Base.xcconfig's #include? of the Local.xcconfig written above, so it does
# NOT appear in "Build settings from command line:" (verified: 0 hits).
#
# ONE leak point remains and it is not avoidable from here: Xcode dumps the
# ENTIRE build environment as `export VAR=value` lines whenever it runs a
# shell script phase, and this project has one ("Inject Engine SHA", which
# writes EngineVersion.swift). That dump includes every build setting, so
# the ID lands in the raw xcodebuild output regardless of how it was
# supplied. Measured: exactly 1 occurrence, on the `export
# TELEMETRY_DECK_APP_ID_IOS=` line of that phase.
#
# Two independent controls cover it:
#   1. Actions masks a registered secret to *** anywhere in the log. This
#      is the primary control and is sufficient on its own.
#   2. The sed below redacts the value before it is ever written, so the
#      raw stream does not contain it even if masking were to miss (it
#      only matches exact strings). pipefail keeps xcodebuild's exit status.
if [ -n "${TELEMETRY_DECK_APP_ID_IOS:-}" ]; then
  REDACT="s|${TELEMETRY_DECK_APP_ID_IOS}|***REDACTED***|g"
else
  REDACT="s|__no_secret_configured__|&|"   # no-op
fi
xcodebuild \
  -project ios/FerretScan.xcodeproj \
  -scheme FerretScan \
  -sdk iphoneos \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath ios/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build 2>&1 | sed -E "$REDACT"
