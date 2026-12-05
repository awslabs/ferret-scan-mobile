### Changed

- **Releases are published, with one workflow behind them.** A `vX.Y.Z` tag now
  publishes its GitHub release instead of leaving a draft, so the repository's front
  page shows the latest release the way the ferret-scan engine's does. The notes open
  with what "unsigned" means on the Mac and on the iPhone, then list the merged pull
  requests. The release holds `FerretScanMac.zip`, `FerretScan.ipa`, one
  `checksums.txt` covering both, and the two READMEs. Both are still unsigned test
  builds for people with access to this repository: before it is made public they
  have to be signed and notarized, or the releases published as pre-releases again.
  Behind this, the two Apple release workflows became one (`release-apple.yml`),
  which runs the test suites once per tag where they ran twice.
