// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

// ipBody trips INTELLECTUAL_PROPERTY on the default config.
const ipBody = "Copyright (c) 2026 Acme Corporation. All rights reserved.\n" +
	"Internal wiki: https://w.amazon.com/team\n"

// ambientConfig switches off the types ipBody trips (same lever the engine's own
// pkg/scan/config_pinning_test.go uses).
const ambientConfig = `validators:
  intellectual_property:
    disabled_types:
      - copyright
      - internal_url
`

func scanIP(t *testing.T, file string) scanResponse {
	t.Helper()
	req, _ := json.Marshal(scanRequest{Paths: []string{file}, Checks: []string{"INTELLECTUAL_PROPERTY"}})
	resp := decodeScan(t, ScanDocuments(string(req)))
	if resp.Error != "" {
		t.Fatalf("unexpected error: %s", resp.Error)
	}
	return resp
}

// An ambient config in the process working directory must not change results.
func TestScanDocuments_IgnoresAmbientConfig(t *testing.T) {
	file := filepath.Join(t.TempDir(), "ip.txt")
	mustWrite(t, file, ipBody)

	clean := t.TempDir()
	planted := t.TempDir()
	mustWrite(t, filepath.Join(planted, ".ferret-scan.yaml"), ambientConfig)

	counts := map[string]int{}
	for name, dir := range map[string]string{"clean": clean, "planted": planted} {
		t.Chdir(dir) // the working directory is the ambient input under test
		counts[name] = scanIP(t, file).TotalFindings
	}
	if counts["clean"] == 0 {
		t.Fatalf("fixture does not trip INTELLECTUAL_PROPERTY with defaults: %v", counts)
	}
	if counts["clean"] != counts["planted"] {
		t.Errorf("ambient config in the working directory changed results: %v", counts)
	}
}

func TestScanDocuments_PathCapSaysSo(t *testing.T) {
	old := maxScanPaths
	maxScanPaths = 2
	t.Cleanup(func() { maxScanPaths = old })

	dir := t.TempDir()
	var paths []string
	for i := 0; i < 5; i++ {
		f := filepath.Join(dir, fmt.Sprintf("f%d.txt", i))
		mustWrite(t, f, "hello\n")
		paths = append(paths, f)
	}
	req, _ := json.Marshal(scanRequest{Paths: paths})
	resp := decodeScan(t, ScanDocuments(string(req)))
	if len(resp.Results) != 2 {
		t.Fatalf("want 2 results under cap, got %d", len(resp.Results))
	}
	if !resp.Truncated || resp.TruncationNote == "" {
		t.Errorf("a path-capped response must say so: truncated=%v note=%q", resp.Truncated, resp.TruncationNote)
	}

	// At the cap exactly: not truncated.
	req, _ = json.Marshal(scanRequest{Paths: paths[:2]})
	if r := decodeScan(t, ScanDocuments(string(req))); r.Truncated {
		t.Errorf("request at the cap must not be marked truncated")
	}
}

