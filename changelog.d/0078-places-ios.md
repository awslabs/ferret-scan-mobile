### Added

- **Places on iOS: allow each common folder with one tap, keep the access, and be asked
  again only when it is lost** (#78, part 2). The first launch asks "Where should Ferret
  Scan look?" and lists Photos, Downloads, iCloud Drive and On My iPhone, each with a
  status and one button: Allow opens the Files screen on that folder (iOS lets an app see
  a folder only after you confirm it once), Allow again re-asks for a folder whose access
  was revoked or that went missing, Open Settings fixes refused Photos, and Allow
  everything walks through them in turn. Home shows a Places card ("Scanning N places")
  with amber banners when a place needs attention, Settings gains "Places Ferret Scan can
  scan", and "Remember folders" is now "Keep access between launches". A device scan skips
  a place that needs attention and reads as partial, never as clean.
