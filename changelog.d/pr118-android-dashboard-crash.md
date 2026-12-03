### Fixed

- **Android: the Dashboard no longer crashes when File Health comes on screen.** The app
  compiled against Compose 1.7.3 (BOM 2024.09.03) but ran on 1.9.0: TelemetryDeck's
  kotlin-sdk 7.1.0 pulls lifecycle 2.10, which raises Compose on the runtime classpath
  only, and 1.9 dropped the `FlowRow` overload the app was compiled to call
  (`NoSuchMethodError`). The BOM is now 2025.08.00, the line the runtime already used, and
  a new `verifyComposeAlignment` task (run before every build) fails the build if compile
  and runtime Compose versions ever drift apart again.
