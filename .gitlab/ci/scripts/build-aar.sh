#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Builds the engine AAR with gomobile (the last step of the GitHub composite action
# .github/actions/setup-android-build).
#
#   build-aar.sh android/arm64     unit tests: one ABI is all a compile needs
#   build-aar.sh android           an APK that has to run on hardware: all ABIs
#
# Needs Go on PATH and ANDROID_HOME / ANDROID_NDK_HOME set (setup-android.sh).
set -euo pipefail

GOMOBILE_TARGET="${1:-android/arm64}"

mk() { sed -nE "s/^$1[[:space:]]*:=[[:space:]]*(.+)\$/\\1/p" Makefile.android | head -n1; }
JAVA_PKG="$(mk JAVA_PKG)"
ANDROID_API="$(mk ANDROID_API)"
if [ -z "$JAVA_PKG" ] || [ -z "$ANDROID_API" ]; then
  echo "ERROR: could not read JAVA_PKG / ANDROID_API from Makefile.android" >&2
  exit 1
fi
export JAVA_PKG ANDROID_API GOMOBILE_TARGET
echo "==> JAVA_PKG=$JAVA_PKG ANDROID_API=$ANDROID_API GOMOBILE_TARGET=$GOMOBILE_TARGET"
go mod verify
./scripts/bind.sh android
ls -l android/libs/mobile.aar
