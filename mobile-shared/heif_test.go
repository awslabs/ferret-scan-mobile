// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// HEIC, HEIF and AVIF pictures became scannable in engine v2.8.0 (upstream #1158), which
// reads the Exif and XMP held in the items of the ISO base media container. Before that
// the engine refused all three as "Unsupported file type", so a folder of photos copied
// from an iPhone, whose camera writes HEIC, was listed as skipped and reported nothing.
//
// Nothing in this repository names these extensions for scanning: finder.go asks the
// engine's own gate (scan.CanProcessFile), so the support arrived with the engine pin
// and no code change here. These two tests are what notices if it leaves again.
//
// Both were run against v2.7.0 as well, by pointing go.mod back at it: both fail there.
// The first reports the three stubs as skipped, and the second stops at the finder, which
// lists the fixture as skipped. Photos in the photo library are a different path (the app
// reads each photo's position itself, see PhotoLocation.swift) and are not what this
// covers.

// TestFindDocuments_HEIFFamilyIsDiscoverable asserts DISCOVERY: the finder lists .heic,
// .heif and .avif files as documents. The content is the first box of an ISO base media
// file and nothing else, because the engine admits these by extension; whether the Exif
// inside is then read is the next test's job, on a real file.
func TestFindDocuments_HEIFFamilyIsDiscoverable(t *testing.T) {
	dir := t.TempDir()
	// The iPhone names its photos in capitals, so one name is spelled that way.
	family := []string{"IMG_0001.HEIC", "picture.heif", "render.avif"}
	for _, name := range family {
		mustWrite(t, filepath.Join(dir, name), "\x00\x00\x00\x18ftypheic\x00\x00\x00\x00mif1heic")
	}
	// A control that was scannable before v2.8.0. If this one is missing too, the
	// harness or the engine pin is wrong, not the HEIF family.
	mustWrite(t, filepath.Join(dir, "control.jpg"), "\xff\xd8\xff\xe0\x00\x10JFIF\x00")

	req, _ := json.Marshal(findRequest{Root: dir, Recursive: false})
	resp := decode(t, FindDocuments(string(req)))
	if resp.Error != "" {
		t.Fatalf("unexpected fatal error: %s", resp.Error)
	}

	found := map[string]bool{}
	for _, d := range resp.Documents {
		found[d.Name] = true
	}
	skipped := map[string]string{}
	for _, sf := range resp.SkippedFiles {
		skipped[sf.Name] = sf.Reason
	}
	if !found["control.jpg"] {
		t.Fatalf("the control .jpg was not discovered, so this says nothing about HEIF; "+
			"documents=%v skipped=%v", found, skipped)
	}
	for _, name := range family {
		if !found[name] {
			t.Errorf("%s was not discovered as a document (skipped reason %q). Engine v2.8.0 "+
				"accepts .heic, .heif and .avif (upstream #1158); v2.7.0 refused them as "+
				"\"Unsupported file type\". documents=%v", name, skipped[name], found)
		}
		if reason, both := skipped[name]; both && found[name] {
			t.Errorf("%s is BOTH a document and skipped (reason %q)", name, reason)
		}
	}
}

