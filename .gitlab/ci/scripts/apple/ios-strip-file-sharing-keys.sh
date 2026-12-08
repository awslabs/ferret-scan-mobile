#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Removes the file-sharing keys from the iPhone Info.plist so a release does not publish its Documents folder.
#
# Carried over from the step "Strip the file-sharing keys from the release Info.plist" of the build-ios job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder).
set -euo pipefail
PLIST=ios/FerretScan/Info.plist
for KEY in UIFileSharingEnabled LSSupportsOpeningDocumentsInPlace; do
  if /usr/libexec/PlistBuddy -c "Print :$KEY" "$PLIST" >/dev/null 2>&1; then
    /usr/libexec/PlistBuddy -c "Delete :$KEY" "$PLIST"
    echo "removed $KEY"
  else
    echo "$KEY already absent"
  fi
done
