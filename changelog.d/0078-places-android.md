### Added

- **Places on Android: allow each place with one tap, keep the access, and be asked again
  only when it is lost** (#78, Android). The first launch asks "Where should Ferret Scan
  look?" and lists Photos, Downloads, Documents, Camera and Pictures, each with a status and
  one button: Allow opens the folder picker at that folder, Downloads (which Android lets an
  app read only with All-files access) opens that system page, and Photos asks for the
  photo permission (or opens the app's permission page once Android stops asking). Add
  another folder and Allow everything sit below the list, which Home and Settings ("Places
  Ferret Scan can scan") also show. A folder that was deleted or whose access was lost, and
  All-files access turned off in Android settings, show as an amber banner on Home with
  Allow again or Open settings; Scan My Device skips such a place, the card stops claiming
  it, and the result reads "1 place was skipped — results are partial" instead of "no
  sensitive data found". A folder inside another allowed place says its files are scanned
  once. "Remember folders" is now "Keep access between launches".