// TestHEIC_LocationIsReportedThroughFacade asserts the SCAN: the place a HEIC photo was
// taken reaches the app as a GPS finding, through the FindDocuments and ScanDocuments
// calls both apps make.
//
// The fixture is a COMMITTED binary (testdata/gps-landmark.heic, 665 bytes): a 16 by 16
// flat grey picture whose only metadata is an Exif GPS block for the Space Needle, a
// public landmark (47.6205 N, 122.3493 W). It holds no camera, no date and no name. It
// is committed because writing a HEIC needs an HEVC encoder, which Go's standard library
// does not have. Regenerate it in Python with Pillow, pillow-heif and piexif:
//
//	def dms(value):  # degrees, minutes and hundredths of a second, as Exif rationals
//	    d = int(value)
//	    m = int((value - d) * 60)
//	    s = round(((value - d) * 60 - m) * 60 * 100)
//	    return ((d, 1), (m, 1), (s, 100))
//
//	exif = piexif.dump({"GPS": {
//	    piexif.GPSIFD.GPSVersionID: (2, 3, 0, 0),
//	    piexif.GPSIFD.GPSLatitudeRef: b"N",
//	    piexif.GPSIFD.GPSLatitude: dms(47.6205),
//	    piexif.GPSIFD.GPSLongitudeRef: b"W",
//	    piexif.GPSIFD.GPSLongitude: dms(122.3493),
//	}})
//	pillow_heif.register_heif_opener()
//	Image.new("RGB", (16, 16), (128, 128, 128)).save(
//	    "gps-landmark.heic", "HEIF", quality=50, exif=exif)
func TestHEIC_LocationIsReportedThroughFacade(t *testing.T) {
	// Copied into a temp dir so the finder walks a directory holding exactly this file
	// and the test never writes into testdata/.
	dir := t.TempDir()
	path := filepath.Join(dir, "IMG_0001.HEIC")
	heic, err := os.ReadFile(filepath.Join("testdata", "gps-landmark.heic"))
	if err != nil {
		t.Fatalf("reading fixture: %v", err)
	}
	if err := os.WriteFile(path, heic, 0o600); err != nil {
		t.Fatalf("writing fixture: %v", err)
	}

	// 1. The finder lists it as a document.
	freq, _ := json.Marshal(findRequest{Root: dir})
	found := decode(t, FindDocuments(string(freq)))
	if found.Error != "" {
		t.Fatalf("finder error: %s", found.Error)
	}
	if len(found.Documents) != 1 {
		for _, sf := range found.SkippedFiles {
			t.Logf("  skipped %s: %s", sf.Name, sf.Reason)
		}
		t.Fatalf("the HEIC is not scannable: %d documents, %d skipped",
			len(found.Documents), len(found.SkippedFiles))
	}

	// 2. A default scan reports the location, and keeps the coordinates out of it.
	gps := func(showMatch bool) finding {
		t.Helper()
		sreq, _ := json.Marshal(scanRequest{Paths: []string{path}, ShowMatch: showMatch})
		resp := decodeScan(t, ScanDocuments(string(sreq)))
		if resp.Error != "" {
			t.Fatalf("scan error (showMatch=%v): %s", showMatch, resp.Error)
		}
		if len(resp.Results) != 1 {
			t.Fatalf("got %d results (showMatch=%v), want 1", len(resp.Results), showMatch)
		}
		file := resp.Results[0]
		if file.Error != "" {
			t.Fatalf("file error (showMatch=%v): %s", showMatch, file.Error)
		}
		if file.Incomplete {
			t.Errorf("the HEIC was not fully examined (showMatch=%v): %s", showMatch, file.IncompleteReason)
		}
		var types []string
		for _, f := range file.Findings {
			if f.Type == "GPS" {
				return f
			}
			types = append(types, f.Type)
		}
		t.Fatalf("no GPS finding for a HEIC that stores a position (showMatch=%v); "+
			"finding types=%v. Engine v2.8.0 reads Exif from HEIC (upstream #1158).", showMatch, types)
		return finding{}
	}

	// The fixture's position to one decimal place. That is enough to name the city, so a
	// masked finding must not show it.
	const latitude, longitude = "47.6", "122.3"

	masked := gps(false)
	if masked.MatchText != "" || masked.ContextBefore != "" || masked.ContextAfter != "" {
		t.Errorf("a masked scan carries raw text: matchText=%q before=%q after=%q",
			masked.MatchText, masked.ContextBefore, masked.ContextAfter)
	}
	for _, field := range []string{masked.Masked, masked.Rationale} {
		if strings.Contains(field, latitude) || strings.Contains(field, longitude) {
			t.Errorf("LEAK: the position is readable in a masked finding: %q", field)
		}
	}

	// 3. Reveal (the same scan with showMatch) carries the position.
	shown := gps(true)
	if !strings.Contains(shown.MatchText, latitude) || !strings.Contains(shown.MatchText, longitude) {
		t.Errorf("the revealed value %q does not hold the fixture's position (%s N, %s W)",
			shown.MatchText, latitude, longitude)
	}
}
