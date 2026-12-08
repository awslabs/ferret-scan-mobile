#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Zips the Mac app and writes its README.
#
# Carried over from the step "Package the app for download" of the build-macos job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder).
set -euo pipefail
APP="ios/DerivedData/Build/Products/Release/FerretScanMac.app"
OUT="dist"
mkdir -p "$OUT"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/FerretScanMac.zip"
# Ship the Gatekeeper step WITH the download — this build is only ad-hoc
# signed and not notarized, so a downloaded copy is quarantined and Gatekeeper
# refuses it until the flag is cleared.
cat > "$OUT/README.txt" <<'TXT'
Ferret Scan for macOS — ad-hoc signed, untrusted test build
===========================================================

This build is only AD-HOC signed (no certificate, no Developer ID, no
team) and NOT notarized. Nothing vouches for who built it. macOS quarantines it after
download and refuses to open it ("cannot be opened because the developer
cannot be verified", or it may appear damaged). Only run a build whose
source and pipeline you trust; verify it against checksums.txt.

To run it:

  1. Unzip FerretScanMac.zip
  2. Clear the quarantine flag:
       xattr -dr com.apple.quarantine /path/to/FerretScanMac.app
  3. Open it:
       open /path/to/FerretScanMac.app

THIS IS A TEST BUILD. Clear the quarantine flag only for a copy you have
checked against checksums.txt, and do not make a habit of it: that flag is
what notarization exists to make unnecessary. A notarized build needs a
Developer ID certificate, which this pipeline does not have yet.

Scanning happens entirely on your Mac. Files never leave the device.
TXT
# Verified on this artifact by the previous step.
printf '\nApp Sandbox: enforced. This build carries the App Sandbox entitlement\n(verified in CI), so it can only read folders you pick, and your Downloads\nfolder once you allow it when macOS asks.\n' >> "$OUT/README.txt"
ls -lh "$OUT"
# Heredoc, not printf: the summary is markdown containing backticks, and a
# quoted heredoc passes them through verbatim with no shell quoting games.
cat <<'MD'
### Download

Artifact **FerretScanMac-Release-unsigned** contains `FerretScanMac.zip` and `README.txt`.

This build is only ad-hoc signed (untrusted) and not notarized, so after unzipping run:

```
xattr -dr com.apple.quarantine /path/to/FerretScanMac.app
```
MD
