// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"archive/zip"
	"bytes"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// A picture stored in an OpenDocument file or in a PDF is read, and a finding in it names it.
//
// Until engine v2.9.0 only a Word, PowerPoint or Excel file's pictures were read. A picture in
// an OpenDocument file (`Pictures/`) was never opened, and the file was reported as fully
// examined (awslabs/ferret-scan#1195). A picture in a PDF was never opened either, and nothing
// said so (the JPEG part of awslabs/ferret-scan#1197). The same geotagged JPEG reported a GPS
// position inside a .docx and nothing inside an .odt or a .pdf.
//
// Neither needs a line of code in the apps: the finder takes its scannable set from the engine,
// the facade forwards the part the engine names (embeddedPart), and the row words a part whose
// name ends in a picture extension as a picture (FindingLocation). These tests pin the two
// formats at the facade, so a change in the engine that stops reading them fails here and not
// on somebody's phone. They run on the picture helpers of embedded_part_test.go: the picture is
// the smallest JPEG that holds an Exif block, made-up names and the position of a public
// landmark (the Space Needle).

// odtFile writes an OpenDocument text file whose body is one paragraph holding body, with
// each of pictures stored in it under Pictures/ by the given name.
func odtFile(t *testing.T, path, body string, pictures map[string][]byte) {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	const mime = "application/vnd.oasis.opendocument.text"
	// The mimetype entry comes first and is stored, not compressed: that is what makes the
	// archive an OpenDocument file at all.
	mw, err := zw.CreateHeader(&zip.FileHeader{Name: "mimetype", Method: zip.Store})
	if err != nil {
		t.Fatalf("zip mimetype: %v", err)
	}
	if _, err := mw.Write([]byte(mime)); err != nil {
		t.Fatalf("zip mimetype: %v", err)
	}
	add := func(name string, data []byte) {
		w, err := zw.Create(name)
		if err != nil {
			t.Fatalf("zip %s: %v", name, err)
		}
		if _, err := w.Write(data); err != nil {
			t.Fatalf("zip %s: %v", name, err)
		}
	}
	var entries strings.Builder
	for name := range pictures {
		fmt.Fprintf(&entries, `<manifest:file-entry manifest:full-path="Pictures/%s" manifest:media-type="image/jpeg"/>`, name)
	}
	add("META-INF/manifest.xml", []byte(`<?xml version="1.0" encoding="UTF-8"?>`+
		`<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2">`+
		`<manifest:file-entry manifest:full-path="/" manifest:media-type="`+mime+`"/>`+
		`<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>`+
		entries.String()+`</manifest:manifest>`))
	add("content.xml", []byte(`<?xml version="1.0" encoding="UTF-8"?>`+
		`<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" `+
		`xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" office:version="1.2">`+
		`<office:body><office:text><text:p>`+body+`</text:p></office:text></office:body>`+
		`</office:document-content>`))
	for name, data := range pictures {
		add("Pictures/"+name, data)
	}
	if err := zw.Close(); err != nil {
		t.Fatalf("zip close: %v", err)
	}
	if err := os.WriteFile(path, buf.Bytes(), 0o600); err != nil {
		t.Fatalf("writing %s: %v", path, err)
	}
}

