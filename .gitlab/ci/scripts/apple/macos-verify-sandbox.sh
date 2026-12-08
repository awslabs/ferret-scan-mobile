#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Checks the Mac app's signature, App Sandbox, Downloads entitlement, hardened runtime and frameworks.
#
# Carried over from the step "Verify signature and App Sandbox" of the build-macos job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). It writes sandbox.env, which the job publishes as a dotenv report for the assemble job.
set -euo pipefail
RUNNER_TEMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
APP="ios/DerivedData/Build/Products/Release/FerretScanMac.app"
codesign -dv "$APP" 2>&1
codesign --verify --deep --strict --verbose=2 "$APP"
ENT="$RUNNER_TEMP/FerretScanMac.entitlements.plist"
codesign -d --entitlements - --xml "$APP" > "$ENT"
check() {
  local got
  got=$(/usr/libexec/PlistBuddy -c "Print :$1" "$ENT" 2>/dev/null || echo missing)
  echo "$1 = $got"
  if [ "$got" != "true" ]; then
    echo "ERROR [Entitlement missing]: $1 is '$got' in the built FerretScanMac.app. The release must run sandboxed." >&2
    return 1
  fi
}
check com.apple.security.app-sandbox
check com.apple.security.files.user-selected.read-write
# Places (issue #78): Downloads is the one folder the App Sandbox lets the app
# ask macOS for, read-only. Without this entitlement the Downloads row's Allow
# reads nothing and macOS never asks; without the usage description below,
# macOS's Files and Folders question would have no words of the app's own.
# Both are read from the BUILT app, like the other checks here.
check com.apple.security.files.downloads.read-only
DOWNLOADS_USAGE=$(/usr/libexec/PlistBuddy -c 'Print :NSDownloadsFolderUsageDescription' \
                    "$APP/Contents/Info.plist" 2>/dev/null || echo "")
if [ -z "$DOWNLOADS_USAGE" ]; then
  echo "ERROR [Usage description missing]: The built FerretScanMac.app has no NSDownloadsFolderUsageDescription, so macOS's Downloads question would carry no explanation. Set it under the FerretScanMac target's info.properties in ios/project.yml." >&2
  exit 1
fi
echo "NSDownloadsFolderUsageDescription = $DOWNLOADS_USAGE"
# The two things notarization will refuse, checked now while the signature
# is still ad-hoc so the Developer ID lane inherits a build that passes:
# the hardened runtime must be on (the "runtime" code-signing flag), and
# get-task-allow must be absent (project.yml sets ENABLE_HARDENED_RUNTIME
# and CODE_SIGN_INJECT_BASE_ENTITLEMENTS for Release).
# codesign prints the flags mid-line: "CodeDirectory v=... flags=0x10002(adhoc,runtime) ..."
if ! codesign -dv "$APP" 2>&1 | grep -E 'flags=0x[0-9a-f]+\([^)]*runtime[^)]*\)' >/dev/null; then
  echo "ERROR [Hardened runtime off]: codesign reports no 'runtime' flag on the built FerretScanMac.app. Notarization requires it; ENABLE_HARDENED_RUNTIME must stay YES for Release." >&2
  exit 1
fi
if /usr/libexec/PlistBuddy -c 'Print :com.apple.security.get-task-allow' "$ENT" >/dev/null 2>&1; then
  echo "ERROR [get-task-allow present]: The Release app carries com.apple.security.get-task-allow, which notarization refuses. CODE_SIGN_INJECT_BASE_ENTITLEMENTS must stay NO for Release." >&2
  exit 1
fi
echo "hardened runtime: on; get-task-allow: absent"
# The engine is statically linked (project.yml, FerretScanMac dependencies):
# nothing may be embedded, and an embedded gomobile stub would fail App
# Store validation on its placeholder Info.plist.
if [ -e "$APP/Contents/Frameworks/Mobile.framework" ]; then
  echo "ERROR [Stub framework embedded]: Contents/Frameworks/Mobile.framework is in the bundle. The engine is linked statically; the xcframework dependency must stay embed: false." >&2
  exit 1
fi
if [ -d "$APP/Contents/Frameworks" ]; then
  # The one line that differs from GitHub's step: it lists the folder with a glob, not with
  # `ls`, which shellcheck reports (SC2012). The output is the same.
  EMBEDDED=""
  for FILE in "$APP/Contents/Frameworks"/*; do
    if [ -e "$FILE" ]; then EMBEDDED="$EMBEDDED${FILE##*/} "; fi
  done
  echo "embedded frameworks: $EMBEDDED"
else
  echo "embedded frameworks: none"
fi
echo "SANDBOX=yes" > sandbox.env
{
  echo "### Signature and sandbox"
  echo
  echo "Signing: ad-hoc only (no certificate, no team, not notarized). Untrusted."
  echo "App Sandbox entitlement in the built app: **yes** (verified)"
  echo "Downloads entitlement (files.downloads.read-only): **yes** (verified)"
  echo "NSDownloadsFolderUsageDescription in Info.plist: **present** (verified)"
  echo "Hardened runtime: **on**; get-task-allow: **absent** (verified; what notarization will check)"
}
