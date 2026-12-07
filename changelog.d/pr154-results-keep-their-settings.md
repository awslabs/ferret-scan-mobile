### Fixed

- **The "Scanned with" line describes the scan on screen** (iOS, macOS). It was written from
  the settings as they are now. Results scanned at "High risk only" lost the line when Report
  was set to "Everything", and read as a full scan. Results now keep what they were scanned
  with, and the line under the verdict, on the Scan tab and on the dashboard, is written
  from that.
- **The Scan tab leaves a device scan's results alone, as Home does** (iOS). Closing Settings
  there, Rescan and pull-to-refresh each scanned the files again without the photos. After a
  changed setting that left one result at two report levels, and listing the folders again
  dropped the photos from the list while their findings stayed in the totals. For a device
  scan's results the tab now names the setting that changed, and its button reads "Scan
  again" and runs the device scan on Home, files and photos together.
- **A device scan uses the settings it started with** (iOS). A setting changed while the files
  were being scanned reached the photos and not the files.
