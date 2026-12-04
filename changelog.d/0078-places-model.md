### Changed

- **Remembered folders are now "places" with a status** (first part of #78). Each folder
  grant is stored with the place it stands for (Downloads, iCloud Drive, On My iPhone,
  Desktop, Documents, or another folder) and its name, and the app can tell, for each one,
  whether it is allowed, never set up, has lost access (revoked in Settings) or is missing
  (deleted, moved, iCloud signed out). A folder that stops working is no longer dropped
  silently from Scan My Device: it is kept and named so the next release can show it and
  offer to allow it again. Existing saved folders are migrated once; scans cover the same
  folders as before.
