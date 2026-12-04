### Fixed

- **Overlapping folders are scanned once.** Choosing the same folder twice, or a folder
  and one of its own subfolders (On My iPhone and On My iPhone > Downloads), listed the
  shared files twice and reported every finding in them twice. Each file is now listed
  once and the counts match. The places list says when one place is already covered by
  another ("Inside On My iPhone, which is already allowed. Its files are scanned once."),
  and says it the moment the pick lands, with "Don't keep it" to take the pick back in
  one tap (iOS completes the grant when you tap Open in its Files screen; an app cannot
  decline it there, so right after is the earliest catch). Every allowed folder row now
  shows a visible Remove button — removal existed only behind swipe or long-press, and
  nothing on screen said so.
