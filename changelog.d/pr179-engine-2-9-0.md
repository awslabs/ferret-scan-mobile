### Changed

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
