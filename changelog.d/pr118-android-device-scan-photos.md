### Changed

- **Android: "Scan My Device" includes your photos — one permission and there is
  nothing else to set up.** The device scan now OCRs the newest photos (Settings →
  Photos to scan, 200 by default) after any folders, the way the iOS device scan does,
  and merges them into the same results: photo rows sit beside files, reveal from their
  cached OCR text, and record into the same Insights session under the Photos location.
  On a fresh install, the card's "Choose what to scan" asks for photo access first and
  scans as soon as it is granted; declining falls through to the folder picker. A
  "Select photos" grant is named as "Selected photos", unread photos go on the
  partial-results warning, and the OCR text is dropped when the app is backgrounded.
