### Changed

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
