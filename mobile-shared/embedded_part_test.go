// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"archive/zip"
	"bytes"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/awslabs/ferret-scan/v2/pkg/scan"
)

// A finding inside a file embedded in the scanned file says which file that is.
//
// A Word, PowerPoint or Excel file is a ZIP archive, and the pictures placed in it are
// stored whole, with their own metadata. The engine reads that metadata and reports it
// as findings of the document: a GPS position, a camera owner's name. Until this field
// existed the apps listed those rows beside the document's own, under a line number
// that is a position in the picture's metadata and not a line of the document, so
// nothing said the position came from a picture (measured on a Word file holding one
// geotagged JPEG: 7 of its 11 rows came from the picture).
//
// The engine already knows the part: it attributes the metadata validator's findings to
// "report.docx -> image1.jpg" in scan.Finding.Filename. The facade dropped that. These
// tests pin that it is forwarded, and the four things the apps rely on when they show it:
// a file's own findings carry no part, the name is bounded, a file with an arrow in its
// own name is not mistaken for a part, and the same value in two parts keeps one order.
//
// Every value in the fixtures is made up. The position is the Space Needle, a public
// landmark.

// exifJPEG returns the smallest JPEG wrapper around an Exif block that stores an Artist
// and a GPS position: the start marker, one APP1 segment, the end marker. It holds no
// picture. The engine reads the Exif block of an embedded picture and nothing else.
func exifJPEG(artist string) []byte {
	le := binary.LittleEndian
	u16 := func(v uint16) []byte { return le.AppendUint16(nil, v) }
	u32 := func(v uint32) []byte { return le.AppendUint32(nil, v) }
	entry := func(tag, typ uint16, count uint32, value []byte) []byte {
		out := append(append(u16(tag), u16(typ)...), u32(count)...)
		return append(out, append(value, make([]byte, 4-len(value))...)...)
	}
	rational := func(pairs ...uint32) []byte {
		var out []byte
		for _, p := range pairs {
			out = append(out, u32(p)...)
		}
		return out
	}

	name := append([]byte(artist), 0)
	if len(name)%2 == 1 {
		name = append(name, 0) // values start on an even offset
	}
	const (
		ifd0   = 8
		nameAt = ifd0 + 2 + 2*12 + 4 // after IFD0: count, two entries, next-IFD offset
	)
	gpsAt := uint32(nameAt + len(name))
	latAt := gpsAt + 2 + 4*12 + 4 // after the GPS IFD: count, four entries, next-IFD offset
	lonAt := latAt + 24

	tiff := append([]byte("II*\x00"), u32(ifd0)...)
	// IFD0: Artist (0x013B, ASCII) and the pointer to the GPS IFD (0x8825, LONG).
	tiff = append(tiff, u16(2)...)
	tiff = append(tiff, entry(0x013B, 2, uint32(len(artist)+1), u32(nameAt))...)
	tiff = append(tiff, entry(0x8825, 4, 1, u32(gpsAt))...)
	tiff = append(tiff, u32(0)...)
	tiff = append(tiff, name...)
	// GPS IFD: 47 deg 37' 13.80" N, 122 deg 20' 57.48" W, which is 47.6205, -122.3493.
	tiff = append(tiff, u16(4)...)
	tiff = append(tiff, entry(0x0001, 2, 2, []byte("N\x00"))...)
	tiff = append(tiff, entry(0x0002, 5, 3, u32(latAt))...)
	tiff = append(tiff, entry(0x0003, 2, 2, []byte("W\x00"))...)
	tiff = append(tiff, entry(0x0004, 5, 3, u32(lonAt))...)
	tiff = append(tiff, u32(0)...)
	tiff = append(tiff, rational(47, 1, 37, 1, 1380, 100)...)
	tiff = append(tiff, rational(122, 1, 20, 1, 5748, 100)...)

	app1 := append([]byte("Exif\x00\x00"), tiff...)
	jpeg := []byte{0xFF, 0xD8, 0xFF, 0xE1}
	jpeg = binary.BigEndian.AppendUint16(jpeg, uint16(len(app1)+2))
	jpeg = append(jpeg, app1...)
	return append(jpeg, 0xFF, 0xD9)
}

