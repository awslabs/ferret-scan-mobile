// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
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

// TestFindDocuments_RecursesArbitrarilyDeep answers "does pointing at a top-level folder
// scan everything under it?" with a real tree rather than one level of nesting.
//
// `TestFindDocuments_RecursiveVsFlat` above covers depth 1, which does not distinguish
// "walks subdirectories" from "walks the whole tree" — and the device scan's whole premise
// is that a user grants ONE high-level folder and gets everything beneath it. There is no
// depth cap in the walk, so this pins that: a cap added later (for a plausible reason, like
// bounding a hostile tree) would break the premise silently, and this test is where that
// argument should surface.
func TestFindDocuments_RecursesArbitrarilyDeep(t *testing.T) {
	dir := t.TempDir()

	// One file at each level of a 12-deep chain, plus a sibling branch, so the test
	// covers depth AND breadth rather than a single path.
	const depth = 12
	cur := dir
	for i := 0; i < depth; i++ {
		cur = filepath.Join(cur, fmt.Sprintf("level%02d", i))
		if err := os.MkdirAll(cur, 0o755); err != nil {
			t.Fatal(err)
		}
		mustWrite(t, filepath.Join(cur, fmt.Sprintf("file%02d.txt", i)), "x")
	}
	branch := filepath.Join(dir, "level00", "sibling", "nested")
	if err := os.MkdirAll(branch, 0o755); err != nil {
		t.Fatal(err)
	}
	mustWrite(t, filepath.Join(branch, "sibling.txt"), "y")
	mustWrite(t, filepath.Join(dir, "root.txt"), "z")

	want := depth + 2 // one per level, plus the sibling branch and the root file
	resp := decode(t, FindDocuments(string(mustJSON(t, findRequest{Root: dir, Recursive: true}))))
	if got := len(resp.Documents); got != want {
		t.Errorf("recursive walk found %d docs, want %d — a depth cap would break the "+
			"device scan's premise that one top-level grant covers everything below it", got, want)
	}

	// And the deepest file specifically, so a partial walk cannot pass on count alone.
	deepest := filepath.Join(cur, fmt.Sprintf("file%02d.txt", depth-1))
	var found bool
	for _, d := range resp.Documents {
		if d.Path == deepest {
			found = true
			break
		}
	}
	if !found {
		t.Errorf("the file %d levels down was not discovered", depth)
	}
}

