### Changed

- **The places list has a row only for a place that adds something to a scan (iOS).** With
  iCloud Drive and On My iPhone both allowed, Settings still listed Downloads as "Not set up"
  with an Allow button, although that folder is inside one of the two and was already being
  scanned. It also listed "Ferret Scan's folder" as Allowed, a folder that a released build
  does not show in the Files app and that its user can put no file in. That phone now lists
  four rows where it listed six (Photos, iCloud Drive, On My iPhone, Another folder…) and reads
  "Scanning 3 places" where it read 4; the files scanned are the same. Downloads has its row
  again whenever a scan would not reach it: when one of the two is not allowed as a whole, or
  Include subfolders is off. Allow everything asks for iCloud Drive and On My iPhone before
  Downloads, and no longer asks for Downloads once they hold it. The line under the list about
  the Files screen shows only while a folder row offers Allow. With nothing allowed, Scan My
  Device opens the places screen instead of starting a scan of the app's own folder. The Mac's
  list does not change.