// wordFile writes a Word file whose body is one paragraph holding body, with each of
// parts stored in it under its archive name ("word/media/image1.jpg").
func wordFile(t *testing.T, path, body string, parts map[string][]byte) {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	add := func(name string, data []byte) {
		w, err := zw.Create(name)
		if err != nil {
			t.Fatalf("zip %s: %v", name, err)
		}
		if _, err := w.Write(data); err != nil {
			t.Fatalf("zip %s: %v", name, err)
		}
	}
	add("[Content_Types].xml", []byte(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?>`+
		`<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">`+
		`<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>`+
		`<Default Extension="xml" ContentType="application/xml"/>`+
		`<Default Extension="jpg" ContentType="image/jpeg"/>`+
		`<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>`+
		`</Types>`))
	add("_rels/.rels", []byte(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?>`+
		`<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">`+
		`<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>`+
		`</Relationships>`))
	add("word/document.xml", []byte(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?>`+
		`<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">`+
		`<w:body><w:p><w:r><w:t>`+body+`</w:t></w:r></w:p></w:body></w:document>`))
	for name, data := range parts {
		add(name, data)
	}
	if err := zw.Close(); err != nil {
		t.Fatalf("zip close: %v", err)
	}
	if err := os.WriteFile(path, buf.Bytes(), 0o600); err != nil {
		t.Fatalf("writing %s: %v", path, err)
	}
}

// scanOne scans one file through the facade and returns its result.
func scanOne(t *testing.T, path string, showMatch bool) fileResult {
	t.Helper()
	req, _ := json.Marshal(scanRequest{Paths: []string{path}, ShowMatch: showMatch})
	resp := decodeScan(t, ScanDocuments(string(req)))
	if resp.Error != "" {
		t.Fatalf("scan error: %s", resp.Error)
	}
	if len(resp.Results) != 1 {
		t.Fatalf("got %d results, want 1", len(resp.Results))
	}
	if e := resp.Results[0].Error; e != "" {
		t.Fatalf("file error: %s", e)
	}
	return resp.Results[0]
}

// The wire contract: the key the apps decode, present and empty for a finding in the
// file itself. Asserted on the tag, as incompleteReason is, because a silent rename is
// the regression that would leave both apps showing nothing.
func TestEmbeddedPartIsCarriedInTheJSONContract(t *testing.T) {
	inPart, err := json.Marshal(finding{EmbeddedPart: "image1.jpg"})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(inPart), `"embeddedPart":"image1.jpg"`) {
		t.Fatalf("missing or renamed embeddedPart key; got %s", inPart)
	}
	own, _ := json.Marshal(finding{})
	if !strings.Contains(string(own), `"embeddedPart":""`) {
		t.Fatalf("a finding in the file itself should carry an empty embeddedPart; got %s", own)
	}
}

