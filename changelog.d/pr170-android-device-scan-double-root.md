### Fixed

- **Android: a device scan no longer reads a folder twice.** A remembered folder that is
  also one of Deep scan's own folders (for example Pictures, with All-files access on) was
  scanned once as each, doubling its findings in the Latest scan card, the widget and
  Insights. Two grants on the same folder are now read once, too.
