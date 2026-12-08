#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Reports the toolchain and fails clearly when the macOS SDK is too old.
#
# Carried over from the step "Report the toolchain, and fail clearly if the SDK is too old" of the apple-tests job in
# .github/workflows/tests-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder).
set -euo pipefail
xcodebuild -version
SDK=$(xcrun --sdk macosx --show-sdk-version)
echo "macOS SDK: $SDK"
MAJOR=${SDK%%.*}
if [ "$MAJOR" -lt 26 ]; then
  echo "ERROR: macOS SDK $SDK is too old — FoundationModels needs the 26 SDK. Pin a newer Xcode on the runner." >&2
  exit 1
fi