// The name comes off the engine's source label, and only off a label for the file that
// was asked for.
func TestEmbeddedPartName(t *testing.T) {
	long := strings.Repeat("a", 300)
	accented := strings.Repeat("é", 200) // two bytes each: the cut must fall between runes
	exact := strings.Repeat("b", maxEmbeddedPartRunes)
	for _, tc := range []struct {
		name, filename, path, want string
	}{
		{"the file's own finding carries its path", "/d/report.docx", "/d/report.docx", ""},
		{"a part of the file", "report.docx -> image1.jpg", "/d/report.docx", "image1.jpg"},
		{"an attached document", "report.docx -> attachment.docx", "/d/report.docx", "attachment.docx"},
		{"a relative path", "report.docx -> image1.jpg", "report.docx", "image1.jpg"},
		// A file may have the arrow in its own name. Its own findings are not a part...
		{"arrow in the file's own name", "/d/a -> b.docx", "/d/a -> b.docx", ""},
		{"arrow in the file's own name, relative", "a -> b.docx", "a -> b.docx", ""},
		// ...and its parts still are.
		{"a part of a file with an arrow in its name", "a -> b.docx -> image1.jpg", "/d/a -> b.docx", "image1.jpg"},
		{"arrow in the part's name", "report.docx -> a -> b.jpg", "/d/report.docx", "a -> b.jpg"},
		{"a label for some other file", "other.docx -> image1.jpg", "/d/report.docx", ""},
		{"a label with no part", "report.docx -> ", "/d/report.docx", ""},
		{"no label", "", "/d/report.docx", ""},
		{"a name at the bound is kept whole", "report.docx -> " + exact, "/d/report.docx", exact},
		{"a long name is cut", "report.docx -> " + long, "/d/report.docx",
			strings.Repeat("a", maxEmbeddedPartRunes) + "…"},
		{"a long name is cut between characters", "report.docx -> " + accented, "/d/report.docx",
			strings.Repeat("é", maxEmbeddedPartRunes) + "…"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got := embeddedPartName(tc.filename, tc.path)
			if got != tc.want {
				t.Errorf("embeddedPartName(%q, %q) = %q, want %q", tc.filename, tc.path, got, tc.want)
			}
			if !utf8.ValidString(got) {
				t.Errorf("the result is not valid UTF-8: %q", got)
			}
		})
	}
}

// End to end, through the call both apps make: a Word file holding one geotagged
// picture. The picture's position names the picture; what is in the document's own
// text does not.
func TestScanDocuments_NamesTheEmbeddedPicture(t *testing.T) {
	path := filepath.Join(t.TempDir(), "report.docx")
	wordFile(t, path, "Site contact: pat.rivera@fabrikam-mail.net", map[string][]byte{
		"word/media/image1.jpg": exifJPEG("Jordan Whitfield"),
	})

	for _, showMatch := range []bool{false, true} {
		file := scanOne(t, path, showMatch)
		if file.Incomplete {
			t.Errorf("the fixture was not fully examined (showMatch=%v): %s", showMatch, file.IncompleteReason)
		}
		var gps, email *finding
		var unnamed []string // findings other validators raised from the picture's metadata
		for i := range file.Findings {
			f := &file.Findings[i]
			switch {
			case f.Type == "GPS":
				gps = f
			case f.Validator == "email":
				email = f
			case f.Validator != "metadata" && f.EmbeddedPart == "":
				unnamed = append(unnamed, f.Type)
			}
			if strings.ContainsAny(f.EmbeddedPart, "/\\") || strings.Contains(f.EmbeddedPart, " -> ") {
				t.Errorf("%s carries %q: a part name is a bare file name", f.Type, f.EmbeddedPart)
			}
		}
		if gps == nil {
			t.Fatalf("no GPS finding for a Word file that holds a geotagged picture "+
				"(showMatch=%v); findings=%+v", showMatch, file.Findings)
		}
		// Named on a masked scan too: it is which file, not what is in it.
		if gps.EmbeddedPart != "image1.jpg" {
			t.Errorf("the picture's GPS finding names %q, want \"image1.jpg\" (showMatch=%v). The "+
				"engine labels it \"report.docx -> image1.jpg\" in scan.Finding.Filename.",
				gps.EmbeddedPart, showMatch)
		}
		if email == nil {
			t.Fatalf("the address in the document's own text was not found (showMatch=%v), so "+
				"this says nothing about a file's own findings; findings=%+v", showMatch, file.Findings)
		}
		if email.EmbeddedPart != "" {
			t.Errorf("a finding in the document's own text names a part: %q", email.EmbeddedPart)
		}
		// Not asserted, because it is the engine's to change: a name or a copyright line
		// that another validator finds in the picture's metadata carries the document's
		// path, so it arrives here with no part.
		if len(unnamed) > 0 {
			t.Logf("showMatch=%v: %d finding(s) from other validators carry no part: %v",
				showMatch, len(unnamed), unnamed)
		}
	}
}

