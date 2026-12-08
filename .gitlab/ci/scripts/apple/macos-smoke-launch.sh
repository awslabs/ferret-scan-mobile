#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Launches the Release app for ten seconds to see that the hardened runtime and the sandbox let it run.
#
# Carried over from the step "Launch the Release app (hardened-runtime smoke test)" of the build-macos job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder).
set -euo pipefail
RUNNER_TEMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
APP="ios/DerivedData/Build/Products/Release/FerretScanMac.app"
LOG="$RUNNER_TEMP/FerretScanMac-launch.log"
"$APP/Contents/MacOS/FerretScanMac" -noTelemetry > "$LOG" 2>&1 &
PID=$!
sleep 10
if kill -0 "$PID" 2>/dev/null; then
  echo "OK: the Release app is still running after 10 s (hardened runtime + sandbox); stopping it."
  kill "$PID"
  wait "$PID" 2>/dev/null || true
  exit 0
fi
STATUS=0
wait "$PID" || STATUS=$?
echo "ERROR [Release app died at launch]: FerretScanMac exited with status $STATUS within 10 s. The hardened runtime or the sandbox refused something the Debug build gets away with; the launch log follows." >&2
cat "$LOG"
exit 1
