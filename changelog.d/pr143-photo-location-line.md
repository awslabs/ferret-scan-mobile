### Added

- **Home says which photos store where they were taken** (iOS). After a device scan, a line
  under Review reads "143 of 200 photos store where they were taken. Tap to see which." and
  opens the list of those photos. Every photo the scan could open is asked, with text or
  without, HEIC included: until now the photo pass read only the text in a picture, so a
  camera roll of geotagged photos reported no location at all. The app reads each photo's
  position and the engine's `METADATA` check decides whether it is a location, so the
  detector switch and the report level apply. A count and a list only: no finding is added
  to the totals or to Insights, and no coordinate is kept or shown. The question iOS asks
  before the app reads Photos now mentions the location check.
