#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Writes checksums.txt and the release notes from the two builds' files.
#
# Carried over from the step "Write the checksums and the notes" of the assemble job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs SANDBOX.
set -euo pipefail
cd dist
for FILE in FerretScanMac.zip README.txt FerretScan.ipa README-iOS.txt; do
  if [ ! -s "$FILE" ]; then
    echo "ERROR [Release file missing]: $FILE did not arrive from the build jobs." >&2
    exit 1
  fi
done
# One checksum file for both downloads, like ferret-scan ships, so a tester
# can verify what they fetched. Read back straight away, so a file that
# changed between the two commands cannot ship with a stale sum.
shasum -a 256 FerretScanMac.zip FerretScan.ipa > checksums.txt
cat checksums.txt
shasum -a 256 -c checksums.txt

# Verified on the artifact by the Mac build job (it fails without it).
if [ "$SANDBOX" != "yes" ]; then
  echo "ERROR: the Mac build job did not verify the App Sandbox" >&2; exit 1
fi

# The release notes. On GitHub the publish step appended GitHub's generated "What's
# Changed" list below them; GitLab has no such list, so the notes link the changelog.
# Only the project address is expanded.
{
  printf 'Ferret Scan for the Mac and the iPhone. Both are unsigned test builds, so read the section for your platform before installing. What changed is written up in the [changelog](%s/-/blob/%s/CHANGELOG.md).\n\n' "$CI_PROJECT_URL" "${CI_DEFAULT_BRANCH:-main}"
  cat <<'TXT'
## macOS — ad-hoc signed, untrusted test build

`FerretScanMac.zip` is an **ad-hoc signed, un-notarized** test build: no
certificate, no Developer ID, nothing that vouches for who built it. macOS
quarantines a downloaded copy and refuses to open it until the flag is
cleared:

```
unzip FerretScanMac.zip
xattr -dr com.apple.quarantine FerretScanMac.app
open FerretScanMac.app
```

Verify the download against `checksums.txt` before running it, and clear
the flag only for a copy you have verified.

A build anyone can open without this step needs a Developer ID certificate
and notarization, which the pipeline does not have yet.

Scanning happens entirely on the user's Mac. Files never leave the device.

**App Sandbox:** enforced (verified in CI).

## iOS — unsigned IPA for sideloading

`FerretScan.ipa` is **unsigned** (no certificate, no provisioning profile), so
an iPhone refuses it as downloaded. To run it on your own device, sign it with
your own Apple ID and install it from a Mac; a sideloading app such as AltStore
does that and renews the free 7-day signature every week (Apple allows 3 such
apps per device). Developer Mode must be on. Verify the download against
`checksums.txt` first.

A build anyone can install needs the Apple Developer Program (TestFlight or
ad-hoc signing), which the pipeline does not have yet.

Scanning happens entirely on the phone. Files never leave the device.
TXT
} > ../notes.md
echo "--- notes.md"
cat ../notes.md
