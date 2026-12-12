<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

Entries for the next release live as one file per pull request in
[`changelog.d/`](changelog.d/) and become a dated section below this heading
when the release tag is pushed; `make changelog-preview` shows that section now.
Nothing else goes under this heading.

## [0.8.0] - 2026-12-12

### Added

- **Android: a file's findings screen says where the file is and can show it.** The folder
  and subfolders are named above the findings ("Downloads › Taxes › 2025"). After Reveal,
  the file is previewed in the app: pictures, the first 5 pages of a PDF, or the first
  64 KB of a text file. The preview opens the original read-only, writes no copy, hands
  nothing to another app, and is hidden again with the values. Office files are not
  previewed. iOS does not have this yet.
- **Android: color themes.** Settings → Appearance now has a Theme row of eight choices,
  each card drawn in its own colors: Signpost (the new default: high contrast, black or
  white with bold red, yellow, green and blue), Tidewater (deep teal), Harbor,
  Twilight, Merlot and Slate, whose colors come from the Noctis VS Code themes (MIT,
  credited in `THIRD-PARTY`), plus Wallpaper (the Material You look Android 12+ had until
  now) and Classic (the original teal). Each follows the System/Light/Dark setting. Every
  text and High/Medium/Low color meets WCAG AA contrast in every theme. Finding and file
  rows now show their level as a colored stripe or a tinted icon, and file rows show what
  kind of file they are. iOS does not have this yet.
- **Android: a full Licenses page.** Settings → Licenses now lists, on one page, everything
  the app ships: Ferret Scan Mobile, the Ferret Scan engine, each open-source module linked
  into the engine and each Android library, with its version, copyright holder and license.
  It credits the original logo artwork by Olivia Myers McMullin and the Noctis theme
  colors, and links to the project on GitHub, where the THIRD-PARTY file has the full
  license texts.
- **Android: history leads back to the file.** In a past scan's detail (from Recent Scans,
  Insights or the widget), each file or photo has an open button. It opens straight away
  when the file is in the results on screen, or after you confirm a rescan of its folder
  or photo. If the file has moved, the app says so. Photo scans now keep each photo's file
  name and media-store handle (never the image or its text), so the detail names
  "IMG_2041.jpg" instead of "Photo 2". Tapping High, Med or Low narrows the list to that
  level. The Home "Latest scan" card and the widget open the whole scan, not just its
  newest folder, so the detail adds up to the counts that were tapped, with each folder's
  files listed under it, worst first. The widget's High and Medium counts open it
  narrowed to that level. iOS does not have this yet.

### Changed

- **The places list has a row only for a place that adds something to a scan (iOS).** With
  iCloud Drive and On My iPhone both allowed, Settings still listed Downloads as "Not set up"
  with an Allow button, although that folder is inside one of the two and was already being
  scanned. It also listed "Ferret Scan's folder" as Allowed, a folder that a released build
  does not show in the Files app and that its user can put no file in. That phone now lists
  four rows where it listed six (Photos, iCloud Drive, On My iPhone, Another folder…) and reads
  "Scanning 3 places" where it read 4; the files scanned are the same. Downloads has its row
  again whenever a scan would not reach it: when one of the two is not allowed as a whole, or
  Include subfolders is off. Allow everything asks for iCloud Drive and On My iPhone before
  Downloads, and no longer asks for Downloads once they hold it. The line under the list about
  the Files screen shows only while a folder row offers Allow. With nothing allowed, Scan My
  Device opens the places screen instead of starting a scan of the app's own folder. The Mac's
  list does not change.
- **Android: removed "Load sample data".** Debug builds no longer offer the button on Home
  or the Files screen, and the app no longer carries its built-in sample files. Test with
  real files on an emulator or device instead.
- **Android: the build number counts merged pull requests.** `versionCode` is now set at
  build time from the number of commits on `main` (one per merged PR), so it goes up with
  every change without a file edit, and two open PRs can never claim the same number.
  The version name stays 0.2.0. Release and test builds fetch full git history for it.
- **Ferret Scan engine v2.9.0.** The app and the pre-commit gate move from v2.8.0 to
  v2.9.0, with both `EngineVersion.swift` files updated. `THIRD-PARTY` does not change,
  because the engine's dependencies did not. The golden docx is unchanged: 75 findings
  (63 HIGH / 3 MEDIUM / 9 LOW), identical to v2.8.0 finding for finding.
