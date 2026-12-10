### Fixed

- **A finding row at an accessibility text size (iOS).** The level badge ("High") stayed beside
  a finding's text at every text size. At the largest size, on a phone, it left the text about
  a third of the row: "GPS Location" was drawn as "GPS Lo-catio-n", and in All Findings a
  67-character file name took 20 lines under the value. At the five accessibility text sizes
  the badge is now under the text, which has the row's width. The row's icon stops growing at
  the second of those sizes: at the largest it was wider than its column and touched the value.
  The standard text sizes are as they were.
