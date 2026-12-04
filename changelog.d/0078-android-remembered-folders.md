### Changed

- **Android: "Remember folders" keeps every folder you pick, is on by default, and Scan My
  Device covers them all** (#78, Android). It used to remember one folder and was off by
  default, so a device scan without All-files access had nothing to read but photos.
  Settings lists each remembered folder with a remove control that releases its grant, and
  "Add a folder" adds one without leaving Settings. An install where the user turned the
  setting off stays off, and the one folder an older version remembered is carried over.
  Remembered folders are also scanned alongside Deep scan's Downloads, Camera and Pictures
  instead of being dropped; one already inside those, or inside another remembered folder,
  is not read twice. Two folders holding files of the same name no longer share a scratch
  path, and a folder records the same Insights history whether it was scanned alone or as
  part of a device scan. Dashboard Reset now clears the results without forgetting the
  remembered folders.
