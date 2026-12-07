### Added

- **A photo with findings shows its photo in the results** (iOS, macOS). After a device scan
  a photo with findings was a row named "Photo 9 · date" and nothing else, and a photo in
  the library has no name, so there was no telling which photo the findings were in. Its
  findings screen now starts with the photo itself, once a value is revealed: it is a
  picture of the sensitive text, so it follows the values (hidden until Reveal, hidden
  again on hide, on leaving the screen and when the app leaves the foreground), as on the
  Scan Photos sheet. Until then a placeholder says how to see it. The picture is the one the
  scan already holds in memory, so nothing new is stored. Two photos that hold the same
  text share a row, and both are shown.
