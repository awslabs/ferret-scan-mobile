### Changed

- **Places on the Mac** (#78, part 3). Settings gains a Places pane listing Downloads,
  Desktop, Documents and iCloud Drive with a status and one button each. Downloads uses
  the App Sandbox's Downloads entitlement (read-only), so Allow makes macOS ask its own
  Files and Folders question once; turning it off in System Settings > Privacy & Security
  > Files and Folders shows as "access lost" with a button to System Settings. Desktop,
  Documents and iCloud Drive have no such entitlement and are allowed through the open
  panel pre-opened on that folder with one Allow click; the grant is kept as before.
  Every allowed place is restored at launch and covered by Scan My Mac (not only the most
  recent folder), and the window shows a Places summary with an attention banner. The
  release lane checks the entitlement and `NSDownloadsFolderUsageDescription` in the
  built app. docs/macos-design.md and the threat model say that Downloads is standing
  read-only access the user approved and can turn off.
