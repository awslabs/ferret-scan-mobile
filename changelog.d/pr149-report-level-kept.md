### Fixed

- **The Report setting no longer changes by itself** (iOS, macOS). A new install starts at
  "High risk only". After its first finished scan, the next launch moved Report to
  "Everything" without being asked: scans then reported medium and low-confidence matches
  too, and the "Scanned with high-risk findings only" line went away. The app worked the
  level out again on every launch until the Report picker was used, and a finished scan
  changed the answer. The level is now stored the first time it is worked out, and it
  changes only when you change it. If Report already moved to "Everything" on your device
  it stays there, because the app cannot tell that from a choice: set it back in Settings,
  under Scan Options.
