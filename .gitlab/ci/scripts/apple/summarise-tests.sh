#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Counts passed, failed and skipped tests from the xcodebuild log.
#
# Carried over from the step "Summarise" of the apple-tests job in
# .github/workflows/tests-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs PLATFORM and SUITE.
set -euo pipefail
cd ios
PASSED=$(grep -cE "Test Case .* passed" xcodebuild-test.log || true)
FAILED=$(grep -cE "Test Case .* failed" xcodebuild-test.log || true)
SKIPPED=$(grep -cE "was skipped|skipped \(" xcodebuild-test.log || true)
printf '### %s %s tests\n\n- passed: %s\n- failed: %s\n- skipped: %s\n' \
  "$PLATFORM" "$SUITE" "$PASSED" "$FAILED" "$SKIPPED"
