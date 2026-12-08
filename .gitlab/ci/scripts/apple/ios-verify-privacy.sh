#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Checks that the app and the widget carry a privacy manifest declaring the APIs they use.
#
# Carried over from the step "Verify the privacy manifest shipped" of the build-ios job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder).
set -euo pipefail
APP=$(find ios/DerivedData/Build/Products/Release-iphoneos \
        -maxdepth 1 -name 'FerretScan.app' | head -1)
for MANIFEST in "$APP/PrivacyInfo.xcprivacy" "$APP/PlugIns/FerretScanWidget.appex/PrivacyInfo.xcprivacy"; do
  if [ ! -f "$MANIFEST" ]; then
    echo "ERROR [Privacy manifest missing]: $MANIFEST is not in the built bundle. ios/FerretScan/Shared/PrivacyInfo.xcprivacy must be a bundle resource of the app and the widget." >&2
    exit 1
  fi
  for CATEGORY in UserDefaults FileTimestamp SystemBootTime; do
    if ! /usr/libexec/PlistBuddy -c 'Print :NSPrivacyAccessedAPITypes' "$MANIFEST" | grep -q "NSPrivacyAccessedAPICategory$CATEGORY"; then
      echo "ERROR [Privacy manifest incomplete]: $MANIFEST does not declare NSPrivacyAccessedAPICategory$CATEGORY, which this app uses." >&2
      exit 1
    fi
  done
  echo "$MANIFEST: declares UserDefaults, FileTimestamp, SystemBootTime"
done
echo "OK: the app and the widget ship a privacy manifest."