// pdfFile writes a one-page PDF that draws the line of text body and draws jpeg as its
// picture: an image XObject with the DCTDecode filter, which is how a PDF holds a JPEG whole.
// The picture is drawn on the page ("/Im0 Do"), as a PDF that shows a picture does: the same
// JPEG listed in the page's resources and never drawn reported nothing (measured with the
// engine CLI at v2.9.0; the reason was not looked into). The cross-reference table is
// computed, because a reader that repairs a wrong one would be testing its repair and not
// this.
func pdfFile(t *testing.T, path, body string, jpeg []byte) {
	t.Helper()
	text := fmt.Sprintf("BT /F1 12 Tf 20 100 Td (%s) Tj ET\nq 100 0 0 100 20 20 cm /Im0 Do Q", body)
	objects := []string{
		"<< /Type /Catalog /Pages 2 0 R >>",
		"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
		"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Contents 4 0 R " +
			"/Resources << /Font << /F1 5 0 R >> /XObject << /Im0 6 0 R >> >> >>",
		fmt.Sprintf("<< /Length %d >>\nstream\n%s\nendstream", len(text), text),
		"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
		fmt.Sprintf("<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB "+
			"/BitsPerComponent 8 /Filter /DCTDecode /Length %d >>\nstream\n%s\nendstream", len(jpeg), jpeg),
	}
	var out bytes.Buffer
	out.WriteString("%PDF-1.4\n")
	offsets := make([]int, len(objects))
	for i, obj := range objects {
		offsets[i] = out.Len()
		fmt.Fprintf(&out, "%d 0 obj\n%s\nendobj\n", i+1, obj)
	}
	xref := out.Len()
	fmt.Fprintf(&out, "xref\n0 %d\n0000000000 65535 f \n", len(objects)+1)
	for _, off := range offsets {
		fmt.Fprintf(&out, "%010d 00000 n \n", off)
	}
	fmt.Fprintf(&out, "trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n", len(objects)+1, xref)
	if err := os.WriteFile(path, out.Bytes(), 0o600); err != nil {
		t.Fatalf("writing %s: %v", path, err)
	}
}

// gpsFinding returns the file's GPS finding, or nil.
func gpsFinding(file fileResult) *finding {
	for i := range file.Findings {
		if file.Findings[i].Type == "GPS" {
			return &file.Findings[i]
		}
	}
	return nil
}

func TestScanDocuments_ReadsAPictureStoredInAnOpenDocumentFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "report.odt")
	odtFile(t, path, "Site contact: pat.rivera@fabrikam-mail.net", map[string][]byte{
		"image1.jpg": exifJPEG("Jordan Whitfield"),
	})

	for _, showMatch := range []bool{false, true} {
		file := scanOne(t, path, showMatch)
		if file.Incomplete {
			t.Errorf("the file was not fully examined (showMatch=%v): %s", showMatch, file.IncompleteReason)
		}
		gps := gpsFinding(file)
		if gps == nil {
			t.Fatalf("no GPS finding for an OpenDocument file that holds a geotagged picture "+
				"(showMatch=%v): the picture was not read; findings=%+v", showMatch, file.Findings)
		}
		if gps.EmbeddedPart != "image1.jpg" {
			t.Errorf("the picture's GPS finding names %q, want \"image1.jpg\" (showMatch=%v)",
				gps.EmbeddedPart, showMatch)
		}
		var own *finding
		for i := range file.Findings {
			if file.Findings[i].Validator == "email" {
				own = &file.Findings[i]
			}
		}
		if own == nil {
			t.Fatalf("the address in the file's own text was not found (showMatch=%v), so this "+
				"says nothing about a file's own findings; findings=%+v", showMatch, file.Findings)
		}
		if own.EmbeddedPart != "" {
			t.Errorf("a finding in the file's own text names a part: %q", own.EmbeddedPart)
		}
	}
}

func TestScanDocuments_ReadsAPictureStoredInAPDF(t *testing.T) {
	path := filepath.Join(t.TempDir(), "report.pdf")
	pdfFile(t, path, "Site contact: pat.rivera@fabrikam-mail.net", exifJPEG("Jordan Whitfield"))

	for _, showMatch := range []bool{false, true} {
		file := scanOne(t, path, showMatch)
		if file.Incomplete {
			t.Errorf("the file was not fully examined (showMatch=%v): %s", showMatch, file.IncompleteReason)
		}
		gps := gpsFinding(file)
		if gps == nil {
			t.Fatalf("no GPS finding for a PDF that stores a geotagged JPEG (showMatch=%v): "+
				"the picture was not read; findings=%+v", showMatch, file.Findings)
		}
		// The name is the engine's ("page1-Im0.jpg" at v2.9.0), so only what the apps rely
		// on is pinned: it is a bare name, and its extension is a picture's, which is what
		// makes the row read "Embedded picture" and not "Embedded file".
		part := gps.EmbeddedPart
		if part == "" || strings.ContainsAny(part, "/\\") || !strings.HasSuffix(part, ".jpg") {
			t.Errorf("the picture's GPS finding names %q, want a bare file name ending in .jpg "+
				"(showMatch=%v)", part, showMatch)
		}
	}
}