// One picture stored twice gives two findings for each of its values that agree on line,
// type, validator and value. The part is all that tells them apart, so each must name its
// own, and the order must not depend on which the engine happened to report first.
func TestScanDocuments_TheSamePictureTwiceNamesEachPart(t *testing.T) {
	path := filepath.Join(t.TempDir(), "report.docx")
	picture := exifJPEG("Jordan Whitfield")
	wordFile(t, path, "Quarterly facilities report.", map[string][]byte{
		"word/media/image1.jpg": picture,
		"word/media/image2.jpg": picture,
	})

	order := func(showMatch bool) []string {
		var keys []string
		for _, f := range scanOne(t, path, showMatch).Findings {
			keys = append(keys, fmt.Sprintf("%d|%s|%s|%s|%s", f.Line, f.Type, f.Validator, f.Masked, f.EmbeddedPart))
		}
		return keys
	}

	base := order(false)
	var gpsParts []string
	for _, f := range scanOne(t, path, false).Findings {
		if f.Type == "GPS" {
			gpsParts = append(gpsParts, f.EmbeddedPart)
		}
	}
	if len(gpsParts) != 2 || gpsParts[0] != "image1.jpg" || gpsParts[1] != "image2.jpg" {
		t.Fatalf("the two pictures' GPS findings name %q, want [image1.jpg image2.jpg] in that "+
			"order; all findings: %v", gpsParts, base)
	}
	for i := 0; i < 5; i++ {
		if got := order(false); !equalStrings(got, base) {
			t.Fatalf("masked scan %d ordered the findings differently:\n got  %v\n base %v", i, got, base)
		}
	}
	if got := order(true); !equalStrings(got, base) {
		t.Errorf("the reveal re-scan ordered the findings differently, so a row would name "+
			"the other picture once revealed:\n reveal %v\n masked %v", got, base)
	}
}

// The comparator, directly, for the pair the scan above produces. Through a scan the
// order can come out right by luck: the engine reports parts in whatever order its
// goroutines finish, and sort.SliceStable keeps that order for findings it sees as equal.
func TestFindingLess_OrdersTheSameValueInTwoParts(t *testing.T) {
	a := scan.Finding{LineNumber: 1, Type: "GPS", Validator: "metadata",
		Text: "47.620500, -122.349300", Filename: "report.docx -> image1.jpg"}
	b := a
	b.Filename = "report.docx -> image2.jpg"

	ab, ba := findingLess(a, b), findingLess(b, a)
	if ab == ba {
		t.Fatalf("findingLess does not order the same value in two parts (a<b=%v, b<a=%v), so "+
			"which part a row names depends on the engine's unpromised emission order", ab, ba)
	}
	if !ab {
		t.Error("image1.jpg must sort before image2.jpg")
	}
	if findingLess(a, a) {
		t.Error("findingLess(a, a) must be false")
	}
	// The value still outranks the part, so adding this key reordered nothing that the
	// earlier keys already ordered. Same shape as a's value, so the masks agree and the
	// raw text is the key that decides.
	first := scan.Finding{LineNumber: 1, Type: "GPS", Validator: "metadata",
		Text: "10.620500, -122.349300", Filename: "report.docx -> image9.jpg"}
	if maskValue(first.Text) != maskValue(a.Text) {
		t.Fatalf("fixture masks differ: %q vs %q", maskValue(first.Text), maskValue(a.Text))
	}
	if !findingLess(first, a) || findingLess(a, first) {
		t.Error("the raw text must outrank the source label")
	}
}
