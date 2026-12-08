#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Writes the TelemetryDeck App ID into a local xcconfig, or leaves the build dormant.
#
# Carried over from the step "Configure telemetry" of the build-macos job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs TELEMETRY_DECK_APP_ID_MACOS (may be empty).
set -euo pipefail
if [ -z "${TELEMETRY_DECK_APP_ID_MACOS:-}" ]; then
  echo "WARNING [Telemetry dormant]: TELEMETRY_DECK_APP_ID_MACOS is not set, so this build ships with telemetry disabled. Set the repository secret to enable it."
  exit 0
fi
printf 'TELEMETRY_DECK_APP_ID_MACOS = %s\n' "$TELEMETRY_DECK_APP_ID_MACOS" \
  > ios/Config/Local.xcconfig
echo "Wrote ios/Config/Local.xcconfig (${#TELEMETRY_DECK_APP_ID_MACOS} chars) — telemetry active in this build."
