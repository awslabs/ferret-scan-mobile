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
