#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Writes the TelemetryDeck App ID into a local xcconfig, or leaves the build dormant.
#
# Carried over from the step "Configure telemetry" of the build-ios job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs TELEMETRY_DECK_APP_ID_IOS (may be empty).
set -euo pipefail
if [ -z "${TELEMETRY_DECK_APP_ID_IOS:-}" ]; then
  echo "WARNING [Telemetry dormant]: TELEMETRY_DECK_APP_ID_IOS is not set, so this build ships with telemetry disabled. Set the repository secret to enable it."
  exit 0
fi
# printf, not echo, and quoted — no interpretation of the value.
printf 'TELEMETRY_DECK_APP_ID_IOS = %s\n' "$TELEMETRY_DECK_APP_ID_IOS" \
  > ios/Config/Local.xcconfig
# Length only. Never the value.
echo "Wrote ios/Config/Local.xcconfig (${#TELEMETRY_DECK_APP_ID_IOS} chars) — telemetry active in this build."
