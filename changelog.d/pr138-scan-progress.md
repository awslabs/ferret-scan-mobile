### Added

- **A folder scan shows how far along it is** (iOS, macOS). Scan My Device over a large
  iCloud Drive showed "Scanning iCloud Drive…" beside a spinner for the whole scan, and on
  a real iPhone it looked as if the scan had stopped: a file that is not on the device is
  downloaded before it is read, so the scan can run for minutes. It now shows both steps.
  While the folders are listed: "Finding documents in iCloud Drive…" with a count that goes
  up ("1240 files seen so far · 1180 to scan"); the total is not known until the listing
  ends, so this step has no percentage. While the files are scanned: a bar with
  "37 of 1180 files · 3%", rounded down so 100% means finished. The Scan tab and the Mac
  show the same counts in their listing spinner and scan bar. The counts are the engine's
  own: the Go facade gains `FindDocumentsWithProgress`, which reports running counts
  through a listener. `FindDocuments` is unchanged, so Android behaves as before until it
  adopts the new call.
