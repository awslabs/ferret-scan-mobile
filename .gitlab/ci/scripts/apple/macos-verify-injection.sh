#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Checks that the built Mac app's telemetry id is what was asked for.
#
# Carried over from the step "Verify the injection landed" of the build-macos job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs TELEMETRY_DECK_APP_ID_MACOS (may be empty).
set -euo pipefail
APP=$(find ios/DerivedData/Build/Products/Release \
        -maxdepth 1 -name 'FerretScanMac.app' | head -1)
if [ -z "$APP" ]; then echo "ERROR: no built .app found" >&2; exit 1; fi
BAKED=$(/usr/libexec/PlistBuddy -c 'Print :TelemetryDeckAppID' \
          "$APP/Contents/Info.plist" 2>/dev/null || echo "")

if [ -z "${TELEMETRY_DECK_APP_ID_MACOS:-}" ]; then
  if [ -n "$BAKED" ]; then
    echo "ERROR [Unexpected ID]: No secret was provided, but the built app carries a non-empty TelemetryDeckAppID. Something is injecting an ID outside this workflow." >&2
    exit 1
  fi
  echo "OK: no secret set, and the app is dormant (empty TelemetryDeckAppID)."
  exit 0
fi

if [ -z "$BAKED" ]; then
  echo "ERROR [Injection failed]: A secret was provided but the built app's TelemetryDeckAppID is empty — the injection did not take." >&2
  exit 1
fi
if [ "$BAKED" = "00000000-0000-0000-0000-000000000000" ]; then
  echo "ERROR [Placeholder ID]: The built app carries the all-zeros placeholder from Local.xcconfig.example, not a real App ID." >&2
  exit 1
fi
if [ "$BAKED" != "$TELEMETRY_DECK_APP_ID_MACOS" ]; then
  echo "ERROR [Mismatch]: The built app's TelemetryDeckAppID does not match the secret." >&2
  exit 1
fi
echo "OK: injection verified (${#BAKED} chars, matches the secret)."
