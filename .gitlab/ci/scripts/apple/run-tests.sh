#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Runs one xcodebuild test suite and fails with the evidence when it does not succeed.
#
# Carried over from the step "Run tests" of the apple-tests job in
# .github/workflows/tests-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs SCHEME, ONLY_TESTING and TEST_DESTINATION.
set -euo pipefail
cd ios
xcodebuild \
  -project FerretScan.xcodeproj \
  -scheme "$SCHEME" \
  -configuration Debug \
  -destination "$TEST_DESTINATION" \
  -derivedDataPath DerivedDataCI \
  -only-testing:"$ONLY_TESTING" \
  -resultBundlePath TestResults.xcresult \
  test 2>&1 | tee xcodebuild-test.log | \
  grep --line-buffered -E "Test Case|Executed [0-9]+ test|TEST (SUCCEEDED|FAILED)|error:|^###" || true
# --line-buffered: grep writing to a pipe block-buffers, so every filtered line
# used to reach the log at the END, all stamped with the same second — which
# made the job log useless for "when did this test stall".
# `tee` through a pipeline hides xcodebuild's status, so read the log
# instead of trusting the exit code of the last command in the pipe.
if ! grep -q "TEST SUCCEEDED" xcodebuild-test.log; then
  echo "ERROR: xcodebuild reported failure for $ONLY_TESTING" >&2
  grep -E " error: |XCTAssert.* failed|Test Case .* failed" xcodebuild-test.log | head -40
  # Diagnostics a test printed on its failure path (e.g. reachPhotoResults
  # dumping the accessibility tree). These are `###`-prefixed and the filter
  # above used to swallow them, so a CI failure arrived with no evidence at
  # all — three runs were spent guessing before this was noticed.
  echo "--- test diagnostics (### lines) ---"
  grep -E "^###" xcodebuild-test.log | head -60 || echo "(none)"
  exit 1
fi
