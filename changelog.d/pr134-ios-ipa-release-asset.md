### Added

- **The release page carries an iOS build.** A `vX.Y.Z` tag now attaches an unsigned
  `FerretScan.ipa`, its checksum and `README-iOS.txt` to the same draft prerelease as
  the Mac build, next to `FerretScanMac.zip`. The IPA is unsigned, so an iPhone installs
  it only after a tester signs it with their own Apple ID (a free Personal Team, Developer
  Mode on, 7-day signature; a sideloading app automates the weekly re-sign). It is for the
  testing group, not the public; a build anyone can install needs the Apple Developer
  Program, which the pipeline deliberately does not have.
