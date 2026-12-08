#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Checks the built iPhone app: no file-sharing keys, no stub framework, and the telemetry id is what was asked for.
#
# Carried over from the step "Verify the injection landed" of the build-ios job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs TELEMETRY_DECK_APP_ID_IOS (may be empty).
set -euo pipefail
APP=$(find ios/DerivedData/Build/Products/Release-iphoneos \
        -maxdepth 1 -name 'FerretScan.app' | head -1)
if [ -z "$APP" ]; then echo "ERROR: no built .app found" >&2; exit 1; fi

# Documents-container exposure: the strip step above must have taken. A
# deleted step, a reordering, or a project.yml change that reintroduces the
# keys after it would otherwise ship a browsable container silently.
for KEY in UIFileSharingEnabled LSSupportsOpeningDocumentsInPlace; do
  if /usr/libexec/PlistBuddy -c "Print :$KEY" "$APP/Info.plist" >/dev/null 2>&1; then
    echo "ERROR [Documents container exposed]: The built app carries $KEY. A release must not publish its Documents container to the Files app or host pairing." >&2
    exit 1
  fi
done
echo "OK: the release app does not publish its Documents container."

# The engine is linked statically (project.yml, FerretScan dependencies:
# embed: false). Up to 0.2.0 the bundle also carried an embedded 33 KB stub
# of Mobile.framework with gomobile's placeholder Info.plist
# (CFBundleIdentifier "Mobile", MinimumOSVersion "100.0"), which App Store
# Connect validates and would refuse.
if [ -e "$APP/Frameworks/Mobile.framework" ]; then
  echo "ERROR [Stub framework embedded]: Frameworks/Mobile.framework is in the bundle. The engine is linked statically; the xcframework dependency must stay embed: false." >&2
  exit 1
fi
echo "OK: no embedded Mobile.framework stub."
BAKED=$(/usr/libexec/PlistBuddy -c 'Print :TelemetryDeckAppID' \
          "$APP/Info.plist" 2>/dev/null || echo "")

if [ -z "${TELEMETRY_DECK_APP_ID_IOS:-}" ]; then
  if [ -n "$BAKED" ]; then
    echo "ERROR [Unexpected ID]: No secret was provided, but the built app carries a non-empty TelemetryDeckAppID. Something is injecting an ID outside this workflow." >&2
    exit 1
  fi
  echo "OK: no secret set, and the app is dormant (empty TelemetryDeckAppID)."
  exit 0
fi

if [ -z "$BAKED" ]; then
  echo "ERROR [Injection failed]: A secret was provided but the built app's TelemetryDeckAppID is empty — the xcodebuild override did not take." >&2
  exit 1
fi
if [ "$BAKED" = "00000000-0000-0000-0000-000000000000" ]; then
  echo "ERROR [Placeholder ID]: The built app carries the all-zeros placeholder from Local.xcconfig.example, not a real App ID." >&2
  exit 1
fi
if [ "$BAKED" != "$TELEMETRY_DECK_APP_ID_IOS" ]; then
  echo "ERROR [Mismatch]: The built app's TelemetryDeckAppID does not match the secret." >&2
  exit 1
fi
echo "OK: injection verified (${#BAKED} chars, matches the secret)."
