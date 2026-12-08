#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Checks that the app and the widget carry the version and build from ios/project.yml.
#
# Carried over from the step "Verify the version reached the app" of the build-ios job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder).
set -euo pipefail
APP=$(find ios/DerivedData/Build/Products/Release-iphoneos \
        -maxdepth 1 -name 'FerretScan.app' | head -1)
WANT_V=$(awk -F'"' '/^[[:space:]]*MARKETING_VERSION:/ {print $2; exit}' ios/project.yml)
WANT_B=$(awk -F'"' '/^[[:space:]]*CURRENT_PROJECT_VERSION:/ {print $2; exit}' ios/project.yml)
for PLIST in "$APP/Info.plist" "$APP/PlugIns/FerretScanWidget.appex/Info.plist"; do
  GOT_V=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")
  GOT_B=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")
  echo "$PLIST: $GOT_V ($GOT_B)"
  if [ "$GOT_V" != "$WANT_V" ] || [ "$GOT_B" != "$WANT_B" ]; then
    echo "ERROR [Version not injected]: $PLIST carries $GOT_V ($GOT_B) but ios/project.yml says $WANT_V ($WANT_B). The CFBundleShortVersionString/CFBundleVersion properties in project.yml must reference the build settings." >&2
    exit 1
  fi
done
echo "OK: app and widget report $WANT_V ($WANT_B)."