func TestFindDocuments_ListCapsSaySo(t *testing.T) {
	od, os_, oe := maxFindDocuments, maxFindSkippedFiles, maxFindErrors
	maxFindDocuments, maxFindSkippedFiles = 2, 1
	t.Cleanup(func() { maxFindDocuments, maxFindSkippedFiles, maxFindErrors = od, os_, oe })

	dir := t.TempDir()
	for i := 0; i < 5; i++ {
		mustWrite(t, filepath.Join(dir, fmt.Sprintf("d%d.txt", i)), "hello\n")
	}
	for i := 0; i < 3; i++ {
		if err := os.WriteFile(filepath.Join(dir, fmt.Sprintf("s%d.zzzunknown", i)), []byte{0, 1, 2, 3}, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	req, _ := json.Marshal(findRequest{Root: dir})
	var resp findResponse
	if err := json.Unmarshal([]byte(FindDocuments(string(req))), &resp); err != nil {
		t.Fatal(err)
	}
	if resp.TotalFiles != 8 {
		t.Errorf("totalFiles must stay exact, got %d", resp.TotalFiles)
	}
	if len(resp.Documents) > 2 || len(resp.SkippedFiles) > 1 {
		t.Errorf("lists exceed caps: %d docs, %d skipped", len(resp.Documents), len(resp.SkippedFiles))
	}
	if resp.Skipped+len(resp.Documents) > resp.TotalFiles {
		t.Errorf("inconsistent counts")
	}
	if !resp.Truncated || resp.TruncationNote == "" {
		t.Errorf("a capped finder response must say so: %+v", resp)
	}
}

func TestFindDocuments_UnderCapNotTruncated(t *testing.T) {
	dir := t.TempDir()
	mustWrite(t, filepath.Join(dir, "a.txt"), "hello\n")
	req, _ := json.Marshal(findRequest{Root: dir})
	var resp findResponse
	if err := json.Unmarshal([]byte(FindDocuments(string(req))), &resp); err != nil {
		t.Fatal(err)
	}
	if resp.Truncated || resp.TruncationNote != "" {
		t.Errorf("unexpected truncation: %+v", resp)
	}
}

// A picture whose Exif block is built to trap the decoder must come back as not fully
// examined, and must come back.
//
// The app scans whatever is in the folder a person picks, so a picture is untrusted
// input. Engine v2.8.0 checks the structure of the block before decoding it (upstream
// #1163). Both blocks below were also put through this facade with v2.7.0:
//
//   - Two directories that name each other as next. No answer in 20 seconds: the
//     decoder followed them without end.
//   - One field that declares 0x20000001 values where the block holds one. The decoder
//     asked for a single 12 GB allocation. Under a 3 GB memory limit that ended the
//     process ("fatal error: out of memory"). Under a 20 GB limit the scan returned,
//     with the file reported as fully examined.
//
// No deadline is set here, on purpose. If an engine brings the loop back, this test does
// not return, and `go test` stops it at its own timeout with this function in the stack.
// That says more than a wall-clock bound of ours, which a slow runner could trip.
func TestScanDocuments_MalformedExifBlockIsDisclosed(t *testing.T) {
	// Each block is a TIFF header and what follows it, wrapped below in the smallest
	// JPEG that can carry one.
	blocks := []struct{ name, tiff string }{
		// Two empty directories. The one at offset 8 names the one at offset 14 as
		// next, and that one names the one at offset 8.
		{"directories that name each other", "II*\x00" + "\x08\x00\x00\x00" +
			"\x00\x00" + "\x0e\x00\x00\x00" +
			"\x00\x00" + "\x08\x00\x00\x00"},
		// One directory with one field: XResolution, of type RATIONAL, 0x20000001
		// values at offset 26. One rational (72/1) is all there is at offset 26.
		{"more values than the block holds", "II*\x00" + "\x08\x00\x00\x00" +
			"\x01\x00" + "\x1a\x01" + "\x05\x00" + "\x01\x00\x00\x20" + "\x1a\x00\x00\x00" +
			"\x00\x00\x00\x00" +
			"\x48\x00\x00\x00" + "\x01\x00\x00\x00"},
	}
	for _, block := range blocks {
		t.Run(block.name, func(t *testing.T) {
			app1 := "Exif\x00\x00" + block.tiff
			jpeg := "\xff\xd8" + "\xff\xe1" + string([]byte{0, byte(len(app1) + 2)}) + app1 + "\xff\xd9"
			file := filepath.Join(t.TempDir(), "malformed-exif.jpg")
			mustWrite(t, file, jpeg)

			req, _ := json.Marshal(scanRequest{Paths: []string{file}})
			resp := decodeScan(t, ScanDocuments(string(req)))
			if resp.Error != "" {
				t.Fatalf("unexpected fatal error: %s", resp.Error)
			}
			if len(resp.Results) != 1 {
				t.Fatalf("got %d results, want 1", len(resp.Results))
			}
			got := resp.Results[0]
			if got.Error != "" {
				t.Fatalf("unexpected file error: %s", got.Error)
			}
			// No findings and nothing said would read as a clean picture.
			if !got.Incomplete {
				t.Fatalf("a picture whose Exif block was not decoded is reported as fully "+
					"examined (%d findings), so the app would show it as clean", got.FindingCount)
			}
			if got.IncompleteReason == "" && len(got.NotExamined) == 0 {
				t.Errorf("the scan is marked incomplete with no reason for the app to show")
			}
		})
	}
}
