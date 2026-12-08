#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Checks that the Mac app carries a privacy manifest.
#
# Carried over from the step "Verify the privacy manifest shipped" of the build-macos job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder).
set -euo pipefail
MANIFEST="ios/DerivedData/Build/Products/Release/FerretScanMac.app/Contents/Resources/PrivacyInfo.xcprivacy"
if [ ! -f "$MANIFEST" ]; then
  echo "ERROR [Privacy manifest missing]: $MANIFEST is not in the built bundle. ios/FerretScan/Shared/PrivacyInfo.xcprivacy must be a bundle resource of the Mac app." >&2
  exit 1
fi
/usr/libexec/PlistBuddy -c 'Print :NSPrivacyTracking' "$MANIFEST" | grep -qx false
echo "OK: the app ships a privacy manifest (NSPrivacyTracking false)."
