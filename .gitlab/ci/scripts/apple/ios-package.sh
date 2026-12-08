#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Packages the built app as an unsigned IPA with its README, and checks the IPA's layout.
#
# Carried over from the step "Package the app as an unsigned IPA" of the build-ios job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder).
set -euo pipefail
APP=$(find ios/DerivedData/Build/Products/Release-iphoneos \
        -maxdepth 1 -name 'FerretScan.app' | head -1)
if [ -z "$APP" ]; then echo "ERROR: no built .app found" >&2; exit 1; fi
STAGE=$(mktemp -d)
mkdir -p "$STAGE/Payload" dist
ditto "$APP" "$STAGE/Payload/FerretScan.app"
ditto -c -k --keepParent "$STAGE/Payload" dist/FerretScan.ipa

ENTRIES=$(unzip -Z1 dist/FerretScan.ipa)
if ! grep -qx 'Payload/FerretScan.app/Info.plist' <<<"$ENTRIES"; then
  echo "ERROR [Bad IPA layout]: FerretScan.ipa does not have Payload/FerretScan.app/Info.plist at its root, so no installer will accept it." >&2
  exit 1
fi
if grep -q '^__MACOSX/' <<<"$ENTRIES"; then
  echo "ERROR [Bad IPA layout]: FerretScan.ipa carries a __MACOSX/ tree." >&2
  exit 1
fi
if grep -q 'embedded\.mobileprovision$' <<<"$ENTRIES"; then
  echo "ERROR [Unexpected signing]: FerretScan.ipa carries a provisioning profile, but this lane builds unsigned and its README says so. Update both together." >&2
  exit 1
fi
echo "OK: Payload/FerretScan.app at the archive root, no __MACOSX/, no provisioning profile ($(wc -l <<<"$ENTRIES" | tr -d ' ') entries)."

# Ship the install facts WITH the download: an unsigned IPA does nothing
# when tapped, and the reason is not obvious to a tester.
cat > dist/README-iOS.txt <<'TXT'
Ferret Scan for iOS — unsigned test build
=========================================

FerretScan.ipa is UNSIGNED: no certificate, no provisioning profile, no
team. An iPhone will not install it as it is. iOS runs only apps signed
with an Apple-issued certificate and a profile that names the device, and
there is no "open anyway" override like the one macOS has.

To run it on your own iPhone, sign it with your own Apple ID (a free
Personal Team is enough) and install it from a Mac. A sideloading app such
as AltStore does both and re-signs the app every week, because a free
profile expires after 7 days; Apple allows 3 such apps per device. Turn on
Developer Mode on the phone (Settings > Privacy & Security) first, or the
app will not launch.

Verify the download against checksums.txt before installing it.

THIS IS A TEST BUILD. It runs only on a phone you sign it for yourself. A
build anyone can install needs the Apple Developer Program (TestFlight or
ad-hoc signing), which this pipeline does not have yet.

Scanning happens entirely on the phone. Files never leave the device.
TXT
ls -lh dist
cat <<'MD'
### Download

Artifact **FerretScan-Release-unsigned** contains `FerretScan.ipa` (unsigned) and `README-iOS.txt`.

An iPhone refuses an unsigned IPA as it is: sign it with your own Apple ID and install it from a Mac (a sideloading app does both), with Developer Mode on. Details in `README-iOS.txt`.
MD
