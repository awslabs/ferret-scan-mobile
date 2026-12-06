### Fixed

- **Closing Settings no longer scans everything again** (iOS). Going from Settings back to
  Home listed and scanned every folder again each time, whether or not a setting had
  changed, with no progress row and no Stop: the "N clean" count under Review climbed by
  itself. Now a look at Settings changes nothing. A scan is refreshed only when a setting
  that changes its answer was changed: subfolders, hidden files, the detectors or the
  report level. The Scan tab's Settings follows the same rule.
- **A device scan is no longer refreshed in part** (iOS). The refresh after Settings read
  the folders and not the photos, so after a change of report level the files followed the
  new level and the photos kept the old one, and the photo rows left the results list while
  their findings stayed in the totals. Home now leaves a device scan's results as they are
  and says "Settings changed after this scan. Scan again to apply them." above Scan again,
  for as long as the settings differ from the ones the scan ran with (how many photos are
  checked included). Closing Settings while a device scan is running no longer starts a
  second scan beside it.
