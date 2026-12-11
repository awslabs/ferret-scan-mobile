### Changed

- **Android: the build number counts merged pull requests.** `versionCode` is now set at
  build time from the number of commits on `main` (one per merged PR), so it goes up with
  every change without a file edit, and two open PRs can never claim the same number.
  The version name stays 0.2.0. Release and test builds fetch full git history for it.
