### Changed

- **Releases are published, with one workflow behind them.** A `vX.Y.Z` tag now
  publishes its GitHub release instead of leaving a draft. It is published as a
  pre-release: this repository is public and both builds are unsigned test builds, so
  they are not offered as the latest release until they are signed and notarized. The
  notes open with what "unsigned" means on the Mac and on the iPhone, then list the
  merged pull requests. The release holds `FerretScanMac.zip`, `FerretScan.ipa`, one
  `checksums.txt` covering both, and the two READMEs. Behind this, the two Apple
  release workflows became one (`release-apple.yml`), which runs the test suites once
  per tag where they ran twice.
