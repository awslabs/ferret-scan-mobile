#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Waits for the iOS simulator picked by pick-simulator.sh to finish booting.
#
# Carried over from the step "Make sure the simulator is booted" of the apple-tests job in
# .github/workflows/tests-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs SIM_UDID.
xcrun simctl bootstatus "$SIM_UDID" -b
