#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Checks the Mac app's icon, category and copyright line.
#
# Carried over from the step "Verify the icon and bundle metadata reached the app" of the build-macos job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder).
set -euo pipefail
APP="ios/DerivedData/Build/Products/Release/FerretScanMac.app"
PLIST="$APP/Contents/Info.plist"
ICON=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$PLIST" 2>/dev/null || echo "")
if [ -z "$ICON" ]; then
  echo "ERROR [No app icon]: The built app's Info.plist has no CFBundleIconFile, so actool compiled no Mac icon. ios/FerretScan/Assets.xcassets/AppIcon.appiconset must keep its mac idiom entries." >&2
  exit 1
fi
if [ ! -f "$APP/Contents/Resources/$ICON.icns" ] && [ ! -f "$APP/Contents/Resources/$ICON" ]; then
  echo "ERROR [No app icon]: Info.plist names icon '$ICON' but Contents/Resources has no such file." >&2
  exit 1
fi
# The one line that differs from GitHub's step: it lists the .icns files with a glob, not
# with `ls | grep`, which shellcheck reports (SC2010). The output is the same.
ICNS=""
for FILE in "$APP/Contents/Resources"/*.icns; do
  if [ -e "$FILE" ]; then ICNS="$ICNS${FILE##*/} "; fi
done
echo "icon: $ICON ($ICNS)"
for KEY in LSApplicationCategoryType NSHumanReadableCopyright; do
  VALUE=$(/usr/libexec/PlistBuddy -c "Print :$KEY" "$PLIST" 2>/dev/null || echo "")
  if [ -z "$VALUE" ]; then
    echo "ERROR [Info.plist key missing]: The built app has no $KEY. Set it under the FerretScanMac target's info.properties in ios/project.yml." >&2
    exit 1
  fi
  echo "$KEY = $VALUE"
done
echo "OK: the app has an icon, a category and a copyright line."