func mustJSON(t *testing.T, v any) []byte {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

// TestFindDocuments_MacroEnabledOfficeIsDiscoverable is the regression guard for the
// engine v2.4.0 -> v2.4.1 bump, and the reason that bump was worth taking.
//
// At v2.4.0 the engine's IsOfficeFile did not list .docm/.xlsm/.pptm, so the router
// classified macro-enabled Office as "not a binary document" and sent it to NO
// preprocessor: the scan finished at exit 0 reporting zero findings for content an
// identical .docx reports in full (upstream #497). A silent miss is the worst failure
// mode a PII scanner has — worse than an error, because nothing tells the user to look
// again.
//
// It is asserted HERE rather than in Swift because this is where the decision is made:
// finder.go calls the engine's own scan.CanProcessFile instead of a hand-maintained
// extension list, so the fix arrives with no code change of ours and there is no mapping
// table that could drift. That indirection is exactly what needs a test — nothing in our
// tree names these extensions, so nothing else would notice if the engine regressed.
//
// Content is a minimal ZIP header because that is all the router's extension+magic gate
// reads; these tests assert DISCOVERY (does the file reach the scanner), not extraction.
func TestFindDocuments_MacroEnabledOfficeIsDiscoverable(t *testing.T) {
	dir := t.TempDir()
	// The three that were silently unsupported at v2.4.0.
	macroEnabled := []string{"budget.xlsm", "report.docm", "deck.pptm"}
	for _, name := range macroEnabled {
		mustWrite(t, filepath.Join(dir, name), "PK\x03\x04")
	}
	// A control that worked BEFORE the bump. If this one also fails, the test is
	// telling us about the harness or the pin, not about macro-enabled Office.
	mustWrite(t, filepath.Join(dir, "plain.docx"), "PK\x03\x04")

	req, _ := json.Marshal(findRequest{Root: dir, Recursive: false})
	resp := decode(t, FindDocuments(string(req)))
	if resp.Error != "" {
		t.Fatalf("unexpected fatal error: %s", resp.Error)
	}

	found := map[string]bool{}
	for _, d := range resp.Documents {
		found[d.Name] = true
	}
	if !found["plain.docx"] {
		t.Fatalf("control .docx was not discovered — the engine pin or harness is wrong, "+
			"not macro-enabled Office; documents=%v", found)
	}
	for _, name := range macroEnabled {
		if !found[name] {
			t.Errorf("%s was not discovered as a document. Engine v2.4.1 added it to "+
				"IsOfficeFile (upstream #497); at v2.4.0 it was routed to no preprocessor "+
				"and reported ZERO findings at exit 0. documents=%v", name, found)
		}
	}
	// And it must not simultaneously appear as skipped — a file in both lists would make
	// the coverage counts contradict each other.
	//
	// Requires membership in BOTH lists. Checking only SkippedFiles reported "BOTH a
	// document and skipped" for files that were not documents at all, which is a
	// confusing message to leave on an already-failing test.
	for _, sf := range resp.SkippedFiles {
		if found[sf.Name] {
			t.Errorf("%s is BOTH a document and skipped (reason %q)", sf.Name, sf.Reason)
		}
	}
}

// TestFindDocuments_3GPVideoIsNotSilentlyClean guards the "never silently dropped"
// invariant for .3gp/.3g2.
//
// HONEST LIMIT, established by mutation: this test PASSES at both v2.4.0 and v2.4.1, so it
// does NOT verify upstream #507. That fix is in the SCAN path (a 3GP holding recoverable
// metadata reported "No matches found." at exit 0), whereas discovery already listed these
// files as skipped-with-a-reason before the bump. Verifying #507 needs a real 3GP fixture
// carrying metadata, which cannot be fabricated from a magic-number stub; until one exists,
// #507 is covered upstream only. Kept anyway because the invariant it does assert — a file
// is either scannable or skipped WITH A REASON, never absent from both — is the property a
// user depends on, and nothing else in this package asserts it for video.
//
// Deliberately asserts only that the file is ACCOUNTED FOR — either scannable or skipped
// WITH A REASON. Asserting it must be a document would encode an engine routing decision
// we do not own and would break on any future re-classification; what actually matters to
// a user is that the file is never silently dropped.
func TestFindDocuments_3GPVideoIsNotSilentlyClean(t *testing.T) {
	dir := t.TempDir()
	names := []string{"clip.3gp", "clip.3g2"}
	for _, name := range names {
		mustWrite(t, filepath.Join(dir, name), "\x00\x00\x00\x18ftyp3gp5")
	}

	req, _ := json.Marshal(findRequest{Root: dir, Recursive: false})
	resp := decode(t, FindDocuments(string(req)))
	if resp.Error != "" {
		t.Fatalf("unexpected fatal error: %s", resp.Error)
	}
	if resp.TotalFiles != len(names) {
		t.Errorf("TotalFiles = %d, want %d", resp.TotalFiles, len(names))
	}

	accounted := map[string]string{}
	for _, d := range resp.Documents {
		accounted[d.Name] = "document"
	}
	for _, sf := range resp.SkippedFiles {
		if sf.Reason == "" {
			t.Errorf("%s skipped with no reason — that is the silent drop this guards", sf.Name)
		}
		accounted[sf.Name] = "skipped: " + sf.Reason
	}
	// NOTE on what this can and cannot catch. `consider` in finder.go is a plain if/else on
	// scan.CanProcessFile, so "in neither list" is structurally impossible today and the
	// membership check below cannot fail — it guards against a FUTURE early-return or filter
	// being added to that path, which is a real risk (the whole point of routing through the
	// engine's gate is that its answer can change under us).
	//
	// The assertion with teeth is the empty-Reason one above: a skip with no reason IS
	// reachable, because the reason comes from the engine rather than from us.
	for _, name := range names {
		if accounted[name] == "" {
			t.Errorf("%s appeared in NEITHER documents nor skipped — silently dropped; "+
				"accounted=%v", name, accounted)
		}
	}
}

// TestFindDocuments_EmitsModTimeForChangeDetection covers the per-file change hint.
//
// Nothing in the app reads `modTimeUnix` yet — it exists so a consumer can tell "this file
// changed since I last looked" without reading bytes. It is tested anyway because an unused
// field that is silently zero is worse than an absent one: a future consumer would read 0 for
// every file and conclude nothing ever changes.
func TestFindDocuments_EmitsModTimeForChangeDetection(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "notes.txt")
	mustWrite(t, path, "hello")

	// A known, non-zero mtime in the past, so a zero or "now" default cannot pass.
	want := time.Now().Add(-72 * time.Hour).Truncate(time.Second)
	if err := os.Chtimes(path, want, want); err != nil {
		t.Fatalf("Chtimes: %v", err)
	}

	req, _ := json.Marshal(findRequest{Root: dir, Recursive: false})
	resp := decode(t, FindDocuments(string(req)))
	if len(resp.Documents) != 1 {
		t.Fatalf("Documents = %d, want 1", len(resp.Documents))
	}
	got := resp.Documents[0].ModTimeUnix
	if got == 0 {
		t.Fatal("modTimeUnix is 0 — the field is emitted but never populated")
	}
	if got != want.Unix() {
		t.Errorf("modTimeUnix = %d, want %d (the file's real mtime)", got, want.Unix())
	}
	// The pair is (mtime, size): size must still be right, since a change hint needs both.
	if resp.Documents[0].Size != int64(len("hello")) {
		t.Errorf("Size = %d, want %d", resp.Documents[0].Size, len("hello"))
	}
}
