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
