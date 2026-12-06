### Fixed

- **Home counts every photo a device scan looked at** (iOS). The line under Review read
  "12 of 200 photos read", which counted only the photos that held text, so a library of 12
  screenshots and 188 ordinary pictures looked as if 188 photos could not be read. It now
  reads "200 photos checked · 12 had text · 188 had no text". A library with no text in it at
  all was also told "None of your 200 photos could be read. Photos stored only in iCloud are
  not downloaded", about photos that had been read; that caveat now appears only for photos
  that could not be opened, and a scan stopped part-way is no longer blamed on iCloud.