- **A picture stored in an OpenDocument file or in a PDF is read.** Until now only the
  pictures in a Word, PowerPoint or Excel file were. The same geotagged JPEG reported its
  GPS position, its author and its copyright inside a `.docx` and nothing inside an `.odt`
  or a `.pdf`
  ([ferret-scan#1195](https://github.com/awslabs/ferret-scan/issues/1195), and the JPEG
  part of [ferret-scan#1197](https://github.com/awslabs/ferret-scan/issues/1197)). Measured
  through the app's Go facade on a test file for each: an `.odt` holding one geotagged JPEG
  went from 1 finding to 8, a PDF with a line of text and the JPEG from 1 to 8, and a PDF
  that is only the JPEG from 0 to 7. The rows say where the value is, as for a Word file
  (**Found in: Embedded picture page1-Im0.jpg**; iOS and macOS). A picture in an RTF file
  is still not read, nor a PDF picture stored in any form but a plain JPEG.
- **Three engine changes report values that were missed**, each measured through the app's
  Go facade on v2.8.0 and on v2.9.0, on one synthetic line or file each. A social security
  number labelled with a key written as one word (`{"socialSecurityNumber": "..."}`,
  `employeeId ...`) is HIGH (100) where it was LOW (50)
  ([ferret-scan#1113](https://github.com/awslabs/ferret-scan/issues/1113)). A card number
  followed by sentence punctuation ("Paid with card 4000 1234 5678 9017.") is reported as a
  VISA, HIGH (100), where it was not reported
  ([ferret-scan#1113](https://github.com/awslabs/ferret-scan/issues/1113)). A national ID
  under a column header or a key that names it (a `pesel` column, `{"steuerIdNr": "..."}`)
  is reported as a Polish PESEL or a German tax ID, where it was not
  ([ferret-scan#1115](https://github.com/awslabs/ferret-scan/issues/1115),
  [#1118](https://github.com/awslabs/ferret-scan/issues/1118)). A scan can therefore
  report more than it did on the same files.

### Fixed

- **Android: a photo's findings say which photo they are in.** A photo row was named only
  by its place in the scan ("Photo 3"), and Insights named it by its content hash
  ("photo:9f3a1c2b7d4e5f60"). Rows now read "Photo 3 · 5 Dec 2026, 14:03" with the file
  name and album above the findings ("IMG_2041.jpg", "Internal storage › DCIM › Camera"),
  Insights says "Photo 1", "Photo 2", and once you tap Reveal the findings screen shows
  the photo itself, as on iOS. The photo is hidden again with the values, and only its
  handle is kept, never the image.
- **Android: a device scan no longer reads a folder twice.** A remembered folder that is
  also one of Deep scan's own folders (for example Pictures, with All-files access on) was
  scanned once as each, doubling its findings in the Latest scan card, the widget and
  Insights. Two grants on the same folder are now read once, too.
- **The places list at an accessibility text size (iOS).** A row's button (Allow, Remove,
  Choose) stayed beside the row's text at every text size. At the second accessibility size,
  on a phone, neither had the room: "iCloud Drive" was drawn as "iCloud Dr…", "On My iPhone" as
  "On My iP…", and "Remove" was split over two lines. At the five accessibility text sizes the
  button is now under the text, and a place's name takes as many lines as it needs. The row's
  icon stops growing at the largest standard size: beyond it, it was wider than its column and
  reached the text. The standard text sizes are as they were.
- **The bar under "Where should Ferret Scan look?" with nothing left to allow (iOS).** The bar
  then holds only Done, and it was as wide as that word: a pale box around it. It is now as
  wide as the screen, as it is with Allow everything or Start Scan in it.

## [0.7.0] - 2026-12-11

### Changed

- **Ferret Scan engine v2.8.0.** The app and the pre-commit gate move from v2.7.0 to
  v2.8.0, with both `EngineVersion.swift` files updated. `THIRD-PARTY` does not change,
  because the engine's dependencies did not. The engine adds 18 Asia-Pacific `NATIONAL_ID`
  types (Australia TFN/ABN/ACN, New Zealand IRD, India Aadhaar/PAN/GSTIN/voter ID,
  Singapore NRIC/FIN, Taiwan national ID, Hong Kong identity card, Japan My Number, South
  Korea RRN, China resident ID, Thailand national ID, Malaysia MyKad, Pakistan CNIC and
  Indonesia NIK), all with curated names in the app, and Mexico RFC gets the name it
  lacked. Detection on the golden docx is unchanged: 75 findings (63 HIGH / 3 MEDIUM / 9
  LOW), identical to v2.7.0 finding for finding.
- **HEIC, HEIF and AVIF pictures in a folder are scanned.** Engine v2.8.0 reads the Exif
  and XMP in them ([ferret-scan#1158](https://github.com/awslabs/ferret-scan/issues/1158)).
  Until now the app listed them as skipped ("Unsupported file type"), so a folder of
  photos copied from an iPhone reported nothing. A HEIC that stores where it was taken now
  reports a GPS finding, as the same picture saved as a JPEG does, and `.avif` files get
  the photo icon. Photos scanned from the photo library are read by the app as before.
- **Four engine fixes change what a scan reports**, each measured through the app's Go
  facade on v2.7.0 and on v2.8.0. A PDF that stores its author as UTF-16 hex reports the
  author: 0 findings before, 2 now
  ([ferret-scan#1157](https://github.com/awslabs/ferret-scan/issues/1157)). A video reports
  its location once: in 4 of 8 QuickTime layouts the text "Apple QuickTime Location" was
  reported as a second GPS finding
  ([ferret-scan#1159](https://github.com/awslabs/ferret-scan/issues/1159)). A date inside
  a four-part dotted number is no longer reported as a date of birth
  ([ferret-scan#1093](https://github.com/awslabs/ferret-scan/issues/1093)). A copyright
  line in a picture's Software field is LOW (55), down from MEDIUM (83)
  ([ferret-scan#1087](https://github.com/awslabs/ferret-scan/issues/1087)).
- **A finding row says where its value is, not always a line number (iOS and macOS).** A
  Word, PowerPoint or Excel file that holds a geotagged picture listed the picture's GPS
  position, author and copyright beside the document's own rows as "Line 1", "Line 2" and
  "Line 3": lines of the picture's details, not of the document. Those rows now read
  **Found in: Embedded picture image1.jpg**, with the name under the value on the closed
  row, so two pictures with the same details are told apart. A value in a file's own
  details (document properties, a photo's Exif) reads **Found in: File details**, and a
  value in the file's text still reads "Line N". The All Findings caption and the PDF
  report say the same, and the CSV report gains a last column, "Found In". A caption that
  does not fit on one line wraps and is not cut. Counts, levels and Insights history do not
  change. Measured on a Word test file holding one geotagged JPEG: 7 of its 11 rows come
  from the picture and 4 of those now name it. The other 3 (a person's name, twice, and a
  copyright line, which other checks find in the picture's details) still show a line
  number, because the engine does not say they come from the picture. Android shows a line
  number for every finding (SPEC §5).

### Fixed

- **A finding row at an accessibility text size (iOS).** The level badge ("High") stayed beside
  a finding's text at every text size. At the largest size, on a phone, it left the text about
  a third of the row: "GPS Location" was drawn as "GPS Lo-catio-n", and in All Findings a
  67-character file name took 20 lines under the value. At the five accessibility text sizes
  the badge is now under the text, which has the row's width. The row's icon stops growing at
  the second of those sizes: at the largest it was wider than its column and touched the value.
  The standard text sizes are as they were.

### Security

- **A crafted picture can no longer hang a scan.** Engine v2.8.0 checks the structure of a
  picture's Exif block before decoding it
  ([ferret-scan#1163](https://github.com/awslabs/ferret-scan/issues/1163)). Measured
  through the app's Go facade: with v2.7.0 a 34-byte JPEG whose two Exif directories name
  each other had not answered after 20 seconds. A 48-byte JPEG that declares more values
  than it holds made v2.7.0 ask for one 12 GB block: under a 3 GB memory limit that ended
  the process with "out of memory", and under a 20 GB limit the picture came back as fully
  examined. With v2.8.0 both pictures answer at once and are listed as not fully examined,
  with the reason.

## [0.6.0] - 2026-12-08

### Added

- The scan details screen says whether the camera is probably still adding a location to new
  photos, and what that was read from ("8 of your 10 newest camera photos store one."). iOS
  gives an app no way to read the Camera's own setting, so it is worked out from the newest
  camera photos and from whether Location Services is on for the device. While the camera is
  probably still adding it, the screen gives Apple's steps for stopping it. The steps for
  sending a photo without its location and for removing it show whenever photos store one.
  The app asks for no location permission. (iOS)

### Changed

- **Home shows one "Scan details" row after a device scan, with a screen behind it** (iOS).
  Under Review there were up to five lines of small text: the photo counts, the files not
  fully examined, the photos that could not be read, the photos that store a location, and
  "Settings changed". Three of them were buttons that looked like text, and none had room
  to explain itself. Home now keeps one row. It says in amber how much the scan could not
  check ("2 files and 37 photos not checked · settings changed"), or in grey what was
  checked when nothing was missed. It opens Scan Details: what was scanned (the files and
  the places they were in, the photos, the files left out, when the scan finished), what
  was not checked and why, the photos that store a location, and the settings the scan ran
  with. A setting changed since the scan is named with both values ("You changed Report
  from High risk only to Everything after this scan. Scan again to apply it."), above a
  Scan again button. The lists the old lines opened now open from the screen's rows.

### Fixed

- **The Report setting no longer changes by itself** (iOS, macOS). A new install starts at
  "High risk only". After its first finished scan, the next launch moved Report to
  "Everything" without being asked: scans then reported medium and low-confidence matches
  too, and the "Scanned with high-risk findings only" line went away. The app worked the
  level out again on every launch until the Report picker was used, and a finished scan
  changed the answer. The level is now stored the first time it is worked out, and it
  changes only when you change it. If Report already moved to "Everything" on your device
  it stays there, because the app cannot tell that from a choice: set it back in Settings,
  under Scan Options.
- The dashboard no longer counts up while a scan is running (iOS, macOS). Opened during a
  scan, it showed the clean files climbing and the Findings by Type rows changing places for
  as long as the scan took. It now shows the scan's progress, and the results once the scan
  has finished. On iOS a device scan counts as one scan, so the dashboard waits for the
  photos too.
- **The "Scanned with" line describes the scan on screen** (iOS, macOS). It was written from
  the settings as they are now. Results scanned at "High risk only" lost the line when Report
  was set to "Everything", and read as a full scan. Results now keep what they were scanned
  with, and the line under the verdict, on the Scan tab and on the dashboard, is written
  from that.
- **The Scan tab leaves a device scan's results alone, as Home does** (iOS). Closing Settings
  there, Rescan and pull-to-refresh each scanned the files again without the photos. After a
  changed setting that left one result at two report levels, and listing the folders again
  dropped the photos from the list while their findings stayed in the totals. For a device
  scan's results the tab now names the setting that changed, and its button reads "Scan
  again" and runs the device scan on Home, files and photos together.
- **A device scan uses the settings it started with** (iOS). A setting changed while the files
  were being scanned reached the photos and not the files.
- After a device scan, the clean headline and an exported report named the level Report is
  set to now and not the level the results were scanned at (iOS, macOS).
- Home went on showing the finished device scan's card, with Review and the details row, after
  a scan of your own on the Scan tab. It now offers Scan My Device again.
- Cancel on the Scan tab during a device scan stopped only the files: the photos were still
  scanned and the result read as finished. It now stops the device scan.
- The latest-scan dial on Home cut a long name ("Documents and 2 more fol…"). It now takes
  two lines.

## [0.5.0] - 2026-12-07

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
- **A photo with findings shows its photo in the results** (iOS, macOS). After a device scan
  a photo with findings was a row named "Photo 9 · date" and nothing else, and a photo in
  the library has no name, so there was no telling which photo the findings were in. Its
  findings screen now starts with the photo itself, once a value is revealed: it is a
  picture of the sensitive text, so it follows the values (hidden until Reveal, hidden
  again on hide, on leaving the screen and when the app leaves the foreground), as on the
  Scan Photos sheet. Until then a placeholder says how to see it. The picture is the one the
  scan already holds in memory, so nothing new is stored. Two photos that hold the same
  text share a row, and both are shown.

### Changed

- **The photos that store a location are shown as pictures** (iOS). The list behind "N of M
  photos store where they were taken" named each photo "Photo 9 · date", and a photo in the
  library has no name: the number was only its place in the scan, so the row said nothing
  about which photo it was. The list is now a grid of the photos themselves, each with the
  day it was taken, and tapping one opens it full screen. The app keeps no copy: each
  picture is asked of the photo library as it comes on screen, and nothing is downloaded.
  A photo that also has findings stays hidden until you open it and tap Show Photo, as on
  the other photo screens, and is hidden again when the list closes or the app leaves the
  foreground. Still no coordinate kept or shown.

### Fixed

- **Home's risk cards no longer break large counts across two lines** (iOS). With thousands
  of findings, each of the high, medium and low counts under the donut split in two: the
  letter on one line and the number under it ("H" over "1,183"). The two cards sit side by
  side on a phone and three four-digit counts are wider than a card. The counts now use
  the first layout that fits: one row as before, then three columns with the letter over
  the full count, then the same columns with the count shortened ("123K"). The total
  inside the donut also stays on one line and shrinks before it reaches the ring.
- **Closing Settings no longer scans everything again** (iOS). Going from Settings back to
  Home listed and scanned every folder again each time, whether or not a setting had
  changed, with no progress row and no Stop: the "N clean" count under Review climbed by
  itself. Now a look at Settings changes nothing. A scan is refreshed only when a setting
  that changes its answer was changed: subfolders, hidden files, the detectors or the
  report level. The Scan tab's Settings follows the same rule.
- **A device scan is no longer refreshed in part** (iOS). The refresh after Settings read
  the folders and not the photos, so after a change of report level the files followed the
  new level and the photos kept the old one, and the photo rows left the results list while
  their findings stayed in the totals. Home now leaves a device scan's results as they are
  and says "Settings changed after this scan. Scan again to apply them." above Scan again,
  for as long as the settings differ from the ones the scan ran with (how many photos are
  checked included). Closing Settings while a device scan is running no longer starts a
  second scan beside it.

## [0.4.0] - 2026-12-06

### Added

- **See which files were not fully examined, and why** (iOS, macOS). Home said "2 files not
  fully examined" and the dashboard drew a yellow File Health tier, and neither could be
  opened. Home's line is now a button that lists those files, each with its reason ("This
  file is larger than the scan limit, so it was not opened."), in the words the file's own
  screen uses. On the dashboard the yellow tier and its legend open the same kind of list. A
  file that was not fully examined also says why in every drill-down list and is never
  labelled Clean there (All Scanned Files used to say Clean for any file with no findings).
- **A folder scan shows how far along it is** (iOS, macOS). Scan My Device over a large
  iCloud Drive showed "Scanning iCloud Drive…" beside a spinner for the whole scan, and on
  a real iPhone it looked as if the scan had stopped: a file that is not on the device is
  downloaded before it is read, so the scan can run for minutes. It now shows both steps.
  While the folders are listed: "Finding documents in iCloud Drive…" with a count that goes
  up ("1240 files seen so far · 1180 to scan"); the total is not known until the listing
  ends, so this step has no percentage. While the files are scanned: a bar with
  "37 of 1180 files · 3%", rounded down so 100% means finished. The Scan tab and the Mac
  show the same counts in their listing spinner and scan bar. The counts are the engine's
  own: the Go facade gains `FindDocumentsWithProgress`, which reports running counts
  through a listener. `FindDocuments` is unchanged, so Android behaves as before until it
  adopts the new call.

### Changed

- **Releases are published, with one workflow behind them.** A `vX.Y.Z` tag now
  publishes its GitHub release instead of leaving a draft, as a normal release shown as
  the latest, the way the ferret-scan engine's are. This repository is public and both
  builds are unsigned. The notes open with what "unsigned" means on the Mac and on the
  iPhone, then list the merged pull requests. The release holds `FerretScanMac.zip`,
  `FerretScan.ipa`, one `checksums.txt` covering both, and the two READMEs. Behind
  this, the two Apple release workflows became one (`release-apple.yml`), which runs
  the test suites once per tag where they ran twice.

### Fixed

- **Home counts every photo a device scan looked at** (iOS). The line under Review read
  "12 of 200 photos read", which counted only the photos that held text, so a library of 12
  screenshots and 188 ordinary pictures looked as if 188 photos could not be read. It now
  reads "200 photos checked · 12 had text · 188 had no text". A library with no text in it at
  all was also told "None of your 200 photos could be read. Photos stored only in iCloud are
  not downloaded", about photos that had been read; that caveat now appears only for photos
  that could not be opened, and a scan stopped part-way is no longer blamed on iCloud.

## [0.3.0] - 2026-12-05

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
- **The release page carries an iOS build.** A `vX.Y.Z` tag now attaches an unsigned
  `FerretScan.ipa`, its checksum and `README-iOS.txt` to the same draft prerelease as
  the Mac build, next to `FerretScanMac.zip`. The IPA is unsigned, so an iPhone installs
  it only after a tester signs it with their own Apple ID (a free Personal Team, Developer
  Mode on, 7-day signature; a sideloading app automates the weekly re-sign). It is for the
  testing group, not the public; a build anyone can install needs the Apple Developer
  Program, which the pipeline deliberately does not have.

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
- **Places on the Mac** (#78, part 3). Settings gains a Places pane listing Downloads,
  Desktop, Documents and iCloud Drive with a status and one button each. Downloads uses
  the App Sandbox's Downloads entitlement (read-only), so Allow makes macOS ask its own
  Files and Folders question once; turning it off in System Settings > Privacy & Security
  > Files and Folders shows as "access lost" with a button to System Settings. Desktop,
  Documents and iCloud Drive have no such entitlement and are allowed through the open
  panel pre-opened on that folder with one Allow click; the grant is kept as before.
  Every allowed place is restored at launch and covered by Scan My Mac (not only the most
  recent folder), and the window shows a Places summary with an attention banner. The
  release lane checks the entitlement and `NSDownloadsFolderUsageDescription` in the
  built app. docs/macos-design.md and the threat model say that Downloads is standing
  read-only access the user approved and can turn off.
- **Remembered folders are now "places" with a status** (first part of #78). Each folder
  grant is stored with the place it stands for (Downloads, iCloud Drive, On My iPhone,
  Desktop, Documents, or another folder) and its name, and the app can tell, for each one,
  whether it is allowed, never set up, has lost access (revoked in Settings) or is missing
  (deleted, moved, iCloud signed out). A folder that stops working is no longer dropped
  silently from Scan My Device: it is kept and named so the next release can show it and
  offer to allow it again. Existing saved folders are migrated once; scans cover the same
  folders as before.
- **Android: "Scan My Device" includes your photos — one permission and there is
  nothing else to set up.** The device scan now OCRs the newest photos (Settings →
  Photos to scan, 200 by default) after any folders, the way the iOS device scan does,
  and merges them into the same results: photo rows sit beside files, reveal from their
  cached OCR text, and record into the same Insights session under the Photos location.
  On a fresh install, the card's "Choose what to scan" asks for photo access first and
  scans as soon as it is granted; declining falls through to the folder picker. A
  "Select photos" grant is named as "Selected photos", unread photos go on the
  partial-results warning, and the OCR text is dropped when the app is backgrounded.
- **Android: Rescan on a device scan's results re-runs the device scan.** It used to do
  nothing, because there was no single folder to re-read. The card also no longer
  mistakes a device session's label for a remembered folder (which showed as
  "Covers Photos and Photos").
- **Ferret Scan engine v2.7.0.** The app and the pre-commit gate move from v2.6.2 to
  v2.7.0, with both `EngineVersion.swift` files and `THIRD-PARTY` updated. The engine
  adds 19 European `NATIONAL_ID` types (Spain DNI/NIE, Italy codice fiscale, Finland
  HETU, Switzerland AHV, Poland PESEL, Germany Steuer-ID, France NIR, Sweden
  personnummer, Netherlands BSN, Croatia OIB, Denmark CPR, UK NINO, Belgium NRN,
  Norway fødselsnummer, Türkiye kimlik, Bulgaria EGN, Romania CNP and Estonia
  isikukood), all with curated names in the app. Detection on the golden docx is
  unchanged: 75 findings (63 HIGH / 3 MEDIUM / 9 LOW).

### Fixed

- **iOS: the places list offers only places this device has.** On a phone with no iCloud
  account, Allow on Downloads opened the Files screen at the top of On My iPhone, and
  tapping Open there left Downloads "Not set up" beside a new "File Provider Storage"
  row. iCloud Drive is now offered only while an iCloud account is available, Downloads
  points at On My iPhone > Downloads when it isn't, and the top of On My iPhone is
  recorded as On My iPhone. The app's own folder (On My iPhone > Ferret Scan) needs no
  permission: Settings lists it as always allowed and Scan My Device always covers it.
  "Scanning N places" now heads the places list in Settings instead of a card on Home.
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
- **Android: the Dashboard no longer crashes when File Health comes on screen.** The app
  compiled against Compose 1.7.3 (BOM 2024.09.03) but ran on 1.9.0: TelemetryDeck's
  kotlin-sdk 7.1.0 pulls lifecycle 2.10, which raises Compose on the runtime classpath
  only, and 1.9 dropped the `FlowRow` overload the app was compiled to call
  (`NoSuchMethodError`). The BOM is now 2025.08.00, the line the runtime already used, and
  a new `verifyComposeAlignment` task (run before every build) fails the build if compile
  and runtime Compose versions ever drift apart again.

## [0.2.0] - 2026-11-29

The first tagged release. iOS and macOS share one version line (`MARKETING_VERSION`
in `ios/project.yml`, which a `vX.Y.Z` tag must match); Android keeps its own
`versionName`/`versionCode` (SPEC §5). Everything below accumulated since the
initial import at 0.1.0, which was never tagged. Builds are unsigned and untrusted,
but the release lanes now verify the shape that signing and store submission will
require (privacy manifest, Mac icon and category, hardened runtime without
`get-task-allow`, no stub framework), read back from the built apps.

### Added

- **Privacy manifest.** `ios/FerretScan/Shared/PrivacyInfo.xcprivacy` ships in the iOS
  app, the widget and the Mac app. It declares the required-reason APIs the apps use
  (UserDefaults, file timestamps, the monotonic clock, each reason mapped to the code
  that needs it in the file's header) and the two data types telemetry collects (Product
  Interaction and Device ID, analytics only, not linked, not tracking). App Store Connect
  refuses an iOS upload without it (ITMS-91053). Both Apple release workflows now fail if
  a built bundle lost the file.

### Changed

- **The Mac Release build has the shape notarization requires.** It is built with the
  hardened runtime and without `com.apple.security.get-task-allow` (the debugger-attach
  entitlement Xcode injects into every build it signs; earlier release builds carried it
  and had no runtime flag, so a Developer ID submission would have been refused). The
  signature is still ad-hoc and untrusted. `release-macos.yml` verifies both on the built
  app and then launches it for ten seconds, because the test suites only run Debug.
- **No embedded `Mobile.framework` stub.** gomobile builds a static framework, so the
  engine was always linked into the app executable; the embedded copy in both apps was a
  stub dylib with gomobile's placeholder Info.plist (`CFBundleIdentifier` "Mobile",
  `MinimumOSVersion` "100.0") that App Store Connect validates and would refuse. Both app
  targets now link without embedding, and both release workflows fail if the stub returns.

### Fixed

- **The Mac app has an icon.** The asset catalog held only the iOS artwork, so actool
  compiled no icon for the Mac target and every build before this release showed the
  generic blank app in the Dock and Finder. `scripts/make-mac-icons.py` derives the
  ten-image macOS set (rounded tile, shadow, Apple's icon grid) from `icon-1024.png`. The
  Mac Info.plist also gains `LSApplicationCategoryType` (Utilities; the Mac App Store
  refuses a submission without one, ITMS-90242) and `NSHumanReadableCopyright`.
  `release-macos.yml` reads the built app and fails if the icon or either key is missing.
- **The About screen shows the real version.** `MARKETING_VERSION` in `ios/project.yml`
  never reached the apps: xcodegen generates the three Info.plists and writes its literal
  defaults `CFBundleShortVersionString = 1.0` and `CFBundleVersion = 1` unless the project
  maps them, so every build so far reported "1.0 (1)" while project.yml said 0.1.0. The
  iOS app, the widget and the macOS app now map both keys to `$(MARKETING_VERSION)` and
  `$(CURRENT_PROJECT_VERSION)`. `release-ios.yml` and `release-macos.yml` refuse a tag that
  disagrees with `MARKETING_VERSION` before building, and read the built app (and the
  widget) afterwards to prove the version landed, the same shape as the telemetry App ID
  check.

### Security

- **Scratch and report temp hygiene (iOS/macOS).** Each `ScanViewModel` now
  materializes into its own `tmp/scan-vm-<UUID>` root. Its deinit, reset and
  new-folder purges remove only that root, so one view model (for example the photo
  dashboard) can no longer delete another's in-flight copy and turn the file into
  "Could not be read". Launch, background and terminate still sweep every `scan-*`
  directory. Exported reports are written to `tmp/FerretScan-Reports/` and hardened
  there, instead of marking the whole temp directory backup-excluded and, on macOS,
  chmod 0700. The launch sweep removes that directory.
- **Self-scan covers `scripts/` again.** `ferret.yaml` now excludes the seed script by
  name (`seed-sim-testdata.sh`) instead of the whole `scripts/` directory, so
  `bind.sh` and `check-third-party.sh` are scanned. Both have 0 findings on v2.6.1.
- **Seed script hardening.** `scripts/seed-sim-testdata.sh` stops with an error when
  there is no booted simulator or app container. Before, it ran
  `mkdir -p /Documents/...` at the filesystem root. It also passes the temp path to
  Python as an argument instead of splicing it into the source.
- **Apple CI toolchain pinned; the macOS release states its real sandbox state.**
  Every macOS job runs on `macos-26` instead of `macos-latest`. A new composite action,
  `.github/actions/setup-apple-toolchain`, selects Xcode 26.6 and fails if its build is
  not 17F113. It also installs xcodegen 2.46.0 from the release zip, checked against its
  sha256, instead of an unpinned `brew install`. Checkout in the Apple and Go workflows no
  longer leaves the token in `.git/config` (`persist-credentials: false`).
- **The macOS release build runs in the App Sandbox again.** It was built with
  `CODE_SIGNING_ALLOWED=NO`, so no entitlements were embedded. A dispatched run measured
  `Signature=adhoc`, `flags=0x20002(adhoc,linker-signed)` and no
  `com.apple.security.app-sandbox`, which means the app ran with the user's full file
  access, while its README said the sandbox was unaffected. The release now ad-hoc signs
  (`CODE_SIGN_IDENTITY "-"`, the identity `ios/project.yml` already sets). This uses no
  certificate, team or notarization, so the build is still untrusted. A new
  `Verify signature and App Sandbox` step runs `codesign --verify --deep --strict` and
  fails the build unless the app carries `app-sandbox` and
  `files.user-selected.read-write`. The tester README and draft release notes say the
  build is ad-hoc signed and untrusted, with the sandbox enforced.

- **Facade hardening.** `ScanDocuments` now sets `DisableConfigDiscovery`, so an ambient
  `ferret.yaml`/`.ferret-scan.yaml` in the process working directory can no longer
  change what is detected. It also passes a 256 MiB `MaxLiveBytes`, and caps the request
  at 10,000 paths and the `FindDocuments` lists at 50,000 documents, 10,000 skipped
  files and 1,000 errors. Both responses gain `truncated` and `truncationNote`; a capped
  response is explicitly marked incomplete (`totalFiles` and `skipped` stay exact).
  `scripts/bind.sh` no longer runs `go get` or reads an env-overridable `X_MOBILE_REF`;
  it runs `go tool gomobile` and builds gobind from the version in go.mod/go.sum, so
  `go mod verify` covers the code generator. The Android CI action reads the same
  version from go.mod.
- **A truncated folder listing is shown as partial on iOS and macOS.** The app now reads
  the finder's `truncated` flag. The risk banner and Home's summary say how many files
  were not scanned, and the results bar shows "No findings — results are partial"
  instead of the green clean headline. That bar also no longer calls a scan clean
  when files could not be read. The exported PDF does the same, and lists each coverage
  gap: files not listed, files that couldn't be read, and files not fully examined.

### Fixed

- **A report that could not be written is reported, not shared (iOS/macOS).**
  `ReportGenerator.generatePDF` and `generateCSV` swallowed the write error (`try?`)
  and returned the URL anyway, so a full disk or an unwritable temp directory handed
  the share sheet, or the Mac save panel, a path to a file that did not exist.
  `ReportGenerator.items` now throws `ReportWriteError`; every URL it returns names a
  file that exists, and a PDF & CSV export whose second file fails removes the first
  again instead of sharing half an export. All four export surfaces (Scan, Dashboard,
  Photo scan, Mac scan) show one shared alert naming the file type and the system's
  reason. The `Report.exported` telemetry event is sent only after the file exists.
- **Apple hardening (iOS/macOS).** A failed materialization no longer falls back to
  scanning the raw path unless the file is confirmed fully local (an undownloaded iCloud
  placeholder is now reported unreadable). The macOS app has the
  `user-selected.read-write` entitlement (replacing read-only) so report export can write,
  and a failed export now shows an alert and keeps the temp report instead of silently
  deleting it. Stale folder bookmarks are refreshed while the security scope is held, and
  dead bookmarks are forgotten. Image files for the Mac photo scan are size-checked and
  decoded through ImageIO with a pixel cap; unreadable or oversized images are counted as
  could-not-scan, never clean. Swift is not compiled locally; CI runs the suites.

### Added

- **Several remembered folders, and tiles that open the picker where downloads live
  (iOS, #78).** The app kept one folder bookmark, so granting a second folder silently
  replaced the first and Scan My Device covered only the last pick. iOS gives an app no
  way to discover Downloads, iCloud Drive or "On My iPhone" (the user must pick a folder
  in the system picker, which returns a security-scoped URL), so the way to cover more
  of the device is to keep every grant. `ScanSettings` now stores a list of bookmarks
  (`folderBookmarks`; the legacy `lastFolderBookmark` is migrated once), the setup sheet
  lists the granted folders with a remove control and offers Downloads / iCloud Drive /
  On My iPhone tiles that open the picker at that location (`directoryURL`, a hint the
  picker is documented to ignore when it cannot show it; each tile also says where to
  look), and Scan My Device, the launch restore and the Quick Action cover every
  remembered folder in one pass. `ScanViewModel` holds a list of roots; the security
  scope of every root is held while files are read, a root that cannot be read is named
  in the skipped list while the others' files are listed (the "Couldn't read that
  folder" alert fires only when no root could be read), and a multi-folder scan is
  recorded in Insights under a location key built from the sorted paths, so a later scan
  of one folder alone does not report the others' findings as resolved. The macOS picker
  still replaces the folder and restores the most recent one.
- **Repo hygiene** (iOS and macOS scope). `SECURITY.md`, bug and feature issue
  templates (blank issues disabled, each repeating the never-include-real-sensitive-data
  warning), a pull request template and `.github/CODEOWNERS` (`@rustic`,
  `@sectoramen`). `scripts/check-third-party.sh`, run by the Go job in
  `tests-apple.yml`, fails when `THIRD-PARTY` lists a Go module at a different version
  than `go.mod` resolves, omits a linked module, or lists one that is no longer linked.
  Dependabot now also watches the pre-commit hooks, excluding the LicenseCheck hook
  (held at 2025.1.0 on purpose) and the engine pins, which move with `go.mod`; a
  comment records that the TelemetryDeck SPM pin has no Dependabot support.

- **Dependabot now watches the Go module, so an engine release cannot go unnoticed.**
  `.github/dependabot.yml` covered `github-actions` only, which left the one dependency
  that decides what the app detects — `github.com/awslabs/ferret-scan/v2` — with nothing
  watching it. The gap is not hypothetical: the pre-commit hook was moved to **v2.4.3**
  in `93db0bb` while `go.mod` stayed on **v2.4.2**, so the scanner gating our commits and
  the engine shipped to users were different versions of the same tool, and the
  divergence was invisible because neither file mentions the other.

  **Deliberately a scheduled PR, not a build-time resolve.** `make verify` is
  `go mod verify` — checking every dependency against `go.sum` is the supply-chain guard
  that replaced the hand-rolled `engine.lock` SHA check, and a build that chooses its own
  version has nothing left to verify. `scripts/bind.sh` already argues this about the
  gomobile CLI ("do NOT use `@latest` — an unpinned/compromised tool would trojan the
  shipped binary"); the engine *is* the scanning logic, so it earns more caution, not
  less. A floating pin would also make About disagree with itself across two builds of
  one commit, and would move detection output underneath goldens calibrated against a
  known engine — a silent bump changes what users are told about their own files.

  The adopt path is the review: a `go.sum` change busts the xcframework cache key in
  `tests-apple.yml`, forcing a fresh `gomobile bind` per platform and re-running both
  suites against the new engine. The engine is **excluded from the grouped indirect
  bumps** so it lands in a PR of its own, where the goldens are the point of the diff,
  and `golang.org/x/mobile` is **ignored** because `bind.sh` re-pins it via `go get` on
  every build — a bump there would be reverted by the next `make framework`, and moving
  it for real also means reinstalling the `gomobile` and `gobind` CLIs at the matching
  ref, which an updater cannot do.
- **Android: photo-library access, with the partial grant treated as its own answer.**
  `READ_MEDIA_IMAGES` and `READ_MEDIA_VISUAL_USER_SELECTED` are both declared, and
  `READ_EXTERNAL_STORAGE` is capped at `maxSdkVersion="32"`. Both modern permissions on
  purpose: on Android 14+ the system decides which to grant from the user's choice, and
  declaring only the full one **removes "Select photos" from the dialog** — the app
  narrowing the user's options on their behalf. Verified on a device: the dialog offers
  all three choices, and choosing limited access yields
  `READ_MEDIA_VISUAL_USER_SELECTED granted, READ_MEDIA_IMAGES denied` — which a naive read
  of the result map would call a refusal. The three-way decision is a pure function over
  the SDK level and the granted flags, because both failure modes here are silent: the
  wrong permission for the level is denied with no dialog at all, and a partial grant read
  as full makes `MediaStore` quietly return only the selected photos while the app believes
  it read the library.

  Settings gains a **Photo access** row that names which of the three states applies and
  routes to the OS page once a decision is recorded (Android will not show the dialog
  again, so an in-app request would silently do nothing), and a **Photos to scan** choice —
  100 / 200 / 500 / All, defaulting to 200 to match iOS, with "All" carrying its cost.
- **Android: "Scan My Device" now really does scan the device** — Downloads, Camera
  and Pictures in one pass, one completion, and one Insights record **per location**.
  The button's label was already derived from the plan, so widening what the scan reads
  widened the wording on its own.

  Per location, not one merged row, because everything in Insights is keyed on
  `folderPath` — active exposure sums locations, and new/cleared-up findings are diffed
  against the previous scan of the *same* place. **A location that contributed nothing
  is not recorded at all**: the newest record for a location is treated as the current
  truth, so writing a zero-findings row for a folder the session never examined would
  drop its exposure to zero and report a clean device over untouched data.

  Found by running it: the "Latest scan" card showed **"Pictures · All Clear"**
  immediately after a scan that had just found 74 findings in Downloads, because three
  records written milliseconds apart made "newest record" arbitrary. Records now carry a
  session id, and the card describes the session — "This device · 2 places" — rather
  than whichever location happened to be written last.
- **Android: Home has one primary action — a device-scan card.** The landing was four
  equal-weight tiles and no obvious thing to do, which made the user pick a strategy
  before they had any findings to reason about. There is now a single elevated card at
  the top with one filled button, the coverage it covers immediately beneath it, and the
  risk cards, recent scans and the (retitled, demoted) tile grid below. The shape
  mirrors iOS's device-scan card; the launch pad is **demoted rather than deleted**,
  because Android has no Scan tab and the Photos tile is the only route to the photo
  screen in the whole app.

  Everything the card says is **derived from what the scan will actually read**
  (`DeviceScanPlan`), so the button cannot overstate itself: it names the single place
  when that is all it covers and only becomes "Scan My Device" once the scan genuinely
  spans more than one, the coverage line lists the sources, and a gap line plus one
  actionable hint name what is missing and how to fix it. Android needs that more than
  iOS does — the OS refuses a folder grant on the Downloads root at all, so without
  All-files access there is simply no door to it, and a button quietly covering one
  folder would be the same class of lie as a clean verdict over unread files. A new
  **Pictures** quick-scan preset and tile land with it, since that is where screenshots
  and app-saved images live and the card's hint points at it.
- **Android: remediation tracking — the app now says what you cleaned up.** "No
  current findings" alone never distinguished *dealt with* from *not looked for*.
  Home shows what the last scan cleared up ("4 findings cleared up in your last
  scan"), Insights carries a **Cleared Up (All Time)** tile, and the two are
  deliberately different numbers: the landing answers "what just happened", trends
  belong on Insights. All-time counts **events**, not a set — clear a finding, watch
  it come back, clear it again and that is 2, which no set difference over the
  history can express.

  The honesty guard is the load-bearing part: turning a detector off makes
  everything it found vanish from the next scan, and a naive diff would report that
  as progress — the app congratulating you for data still sitting on the device. Each
  record now carries a fingerprint of the detectors that ran, and a comparison only
  happens when both scans carry the same one. History written before the field
  decodes as *unknown* rather than *nothing changed*, so the first scan after
  updating cannot claim your existing findings were freshly cleared. The Insights
  caption discloses the rule. **This has no iOS counterpart yet.**
- **Android: anonymous usage telemetry (TelemetryDeck)** — the Android half of
  §2.14, matching iOS event-for-event (same events, parameter keys and bucket
  boundaries, ported test-for-test) so one dashboard compares platforms.
  Content leakage is a type error rather than a policy: events are a closed
  enum, parameters are bucketed counts / booleans / closed-enum choices, and
  there is deliberately **no String-typed parameter**, so file names, paths,
  masked shapes, OCR text and engine errors cannot be expressed. **Dormant
  unless a build injects an App ID** (gitignored `android/telemetry.properties`,
  or `-PtelemetryDeckAppId=`), and **release builds only** — debug builds never
  transmit, so local development does not pollute the dataset. The AAR's
  auto-start `ContentProvider` is removed so `Telemetry.configure()` is the only
  thing that can start the SDK. `INTERNET` is now declared (the AAR adds it
  transitively regardless, so the manifest states the decision explicitly);
  `ACCESS_NETWORK_STATE` stays removed and a test guards that the network
  surface cannot grow.
- **Android: masked value in the aggregated findings row** — the All Results
  findings list now shows each finding's shape-preserving mask, matching iOS, so
  masked-by-default is visible at the top level instead of only after drilling
  into a file.
- **Android screenshots in the README** — the same four screens as the iOS set
  plus Insights, captured from a real debug build against synthetic fixtures.

### Changed

- **README prerequisites match the build.** The Prerequisites table still told a new
  contributor to `go install` gomobile and gobind and run `gomobile init`, which has been
  wrong since #97: `scripts/bind.sh` runs `go tool gomobile` from the `tool` directive in
  `go.mod` and builds `gobind` from the locked module, so there is nothing to install and
  `$GOPATH/bin` is irrelevant (`Makefile.ios`'s header already said so). The section now
  also covers the Xcode first-launch steps (`xcode-select`, license, `-runFirstLaunch`,
  `-downloadPlatform iOS`), names CI's Xcode 26.6 / xcodegen 2.46.0 pins and what a
  different local version means, and the Test section documents the Simulator
  `IOS_VERSION`/`SIMULATOR` overrides, `make -f Makefile.macos test-ui`, and how to stage
  the golden docx fixture for `RealDocScanTests`.
- **Engine v2.6.2 on all five surfaces.** `go.mod`/`go.sum`, the pre-commit `rev:`, the
  pinned hook binary (`ferret-scan==2.6.2`) and both `EngineVersion.swift` files move
  together, and `THIRD-PARTY` follows the one transitive module the bump moves
  (`xdg-go/stringprep` 1.0.4 → 1.0.5; `scripts/check-third-party.sh` passes). Upstream
  v2.6.2 is fixes only: passport MRZ check digit, French national phone numbers, the
  registry DE IBAN and AWS documentation account held at LOW, redaction of a value inside
  a longer token, report metadata fields, web and CLI output. The facade exposes the same
  20 validator IDs as v2.6.1, so no `CheckInfo`/`FindingTypeNames` entries are needed, and
  the golden docx (`RealDocScanTests`) scans identically finding for finding: 75 =
  63 HIGH / 3 MEDIUM / 9 LOW.
- **The golden-docx pin is re-derived and pins all three bands.** `RealDocScanTests`
  pinned 75 findings / 64 HIGH from engine v2.3.2; #95's bump to v2.6.1 did not re-derive
  it, and the test skips in CI (the fixture only exists locally), so the first local run
  after the bump failed with HIGH 63 ≠ 64. Measured with the engine CLI at v2.3.2, v2.4.1,
  v2.5.3, v2.6.1 and v2.6.2: the total is 75 throughout; v2.6.1 moved eight metadata
  findings down one band (seven MEDIUM → LOW, one AUTHOR_INFO HIGH → MEDIUM). The Swift
  decode matches the engine exactly, so nothing is lost in this layer. MEDIUM and LOW are
  now pinned too, because a band shift can leave the total unchanged.
- **Engine v2.6.1 on all four surfaces, closing the drift #93 reintroduced.**
  #93 (v2.5.3 → v2.6.0) moved only `go.mod`/`go.sum`, so `main` shipped engine 2.6.0 while
  the pre-commit `rev:`, the pinned hook binary and both `EngineVersion.swift` files still
  said 2.5.3. This moves all four to **v2.6.1** together. `go mod verify` and the facade
  suite pass; the Swift suites and the rebind run in CI.

- **Engine v2.5.3 everywhere — and the drift Dependabot's #87 reintroduced is closed.**
  #87 (v2.5.0 → v2.5.2) moved only `go.mod`/`go.sum`, which is all a `gomod` updater can
  touch, so `main` shipped engine 2.5.2 while the pre-commit `rev:` and the pinned hook
  binary (`additional_dependencies: ["ferret-scan==…"]`) still ran 2.5.0, and the committed
  `EngineVersion.swift` still said v2.5.0. This moves all four surfaces to **v2.5.3** together.
  Upstream's 34 commits since v2.5.0 touch neither `pkg/scan` (the API the facade uses) nor
  the scannable-extension set, so no file type arrives iconless; the detection-relevant ones
  are the widened `fix(secrets)` credential reach, whose effect the goldens measure. Locally:
  `go mod verify`, the facade suite and both tripwires (I-9 fd, rationale-stays-value-free)
  pass on v2.5.3. The Swift suites and the rebind run in CI — this Mac currently has no Xcode
  installed — and `EngineVersion.swift` was written to exactly what the build phase emits for
  a tagged requirement (`version` = the tag, empty `sha`/`short`).

  **Process note:** Dependabot's engine PRs will keep arriving with only `go.mod`/`go.sum`.
  Before merging one, also bump the two pre-commit lines and `EngineVersion.swift` (or let a
  build regenerate it) — the four-surface rule this file already documents.
- **Engine bumped to ferret-scan v2.5.0** (was v2.4.3, skipping v2.4.4/v2.4.5), and this
  time all three version surfaces move together: `go.mod`, the pre-commit `rev:`, **and
  the hook's actual binary** — upstream's hook entry is a stub whose scanner comes from an
  *unpinned* `additional_dependencies: ['ferret-scan']`, so the local config now overrides
  it with `ferret-scan==2.5.0`. That is the third line to bump on every adoption; `rev:`
  alone never pinned the thing that runs (the drift CHANGELOG already records once).
  `go 1.26 → 1.27` comes with it (upstream requires it; CI follows via
  `go-version-file: go.mod`).

  **Detection is unchanged on the real corpus** across ~90 upstream commits:
  `RealDocScanTests` still reports **75 findings / 64 high**, and every suite passes —
  244 iOS unit, full iOS UI, 261 macOS, Go facade including both tripwires (the I-9
  stderr leak has not moved fd; the rationale stays value-free, upstream's minor being
  mostly redaction/disclosure work: run-split Office/RTF redaction, named skipped-type
  coverage, config-provenance disclosure).

  What the diff *did* change for this app: **SVG joined the scannable set** (upstream
  #573 extracts an SVG's prose instead of its geometry), by the same silent route as
  v2.4.3's ODF templates — the finder takes its set from the engine gate, so `.svg`
  appeared in file lists with no icon. `DocumentFinder.iconName` now files it with the
  image family, and the icon test covers it; notably the SVG gate sniffs **content**, not
  extension — a ZIP header named `.svg` is refused — so the fixture is real SVG XML.
- **Dependabot now watches the composite action too, and the audit that found it.**
  GitHub's `github-actions` ecosystem with `directory: "/"` covers only
  `.github/workflows/**` plus a root `action.yml` — **not** `.github/actions/**`, despite
  this file's old comment claiming otherwise. That is why
  `.github/actions/setup-android-build/action.yml`'s pins (setup-java v5.7.0,
  setup-android v4.0.1) sat stale while every workflow pin moved. The entry now lists
  `directories: ["/", "/.github/actions/setup-android-build"]`; the stale pins themselves
  are left for dependabot's next weekly run to bump through the normal reviewed route
  (they gate Android CI lanes only). Deliberately NOT updated: `golang.org/x/mobile`
  (newer ref exists, 2026-09-08; all 20 commits in the range reviewed — Android/NDK work,
  CLI robustness, nothing iOS-relevant — and bundling a codegen-toolchain change into an
  engine bump would confound the goldens diff; adopt separately per bind.sh's recipe),
  and `FHPythonUtils/LicenseCheck` (its DO-NOT-BUMP comment documents two live 2026.x
  regressions).
- **Engine bumped to ferret-scan v2.4.3** (was v2.4.2). The pre-commit hook had already
  been moved to v2.4.3 in `93db0bb` while `go.mod` stayed behind, so the scanner gating
  our commits and the engine shipped to users were different versions of the same tool.
  Both `Mobile.xcframework`s were rebound and About now reports `v2.4.3` on both
  platforms.

  **Detection is unchanged on the real corpus**: `RealDocScanTests` — the canary, because
  it scans an actual 10 MB `.docx` rather than a synthetic string — still reports **75
  findings / 64 high**. 243 iOS tests, 260 macOS tests (which also compile the shared iOS
  suite, so the `GOOS=ios` build-tag canary is covered) and the Go facade suite all pass,
  including `TestEngineStillLeaksPathAndOnWhichFD`, so threat-model I-9 has not moved fd
  again.

  Two upstream changes in this release land close to things this app relies on and were
  checked rather than assumed. `fix(office)` (#528/#530) makes the engine accept ODF
  templates (`.ott`/`.ots`/`.otp`), which were refused before any preprocessor saw them —
  and because the finder takes its scannable set from the engine gate
  (`pkg/scan.CanProcessFile`) rather than a list in this repo, they started appearing in
  file lists with no code change **and no icon**, drawn with the generic "doc" fallback.
  `DocumentFinder.iconName` now places each beside its document counterpart (a template is
  a likely place for a filled-in form to be saved, so "unknown file" is the wrong answer),
  and `DocumentFinderTests` asserts both halves through the real engine, since an engine
  bump can break either: dropping the extensions upstream, or adding a family the icon map
  does not know. `fix(explain)` (#536) rewrote rationale generation to
  add per-validator proofs — bank_account's mod-97, address's street-suffix requirement,
  and the cloud_resources and secrets checks — which matters here because the facade
  copies `Rationale` **unconditionally** (`scan.go:256`) while `MatchText` and the context
  fields are gated on `showMatch`, and `FindingRow` renders the rationale on a masked row.
  Measured on v2.4.3: the enriched prose is still built from check names and confidence
  deltas only, with no raw value in any of the five validator families exercised.
- **A tripwire for the rationale field, which is the one finding field outside the mask
  gate.** `mobile-shared/rationale_surface_test.go` scans a probe file with a synthetic
  SSN, Visa number, AWS key, IBAN and email at `showMatch: false`, and fails if any
  finding's rationale contains the value it describes.

  Worth a test rather than trusting the upstream contract because the promise is not ours,
  the field is prose rather than a typed shape, and it changes — v2.4.3 enriched it in
  exactly the "quote the evidence" direction whose next honest step is to quote the value
  being proved. Nothing else in the repo would have noticed: `masked` stays masked,
  `showMatch` stays false, and no existing assertion reads the prose. Mutation-checked by
  appending `m.Text` to the rationale in the facade — the test names all five leaks and
  the file it would surface in. It deliberately pins **no rationale strings**, since a
  golden there would fail on every upstream improvement and get refreshed without being
  read, which is how a real leak gets waved through. Two anti-vacuity guards fail the test
  if the fixture stops producing findings or if `FileOptions.Explain` stops reaching the
  engine.
- **`ferret.yaml` is now the committed, authoritative ferret-scan config; `.devsecops/` is
  local-only.** `ferret.yaml` is auto-discovered whenever no `--config` is given, and it is
  verified load-bearing: hide it and an otherwise identical run goes from **0 findings to
  31**.

  `.devsecops/ferret-scan.yaml` was a 1178-line generic vendor template, and it had to
  leave the repo for two reasons found by measuring rather than reading:

  1. **It published internal infrastructure.** It listed 15+ internal Amazon hostname
     patterns in a **public** repo. A pattern list like that is itself a directory of
     internal infrastructure, so shipping it discloses exactly what it was meant to
     protect. `ferret.yaml:165-174` had already reached that conclusion and dropped
     them; the hook was still pointed at the file that had not. *Untracking does not
     unpublish* — the patterns remain in history from `c1948fa`.
  2. **It silently blinded the scan to `.github/`.** The engine's `isExcluded()` falls
     back to a raw `strings.Contains(path, pattern)`, so the template's bare `".git"`
     matched `.github/workflows/*.yml` and **all 8 CI workflow files went unscanned** —
     the one place a real credential would plausibly sit. Bare `"out"` likewise skipped
     `About.kt`/`AboutView.swift`, and `"bin"` skipped `bind.sh`. `ferret.yaml` uses the
     slash-anchored `.git/` precisely to avoid this and documents why at `:60-64`.

  The hook still passes `--config .devsecops/ferret-scan.yaml`, by design: `pre-commit`
  runs on a developer machine, where the local file adds internal-URL detection on top of
  what `ferret.yaml` covers. **The trade-off is explicit** — ferret-scan hard-errors
  (`failed to load config … no such file or directory`, exit 1 on *every* file) when that
  path is absent, so a clone without `.devsecops/` must either add the file or drop the
  flag, after which root `ferret.yaml` is auto-discovered. Nothing in CI runs ferret-scan
  today, so `ferret.yaml` is currently the fallback rather than the CI path.

  The remaining `--checks` arg still narrows to 7 of 19 validators; see
  `docs/backlog.md` — dropping it now measures green, but it widens what blocks commits on
  both platforms, so it is not bundled here.

- **Android: photo OCR decodes at a bounded size, so a photo scan is faster and far
  less likely to run out of memory.** `InputImage.fromFilePath` decodes at full
  resolution — internally `MediaStore.Images.Media.getBitmap`, which for a rotated
  photo holds two complete bitmaps live while it rotates. A 12 MP JPEG is ~48 MB as
  ARGB_8888, so that one call was both the dominant cost of a photo scan and the
  source of the `OutOfMemoryError` that used to be reported as "no text found". The
  image is now decoded with `inSampleSize` to cap its long edge at 2560 px — fewer
  pixels decoded in the first place, so the peak allocation is the small bitmap — with
  EXIF rotation applied. Hashing was never the cost: the cache already samples a 64 KB
  prefix plus the true size, and it *saves* work by letting a duplicate photo skip OCR
  entirely.

  **Downscaling can lose small text, and in a scanner that means missed findings**, so
  the cap is set with a wide margin over ML Kit's ≥1024×768 small-text guidance rather
  than tuned, and a pass that finds **no text at all** is retried at full resolution.
  That bounds the residual risk to "found some text, missed some" instead of "missed
  everything", without depending on a number nobody has measured. The detection cost
  has deliberately not been guessed at.
- **Android: a new install now reports at Balanced** (high + medium) rather than
  every band. A first scan full of weak guesses reads as noise and teaches the user
  to ignore the app; the medium band still carries real PII that a high-risk-only
  pass would drop entirely. **This diverges from iOS, which defaults to High risk
  only** — a deliberate product choice, recorded in `SPEC.md` §2.8 so neither
  platform "corrects" it as drift. The levels, the wording and the migration are
  identical across platforms, so it is a default, not a behaviour fork. **No
  existing install is narrowed**: the default is the last branch of the migration
  ladder, so anyone who has stored a level, ever touched the old toggle, or
  completed a scan reaches an earlier branch and keeps what they had.
- **Android: "Hide low-confidence findings" is now a three-way Report setting** —
  High risk only / Balanced / Everything — matching iOS's `FindingSensitivity`
  band-for-band and string-for-string. A two-state toggle could only express two
  of the three useful answers, and the one most people want, high risk only, was
  not among them. One level also means the app never holds two overlapping
  opinions about what to show: `FileFindings.filtering(sensitivity)` replaces
  `filteringLowConfidence()` and now **counts** the low band instead of hardcoding
  it to zero, which the two-state version got away with only because it existed
  solely to remove lows. The AI overlay still applies before the band filter, so a
  medium finding the model raises to HIGH is visible at High-risk-only rather than
  filtered out before the overlay can reach it. Coverage caveats now name the
  bands actually withheld ("high-risk findings only" vs "low-confidence hidden") —
  a flat "low-confidence hidden" at the narrowest level would claim only lows were
  withheld while the medium band was gone too, which is worse than saying nothing
  because it reads as a complete disclosure.

  Upgrading cannot narrow what you were already being shown. A DataStore
  migration runs once, before the first read: a stored level wins; else the old
  toggle's value is preserved (`true` → Balanced, `false` → Everything); else a
  device that has completed a scan before keeps Everything; else nothing is
  written and the default stands. **The default is unchanged in this entry** —
  the new-install default moves separately.
- **The engine is now an ordinary pinned Go module dependency.** This repo is
  its own Go module and `mobile-shared/` imports ferret-scan's **public**
  `pkg/scan`, so `gomobile bind` runs directly on it. The build no longer clones
  a pinned engine commit into `.engine/` and copies our facade in as that
  module's `mobile` package; `.engine/`, `engine.lock` and
  `scripts/check-engine-lock.sh` are deleted, and the integrity gate is
  `go mod verify`. Upstream exposing `pkg/scan` — and then adding a match's
  surrounding text on `Finding.ContextBefore`/`ContextAfter` at our request
  (see `docs/upstream-request-pkg-scan-context.md`) — is what made this
  possible. The bound API is unchanged, so both apps were untouched.
- **Privacy Policy (both platforms) now describes the shipped build.** It
  previously said "your data never leaves your device" and "there is no personal
  data for us to access" — true before telemetry existed, false for a build with
  an App ID. It now states the scanning promise precisely (nothing a scan
  touches leaves: contents, photos, file names, folder paths, findings) and
  discloses the anonymous-statistics exception.

### Fixed

- **`THIRD-PARTY` matched an older Go closure than `go.mod` links.** Versions were
  stale (pdfcpu v0.14.0 against v0.16.4, plus mscfb, hhrutter/tiff, x/crypto, x/image,
  x/sys, x/text, go-colorable, go-isatty, go-runewidth, regenerated against engine
  v2.6.1), `go.yaml.in/yaml/v3` and `xdg-go/stringprep` were linked but missing, and
  `hhrutter/pkcs7`, `hhrutter/lzw`, `pkg/errors` and `gopkg.in/yaml.v2` were listed
  although `go list -deps ./mobile-shared` no longer reaches them. Fixed; the new
  check keeps it from drifting again.
- **Docs still described the retired `engine.lock` build.** `SPEC.md` (repo layout,
  build, Go test instructions), `CONTRIBUTING.md` (engine bump procedure: `go.mod`
  plus the pre-commit `rev:` and `additional_dependencies` pin plus `EngineVersion.swift`
  on both platforms) and a comment in `ios/project.yml` now describe the go.mod pin.
  `README.md` now says Go 1.27, no longer advises `gomobile@latest`, lists the
  pre-commit hooks that exist (Gitleaks and Semgrep were never configured), explains
  that external contributors must skip the `ferret-scan` hook (it needs the gitignored
  `.devsecops/ferret-scan.yaml`), adds macOS to Layout and prerequisites, and gains an
  "Unsigned, untrusted builds" section.

- **The iOS UI gate is robust to a slow CI runner — suite-wide, not one test at a time.**
  #86's own run failed a *different* test, `AllFindingsUITests.testSearchNarrowsFindings`,
  and the history showed four distinct flaky tests. They were one class: fixed budgets
  around engine work whose duration CI does not control. Every seed hook (`-seedLarge`,
  `-seedDemo`, `-seedPhotos`, `-autoScan`, `-openAllFindings`, `-openDashboard`…) runs a real
  scan in detached tasks that XCUITest's launch-idle does not wait for, and on CI one file
  has taken ~30s and a `-seedLarge` scan more than 70s.

  **The test fixes** separate the *precondition* (the seeded scan finished and the screen
  opened — waited for patiently, 120–180s) from the *behaviour* (keeps its original short
  budget, so a regression still fails fast and slowness can no longer read as one). Also:
  sleep-then-sample checks became `waitForNonExistence`/`waitForHittable`; ambiguous
  `app.buttons["Done"]` / `"More options"` taps are scoped to the owning navigation bar;
  a Photo Scan test that swiped from mid-screen, and so could drag closed the very sheet it
  asserts survives, now swipes the share sheet; a navigation assertion that could pass
  **without navigating** (the root list's banner renders the same "2 findings") now asserts
  the detail's own nav bar; a reveal/hide race and a reveal retry that could re-hide a
  late-landing value were closed; pass-path accessibility-tree enumerations (one round-trip
  per element) moved into failure messages. Two review walks with no product assertions —
  one burned ~213s every run for a guaranteed skip — now run only with
  `FERRET_WALKTHROUGH=1`. Local suite time 547s → 359s.

  **Proof:** a temporary mutation delaying each file's scan by 2s (≈80s for `-seedLarge`)
  reproduced the CI failure exactly on the old code — both AllFindings tests failed with
  "All Findings did not open grouped by confidence", DashboardDrillIn with "Dashboard did not
  open" — and the new code passed all six affected tests under it. Full iOS UI suite green
  (25, 0 failures, the 2 gated walks skipped); iOS and macOS unit suites green.

  **CI** (`tests-apple.yml`): the simulator cold-booted *inside* the test session — in the
  failing run the runner took 47s to install and 77s to launch, and the first test started
  3m35s in, so the alphabetically-first AllFindings tests met a starved simulator. It is now
  booted right after checkout (`simctl bootstatus -b`), so the boot tail overlaps the build,
  with an idempotent guard before the tests. The device is picked on the runtime matching
  the iphonesimulator SDK (never a newer one): "first iPhone listed" was the **oldest**
  runtime, iOS 26.2 against the 26.5 SDK, where a 157s main-thread stall in the export
  hand-off was recorded. The log filter is `grep --line-buffered`, so test lines stop
  arriving all stamped with the job's final second.

  **App (DEBUG only):** the "no notification prompt under XCUITest" guard never worked on
  iOS — it checked `XCTestConfigurationFilePath`, which is set in the test *runner*, not in an
  app launched by `XCUIApplication`. The prompt came up on every fresh simulator, left the
  scene inactive until the first tap, and was then dismissed by XCUITest tapping **"Allow"**
  (seen in the CI xcresult). Every UI launch now goes through `makeAppUnderTest()`, which
  sets `FERRET_UI_TESTING=1` in the launch environment (an environment variable survives
  tests assigning `launchArguments` wholesale); both shells check it. Verified: a fresh
  install shows no prompt.
- **The iOS UI gate no longer flakes on the seeded photo scan.**
  `PhotoResultsRoutingUITests` failed on `main` (run 35657003196) with the Dashboard and
  the photo sheet both still presented after the unwind — and the xcresult showed the
  unwind had tapped **nothing**: it sampled the stack 2s after launch, found one covered
  "Done", and its `guard … else { break }` exited. The cause is in how `-seedPhotos`
  builds its stack: the sheet's `onAppear` starts a real engine scan in a **detached
  task**, and only its completion presents the Dashboard. XCUITest's launch-idle waits on
  the main run loop and animations, not background tasks, so on a slower runner
  `launch()` returns before the Dashboard exists and the unwind races it.

  Reproduced locally by delaying the seed's completion 3s (a temporary DEBUG-only
  mutation): **both** tests using the loop failed — the sibling
  `testPhotoRowInFilesModeOpensItsDetail`, which flaked on #77, has the identical loop —
  here via the mirror failure, tapping the sheet's Done before the results landed. With
  the fix, both pass under the same mutation, and the full iOS UI suite is green at normal
  timing. The shared `unwindSeededPhotoScan` helper waits for the seed's LAST
  presentation, dismisses each layer through its own navigation bar's Done (ending the
  "which of two Done buttons" guess), and waits for each bar to be gone. The row-opens
  assertion in the sibling test now waits for All Findings to disappear instead of
  checking once after a fixed 2s sleep, which could not tell "did not navigate" from
  "has not navigated yet".
- **`pre-commit` failed repo-wide on a clean tree (#69), for two unrelated reasons.**
  The ASH half was one missing entry in `.ash/.ash.yaml`. The `ferret-scan` half was a
  **detector change in the scanner itself**: v2.4.3 reports `API_KEY_OR_SECRET` at up to
  100% confidence on the *identifiers* `token` and `session`, so ordinary declarations
  blocked every commit — `val token = ++counter` (a clipboard-ownership counter),
  `val session = UUID.randomUUID().toString()` (a fresh random id), and Apple's own
  `connectingSceneSession: UISceneSession` delegate parameter. The same files scan clean
  under v2.3.1.

  All 17 findings were verified false positives by reading each cited line, then
  suppressed with a per-entry reason naming the construct. The 87 auto-generated rules
  already in the file were reviewed the same way and enabled: dates read as birthdates
  (`7/14/30` reminder intervals, release dates), the 17-character identifier
  `scanExtractedText` read as a VIN, test counts ("71 unit tests green") read as street
  addresses, Semgrep rule ids (`p/swift`) read as a person's name, AWS's published
  documentation example key inside comments explaining that it is one, and
  `.devsecops/ferret-scan.yaml` matching **its own trade-secret regexes**.

  Suppression reasons are written to avoid quoting the values they describe — a first
  attempt that named the example key literally made the suppression file itself report
  23 new findings.

  Note for whoever owns this: the hook's `rev:` pins the *repo tag*, not the scanner —
  the pip package fetches a binary at install time, which is how v2.4.3 came to run
  while the config said v2.3.2. `rev:` is now v2.4.3 so the two agree, but **bumping it
  does not pin the binary**; `additional_dependencies: ["ferret-scan==2.4.3"]` is what
  would. Content-hash suppressions do not protect against a detector change either, and
  44 of the 182 rules are already dead weight from earlier line shifts. No CI workflow
  runs `pre-commit` or ASH, which is why this broke unnoticed.

- **Android: Home, Insights and the home-screen widget contradicted the Dashboard
  about the same scan.** Measured on a real scan of your sample files: Home read
  "128 findings · H 65 M 9 L 54" while the Dashboard read "74" — the difference being
  exactly the 54 low-confidence findings the Balanced default withholds. Persisted
  records store findings **unfiltered** on purpose, so that widening the Report level
  later needs no rescan; the bug was displaying them unfiltered. Every surface that
  renders a recorded count now narrows it to the reported bands: both Home risk cards,
  the Recent Scans rows, the Insights Active-Findings tile, the history period headers
  and rows, the scan-detail totals and pills, and the widget. Filtering by band is
  exact rather than approximate — a record's `totalFindings` is
  `highCount + mediumCount + lowCount` by construction, and a sensitivity level is
  itself defined as a set of bands.

  The widget needed its own route: it renders in a **separate process**, where the
  app's DataStore is not readable (Preferences DataStore is explicitly not
  multi-process safe), so the level is written to a one-line file beside the history
  and read from there. Absent or unreadable means *everything*, which over-reports
  rather than under-reports.
- **Android: backgrounding the app during a scan made readable files report as
  unreadable.** The `ON_STOP` privacy wipe calls `clearMirror()` — a recursive delete
  — from the main thread with no lock, while the scan loop holds `importLock` and
  does materialize → scan → delete inside one `withContext(IO)`. A background
  transition landing between the copy and the engine call deleted the file out from
  under the engine, so the app reported "could not read" for a file it had made
  unreadable itself. The wipe is now skipped while an import or scan is in flight,
  which does not weaken it: the loop deletes each mirrored file immediately after
  scanning it, so peak on-disk plaintext during a scan is about one file — the
  documented reason the loop is per-file — and launch purges the whole scratch
  directory anyway, so nothing survives to the next session even after a mid-scan
  kill. Waiting on `importLock` instead would have been worse: it is held for the
  entire scan, so the wipe would be deferred for minutes on a large folder.
- **Android: a photo the app could not read was reported as a photo with no text
  in it.** `recognize()` returned a bare `String?`, and `null` already meant three
  different things — the image would not decode, ML Kit's recognizer failed, or the
  photo genuinely had no text. They were all counted as "with no text", so a
  full-resolution decode failure (commonly an `OutOfMemoryError`) was shown to the
  user as a fact about the photo's *contents* rather than as a hole in the scan's
  coverage. The outcome is now decided inside `recognize`, where the three causes are
  still distinguishable, and the summary names each as itself: "read, nothing in
  them" / "couldn't be read" / "couldn't be scanned".

  Two more holes closed with it. A photo whose text was extracted but whose **engine
  call failed** was previously counted as scanned and then silently produced nothing;
  it now has its own bucket, and deliberately not the `(ff?.findingCount ?: 0) == 0`
  spelling, which would have turned an engine failure into a clean photo.
  **Cancellation was swallowed** by `runCatching`, which catches `Throwable` — so a
  stop landing inside the OCR was counted as a photo that had been read and found
  empty, attributing a coverage hole to a read result the app never observed. Every
  requested photo now falls into exactly one of five outcomes, asserted as an
  identity, and a clean claim discloses any photo it could not check.
- **Android: a finding that was cleaned up and came back was never reported as
  new.** The "new since last scan" delta compared against every signature ever seen
  in that location, so once a signature was recorded it could never be new again: a
  secret you deleted and then re-introduced showed up as nothing at all, the delta
  stayed flat and the reminder never fired. It now compares against that location's
  **previous scan**, which also makes "new" and "cleared up" two directions of one
  comparison that can never disagree about which scan they are relative to.
- **Android: a clean photo re-scan never superseded the old one.** `PhotoScanner`
  only returns photos that had findings, so a clean pass produced an empty map — and
  the record was skipped as "nothing to store". The stale, worse photo record stayed
  the only one for that location, so deleting the flagged screenshots and re-scanning
  showed a clean screen while Insights, Home and the home-screen widget went on
  reporting the old findings indefinitely. The real precondition is that at least one
  photo was actually read.
- **Android: the file-detail caveat showed an internal filesystem path, and the
  exported PDF carried it too.** `mobile-shared/scan.go` has forwarded the engine's
  per-file `notExamined` disclosure all along; Android dropped it at the JSON
  boundary and rendered the whole-run prose line instead. Measured from the facade,
  that line is `cannot parse: /data/…/no_backup/scan-import/<uuid>/payroll.docx: Text
  Extractor: no text extracted from .docx…` — an absolute path inside the app's own
  scratch directory plus engine-internal vocabulary, on the screen a user trusts
  most. The structured cause is now decoded (cause only: `detail` is engine
  vocabulary and `path` is the scratch copy, so neither is decoded at all, which is
  a stronger guarantee than remembering not to render them) and mapped to a plain
  sentence per cause. One case gets the OPPOSITE of the generic caveat: "no body
  text (metadata still scanned)" means the file's details were checked and may have
  produced the findings shown right above it, a distinction the `incomplete` boolean
  could not express. Android maps all seven causes the engine documents at v2.4.1 —
  **iOS is missing "not a regular file"**, which falls through to its generic
  fallback there.
- **Android: an exported report could still claim clean over a file whose scan
  failed.** The report collected its "not fully read" list by testing `incomplete`
  alone, but a file whose scan errors arrives with a non-empty error and
  `incomplete = false` — so it was left out of the list, and because the clean claim
  is gated on that list being empty, the PDF printed "No sensitive data found." over
  a folder where a scan had failed. Same false-clean class as the on-screen
  surfaces, one layer along. `FileFindings.notFullyExamined` also consults the
  engine's stated causes now, so a file the engine says it did not examine can never
  be counted clean even if `incomplete` is unset.
- **Android: the photo scan could not be stopped, and stopping it destroyed
  everything it had found.** OCR over a library is minutes, and results were handed
  back only on return — so the only way out, navigating away (which cancels the
  composition scope), threw away every finding already produced. The user was
  punished for stopping. There is now a Cancel button under the progress bar, Back
  while scanning stops the scan instead of leaving, the scan checks for cancellation
  before each photo's work rather than after it, and results are published photo by
  photo so stopping keeps all of them. A stopped photo scan says so and is not
  recorded to Insights — the same rule folder scans follow.
- **Android: a photo reveal could show one finding's plaintext on another
  finding's row.** The revealed list is matched positionally against the masked one,
  and both were filtered against the *live* Report level. Widen the level between
  scan and reveal and the revealed list is longer than the displayed one, so raw
  values landed on the wrong rows; narrow it and reveals silently did nothing. The
  scanner now keeps every confidence band, the level is captured once when the scan
  starts, and filtering happens at display — so both lists always describe the same
  set. Recording is unfiltered too, so a narrowed level is no longer baked
  permanently into the Insights record; widening it later needs no re-OCR of the
  library. (`PhotoResult` also stops retaining the picked photo's `Uri`, which was
  stored but never read.)
- **Android: five surfaces printed a green clean verdict over data the app had not
  looked at.** A clean claim has two independent halves — was the whole file
  actually read, and which confidence bands were reported — and every surface
  spelled its own version of the first one inline, so fixing one left the others
  lying. `FileFindings.isVerifiedClean` / `notFullyExamined` are now the single
  definition, and a test fails if any surface goes back to inferring "clean" from a
  bare zero-findings test. Consequences: `cleanFiles` was
  `documents.size - filesWithHits`, which made "clean" mean "everything that isn't
  a hit" — so a folder of undecodable documents produced a Dashboard reading "12
  clean"; it is counted now, and File Health grew a fifth amber tier ("N not fully
  examined") carved out of the green one. The "Clean only" filter admitted exactly
  the files whose contents are unknown, and its own doc comment defined clean
  wrongly, which is why the code matched it. Both file rows printed a green
  "Clean" chip on zero findings alone; they now have a third state. The scan bar's
  zero-findings verdict is three-way in precedence order (stopped → files not
  fully examined → the level's own headline), the file detail's seal comes from
  `perFileCleanHeadline` instead of a literal, the exported PDF/CSV carry the
  level and the full scope caveat (the CSV as a row, since a CSV gets filtered and
  re-shared away from any covering note), and the All Results empty state names
  the withheld bands because that screen has no coverage footnote of its own. The
  home-screen widget no longer says "No sensitive data found" at all: its
  persisted snapshot carries no sensitivity level, so it cannot qualify that
  claim, and a home-screen assertion is seen far more often than the screen that
  could — it now says "No findings recorded", which is what the snapshot actually
  knows. (iOS's widget never made the claim either.)
- **Android: a scan you stopped was announced as one that finished.** Cancelling
  keeps the partial results on purpose, so `findingsByPath` stayed non-empty and
  `hasScanned` stayed true — and every completion surface reads `hasScanned`. The
  result: "Scan complete — no sensitive data found", the green **No sensitive data
  found** on the results bar, an **All Clear** gauge sweep on the Dashboard, an
  auto-jump to that Dashboard, and an exported PDF printing the clean claim in a
  document that outlives the screen. Stopping during *enumeration* was worse: the
  empty file list stated that the folder held nothing scannable, about a folder
  that was never finished being read — and offered no way to retry, because the
  scan bar hides itself when there are no documents. `ScanUiState.wasCancelled`
  is now the discriminator all of them consult. Findings a stopped scan did
  produce are real and are kept (only high-risk levels stand; a zero-findings
  result is downgraded to *not scanned*, because unreached files are unknown, not
  clean), and the flag is cleared both when a new run starts and when one
  finishes — so a cancel landing in the last unsuspended moment of a scan cannot
  caveat complete results.
- **Insights: All-Time Total could read LOWER than Active Findings** (measured 131 vs
  90 on a real 6-file scan). `FindingSignature`'s identity is value-blind — `masked`
  erases a value's characters — so several *different* values of the same shape on the
  same line collapsed into one signature. Active sums raw per-scan totals while
  all-time counts distinct signatures, so the two contradicted each other on adjacent
  tiles. The same root cause also made **"New (Last Scan)" miss a genuinely new value**
  landing on an already-flagged line, so the delta stayed flat and the reminder never
  fired. Fixed with a per-group `occurrence` index in the signature; legacy history
  decodes as occurrence 0 (its original identity), so nothing is lost or re-counted,
  though records written earlier keep their understated counts. **iOS had the identical
  structure** and was fixed later with the same `occurrence` index (see
  `InsightsDeltaTests.swift`).
- **Android: the minified release build crashed on launch.** R8 stripped the
  no-arg constructor of Room's generated `WorkDatabase_Impl`, which WorkManager
  instantiates reflectively from a `ContentProvider`, so the process died before
  rendering a frame. Invisible to debug builds (not minified), unit tests, and
  `lintVitalRelease` — the artifact builds correctly, it just cannot start.
- **Android: Deep-scan grant was read once and cached.** `All files access` is
  granted in the *system Settings app*, so returning to the app triggered no
  recomposition and the stale pre-grant value stuck: Quick Scan kept falling
  back to the SAF picker and Settings kept reading "not granted". The grant is
  now live state refreshed on resume.
- **Android: the Downloads tile was a dead end.** Android 11+ refuses a SAF tree
  grant on the Downloads root, so the tile opened a picker the OS would always
  reject. It now explains the limit and offers Deep scan or a subfolder pick.
- **Android: `POST_NOTIFICATIONS` was missing from the manifest**, so the scan
  reminder could never fire on Android 13+ (requesting an undeclared permission
  returns DENIED with no dialog). Lost in an earlier merge; a test now guards it.

### Added (earlier in this cycle)

- **iOS: About / More section in Settings** — Terms & Conditions and Privacy
  Policy (in-app text, no hosted URLs), an open-source Licenses/acknowledgements
  screen, the app Version, and a "Share the app" action, plus a "Made with"
  footer. Privacy/Terms/Licenses ship in the binary and work offline, matching
  the on-device model; Share sends a text blurb (no App Store link yet).
- **iOS: display support for 6 new engine validators** — Bank Accounts
  (IBAN / routing / SWIFT-BIC / account numbers), Dates of Birth, Driver's
  Licenses, Medical IDs (insurance member / MRN / Medicare / NPI / DEA),
  One-Time Codes (2FA / OTP secrets / otpauth URIs / recovery codes), and
  Physical Addresses (street / PO box / rural / military). The upstream
  ferret-scan engine grew from 13 to 19 validators; the app learns the set at
  runtime from the engine, so these scan automatically once built against the
  new engine — this adds their friendly Settings labels, icons, and
  finding-type names, plus a test guaranteeing every engine validator has
  curated metadata.
- **iOS: on-device AI second opinion over engine findings (iOS 26+).**
  "Double-check with AI" asks Apple's on-device Foundation Models for a second
  opinion on flagged values (folder scans and photo scans). Advisory and
  **raise-only**: it may only _raise_ a finding's _displayed_ confidence for a
  clearly high-risk value (never lower it); when it suspects test/placeholder
  data it shows an advisory "AI suspects test" flag without changing the band.
  It never creates or hides findings, and the engine's original result is always
  kept and shown. Each value is judged in its own model call (per-item, not a
  batch); a call that fails or abstains is shown honestly as "not checked"
  (never silently cleared) with a Retry. Up-ranks flow into the dashboard and
  persisted Insights, with per-finding and per-scan/photo Undo. Capability-gated
  at runtime (OS + device + setting); untrusted values are sanitized and fenced
  against prompt injection; everything stays on-device.
- **iOS: photo / screenshot OCR scan.** Pick photos, extract text on-device
  (Vision), and scan it with the engine — same masked-by-default, reveal,
  dashboard, and Insights treatment as folder scans.
- **iOS: 3-tab Home shell** (Home / Scan / Insights) with threat status,
  quick actions, and recent-scan history.
- **iOS: AV-style Dashboard** — threat gauge, drillable stat tiles, breakdown
  by type, filtered file lists — and **persistent Insights** with deduplicated
  cross-scan history, current-exposure summary, risk trend chart, selectable
  All-Time Breakdown (Type / Risk / Location), and grouped scan history.
- **Android: Dashboard + persistent Insights** at feature parity with iOS,
  including auto-open Dashboard after scan and a deep-linked, filterable
  All Results screen.
- **iOS: scan report export (PDF/CSV, no raw values), app-icon badge,
  scan reminders, home-screen widget, delta banner on re-scan,
  pull-to-refresh, quick actions, last-scanned timestamp.**
- **"Remember last folder" opt-in setting** on both platforms (privacy-first:
  off by default, security-scoped bookmark / persisted grant).
- **Clipboard privacy:** copied values honor a configurable auto-clear
  interval (pasteboard expiry on iOS).
- **Pre-commit scanning** (secret detection + mobile SAST) for the repo itself.
- **engine.lock integrity guard** (`scripts/check-engine-lock.sh`, both platforms).
  The engine pin now carries a human-readable `# Engine version: vN.N.N` comment
  alongside the 40-hex SHA, and the guard enforces they can't drift: it validates
  the SHA is well-formed, requires the version comment, and (online, best-effort)
  cross-checks that the upstream tag resolves to exactly the pinned SHA. Wired into
  `bind.sh` (when building the committed pin), a new `verify` target on both
  `Makefile.ios`/`Makefile.android` (gating `framework`/`project`/`aar`), and the
  iOS Xcode "Inject Engine SHA" preBuildScript. Set `SKIP_ENGINE_REMOTE_CHECK=1`
  for hermetic/offline builds.
- **iOS: `-seedPhotos` DEBUG launch hook** — presents the Photo Scan sheet and
  injects genuine scanned results (real engine over canned OCR text) so the photo
  flow can be UI-tested despite the out-of-process system PhotosPicker
  (`PhotoScanUITests`). DEBUG-only; compiled out of Release.

- **iOS: scan session caching.** Re-scanning the same photos skips the OCR
  pass (cached per image-bytes hash), and already-judged findings skip the
  on-device AI model on every scan surface — folder and photo alike — via a
  content-keyed cache built into the verify pipeline (identical content ⇒
  cached verdict; changed content ⇒ fresh run; an explicit Re-check always
  re-runs). Caches are in-memory only, never persisted, wiped on backgrounding
  and memory pressure.

- **iOS: anonymous usage telemetry (TelemetryDeck).** Event names and coarse
  bucketed counts only, routed through a typed choke point that cannot carry
  content (no free-form strings — file names, paths, values, and error
  messages are inexpressible). Counts use two bucket tiers — a fine
  behavioral tier (files/photos, exact 0–5 up through large-folder ranges) and
  a conservative sensitive tier (findings/high-risk), both with an unbounded
  catch-all so no exact count escapes. The per-install user identifier is
  salted (app-specific, stable, never transmitted). Metrics: activation
  (first-launch/first-scan), finding-band mix (high/medium/low), AI impact
  (up/down/unchanged rank counts + why AI is/isn't available), scan duration,
  strongest confidence band, coarse file-type presence (image/pdf/doc/
  spreadsheet/code — presence only, never per-type counts), detection breadth
  (a bucketed count of how many distinct validators fired — never which, so the
  set of sensitive-data categories a device holds is never disclosed), and a
  coarse detectors-enabled fraction (config posture, never the exact toggle
  combination). Dormant
  unless a build injects an App ID — which is kept out of version control via a
  gitignored local xcconfig; DEBUG builds use test mode; tests never send. No IP
  storage, no cross-app tracking. Settings shows a disclosure row.

- **Scan-honesty guards (both platforms; Android parity).** A scan never
  misrepresents its own coverage: (a) if every detector is disabled the scan is
  refused with a clear "No detectors enabled" prompt to Settings, instead of
  silently running all detectors (the engine treats an empty detector list as
  "run all"); (b) a **"Save scan history" opt-out** (default on) that, when off,
  writes nothing to Insights/history — independent of anonymous usage stats;
  (c) a **coverage caveat** ("Scanned with N of M detectors · low-confidence
  hidden", N/M from the live engine list) shown under the verdict on the results
  banner and dashboard so a narrowed scan never reads as full; (d) **fail-loud
  partial results** — a file that can't be read/decoded is surfaced as skipped
  ("Could not be read") with a "results are partial" banner, never silently
  counted as clean.

### Changed

- **iOS: internal reuse/modularization refactor** — shared correctness-critical
  key helpers (`FindingSignature.bandKey`, `Finding.qualifiedID`), one at-rest
  hardening helper for scratch files, shared UI components
  (`AIDoubleCheckRow`, `StatTile`, badges, `FindingRow`), a `Components/` +
  `Utilities/` file structure, and cross-target types (`ThreatLevel`,
  finding-type names) consolidated into `Shared/` so the widget can no longer
  drift from the app.
- **Android: navigation migrated to navigation-compose**; Material 3 feedback
  and component polish; accessibility sweep (contrast, semantics, touch
  targets, announcements); trust-communication improvements.
- **Standalone repo layout:** the ferret-scan Go engine is a compile-time
  pinned upstream dependency — no vendored engine sources.
- **Engine pin bumped to ferret-scan v2.1.2** (`engine.lock`) — brings the
  consumer-PII validators (bank account, DOB, driver's license, medical ID,
  OTP, physical address) upstream instead of as local asks.
- **iOS: reveal is per-entry, and All Findings acts inline.** Reveal (and the
  AI second opinion) is now per-finding rather than per-file, on both the
  file-detail screen and the All Findings browser — which now expands a finding
  in place (with Reveal All / Hide All) instead of drilling into a near-identical
  per-file screen. The AI check is scoped to the findings you actually revealed.

### Fixed

- **iOS: AI/Insights consistency** — AI adjustments on one file no longer
  overwrite a whole folder's Insights record; masking/backgrounding no longer
  silently reverts AI-adjusted history (only an explicit Undo does); stale AI
  verdicts are cleared when scan results are replaced.
- **iOS: reveal race** — a reveal that completes after the app backgrounds no
  longer retains raw values in memory while suspended.
- **iOS: "tap the eye twice" reveal bug** — a finding's identity embedded the
  engine's non-deterministic match-emission order, so an async reveal re-scan
  could change a revealed row's id and revert it to masked. Fixed at the Go
  boundary (`mobile-shared/scan.go` now stable-sorts matches by
  line/type/validator/masked), so identities are stable across a reveal — which
  also keeps AI-verdict overlays correctly matched.
- **iOS: widget data sharing and badge lifecycle**; widget visuals.
- **iOS: privacy-hardening parity with Android** (screen-capture covers,
  re-mask on background, scratch-file cleanup).
- **Android: remember-last-folder permission-grant leak** (with matching iOS
  lifecycle fix); verdict copy no longer overstates what a scan knows.
- **Build tooling: silent abort on a corrupt `engine.lock`** (both platforms) —
  with an empty or comments-only lock, the SHA parse in `bind.sh` /
  `check-engine-lock.sh` matched nothing and, under `set -euo pipefail`, aborted
  the script at the assignment with **zero output** before the actionable
  "must be a 40-hex SHA" error could print. The build still failed safely, but
  message-less; a trailing `|| true` on the command substitution now lets the
  well-formedness check emit the real diagnostic.

### Security

- Security-data lifecycle hardening on both platforms: materialized scratch
  copies are encrypted at rest (complete file protection), excluded from
  backups, and deleted immediately after scanning; revealed values live in
  memory only and are wiped on mask/background/leave.
- Values sent to the on-device AI model are treated as untrusted: sanitized
  (control characters stripped, length-capped) and fenced in the prompt
  against prompt injection; the engine's result is always preserved so an
  injection can never fabricate or hide a finding.

[Unreleased]: https://github.com/awslabs/ferret-scan-mobile/compare/v0.8.0...HEAD
[0.8.0]: https://github.com/awslabs/ferret-scan-mobile/releases/tag/v0.8.0
[0.7.0]: https://github.com/awslabs/ferret-scan-mobile/releases/tag/v0.7.0
[0.6.0]: https://github.com/awslabs/ferret-scan-mobile/releases/tag/v0.6.0
[0.5.0]: https://github.com/awslabs/ferret-scan-mobile/releases/tag/v0.5.0
[0.4.0]: https://github.com/awslabs/ferret-scan-mobile/releases/tag/v0.4.0
[0.3.0]: https://github.com/awslabs/ferret-scan-mobile/releases/tag/v0.3.0
[0.2.0]: https://github.com/awslabs/ferret-scan-mobile/releases/tag/v0.2.0
