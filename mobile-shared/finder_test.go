// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func decode(t *testing.T, s string) findResponse {
	t.Helper()
	var r findResponse
	if err := json.Unmarshal([]byte(s), &r); err != nil {
		t.Fatalf("response not valid JSON: %v\n%s", err, s)
	}
	return r
}

func TestFindDocuments_DiscoversScannableAndSkipsUnknown(t *testing.T) {
	dir := t.TempDir()
	mustWrite(t, filepath.Join(dir, "notes.txt"), "hello")
	mustWrite(t, filepath.Join(dir, "data.csv"), "a,b\n1,2\n")
	mustWrite(t, filepath.Join(dir, "config.yaml"), "k: v\n")
	mustWrite(t, filepath.Join(dir, "archive.zip"), "PK\x03\x04binary")   // unsupported
	mustWrite(t, filepath.Join(dir, "movie.mkv"), "\x00\x00binary video") // unsupported

	req, _ := json.Marshal(findRequest{Root: dir, Recursive: false})
	resp := decode(t, FindDocuments(string(req)))

	if resp.Error != "" {
		t.Fatalf("unexpected fatal error: %s", resp.Error)
	}
	if resp.TotalFiles != 5 {
		t.Errorf("TotalFiles = %d, want 5", resp.TotalFiles)
	}
	got := map[string]bool{}
	for _, d := range resp.Documents {
		got[d.Name] = true
	}
	for _, want := range []string{"notes.txt", "data.csv", "config.yaml"} {
		if !got[want] {
			t.Errorf("expected %s to be found as a document", want)
		}
	}
	if got["archive.zip"] || got["movie.mkv"] {
		t.Errorf("binary/unsupported files should not be reported as documents")
	}
	if resp.Skipped != 2 {
		t.Errorf("Skipped = %d, want 2", resp.Skipped)
	}
	if len(resp.SkippedFiles) != 2 {
		t.Fatalf("SkippedFiles = %d, want 2", len(resp.SkippedFiles))
	}
	skippedNames := map[string]string{}
	for _, sf := range resp.SkippedFiles {
		skippedNames[sf.Name] = sf.Reason
		if sf.Reason == "" {
			t.Errorf("skipped file %s has no reason", sf.Name)
		}
	}
	if _, ok := skippedNames["archive.zip"]; !ok {
		t.Errorf("archive.zip should be in SkippedFiles, got %v", skippedNames)
	}
	if _, ok := skippedNames["movie.mkv"]; !ok {
		t.Errorf("movie.mkv should be in SkippedFiles, got %v", skippedNames)
	}
}

func TestFindDocuments_RecursiveVsFlat(t *testing.T) {
	dir := t.TempDir()
	sub := filepath.Join(dir, "sub")
	if err := os.Mkdir(sub, 0o755); err != nil {
		t.Fatal(err)
	}
	mustWrite(t, filepath.Join(dir, "top.txt"), "x")
	mustWrite(t, filepath.Join(sub, "deep.txt"), "y")

	flatReq, _ := json.Marshal(findRequest{Root: dir, Recursive: false})
	if n := len(decode(t, FindDocuments(string(flatReq))).Documents); n != 1 {
		t.Errorf("flat walk found %d docs, want 1 (top.txt only)", n)
	}

	recReq, _ := json.Marshal(findRequest{Root: dir, Recursive: true})
	if n := len(decode(t, FindDocuments(string(recReq))).Documents); n != 2 {
		t.Errorf("recursive walk found %d docs, want 2", n)
	}
}

func TestFindDocuments_HiddenSkippedByDefault(t *testing.T) {
	dir := t.TempDir()
	mustWrite(t, filepath.Join(dir, "visible.txt"), "x")
	mustWrite(t, filepath.Join(dir, ".secret.txt"), "y")

	req, _ := json.Marshal(findRequest{Root: dir, Recursive: true})
	if n := len(decode(t, FindDocuments(string(req))).Documents); n != 1 {
		t.Errorf("default walk found %d docs, want 1 (hidden skipped)", n)
	}

	reqH, _ := json.Marshal(findRequest{Root: dir, Recursive: true, IncludeHidden: true})
	if n := len(decode(t, FindDocuments(string(reqH))).Documents); n != 2 {
		t.Errorf("includeHidden walk found %d docs, want 2", n)
	}
}

func TestFindDocuments_SingleFileRoot(t *testing.T) {
	dir := t.TempDir()
	f := filepath.Join(dir, "one.md")
	mustWrite(t, f, "# hi")

	req, _ := json.Marshal(findRequest{Root: f})
	resp := decode(t, FindDocuments(string(req)))
	if len(resp.Documents) != 1 || resp.Documents[0].Name != "one.md" {
		t.Errorf("single-file root: got %+v", resp.Documents)
	}
}

func TestFindDocuments_ErrorPaths(t *testing.T) {
	if e := decode(t, FindDocuments("{not json")).Error; e == "" {
		t.Error("expected error for bad JSON")
	}
	if e := decode(t, FindDocuments(`{"root":""}`)).Error; e == "" {
		t.Error("expected error for empty root")
	}
	if e := decode(t, FindDocuments(`{"root":"/no/such/path/xyz123"}`)).Error; e == "" {
		t.Error("expected error for missing root")
	}
}

// A panic inside FindDocuments must cross the bind boundary as a valid JSON
// error string, never "". Regression guard for the named-return + recover
// contract (see panicHookForTest).
func TestFindDocuments_PanicReturnsJSONError(t *testing.T) {
	panicHookForTest = func() { panic("boom") }
	defer func() { panicHookForTest = nil }()

	out := FindDocuments(`{"root":"/whatever"}`)
	if out == "" {
		t.Fatal("panic produced empty string across the boundary; named-return recover contract broken")
	}
	if e := decode(t, out).Error; e == "" {
		t.Error("expected panic error in response")
	}
}

func TestHumanBytes(t *testing.T) {
	cases := map[int64]string{
		512:        "512 B",
		1024:       "1.0 KB",
		1536:       "1.5 KB",
		1048576:    "1.0 MB",
		1073741824: "1.0 GB",
	}
	for in, want := range cases {
		if got := humanBytes(in); got != want {
			t.Errorf("humanBytes(%d) = %q, want %q", in, got, want)
		}
	}
}

func mustWrite(t *testing.T, path, content string) {
	t.Helper()
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}
