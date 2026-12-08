#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Turns on developer mode so the macOS UI tests can drive the app. Needs sudo without a
# password, unless developer mode is already on.
#
# Carried over from the step "Enable developer mode (macOS UI suite)" of the apple-tests job in
# .github/workflows/tests-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder), and one addition: it asks for the status first.
# GitHub's image has passwordless sudo and the mode off. A Mac registered as a runner by
# hand is usually the other way round, and sudo would stop the job there for nothing.
set -euo pipefail
STATUS="$(DevToolsSecurity -status 2>&1 || true)"
case "$STATUS" in
  *enabled*) echo "$STATUS"; exit 0 ;;
esac
sudo DevToolsSecurity -enable
DevToolsSecurity -status
