// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"archive/zip"
	"bytes"
	"compress/flate"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The facade must forward the engine's IncompleteReason, not just the boolean.
//
// This was filed for months as an UPSTREAM ask ("expose IncompleteReason across the
// bind boundary") when the engine had already exposed it: pkg/scan.Result carries
// the field publicly, and the facade simply dropped it. The boolean alone lets the
// UI say "results may be partial" but never why — which is the difference between a
// caveat a user can act on ("file too large") and one they cannot.
//
// These two assert the WIRE CONTRACT (the JSON key, and that a complete scan
// carries no stale reason). The end-to-end copy out of the engine result is
// covered by TestPartialScanForwardsTheEngineReason below, which needed a fixture
// that genuinely trips an engine limit — see there for what that turned out to be.
func TestIncompleteReasonIsCarriedInTheJSONContract(t *testing.T) {
	// The wire contract is what the apps decode, so assert on the tag rather than
	// on a scan: a partial scan is hard to provoke deterministically, and a silent
	// rename of the JSON key is the regression that would actually hurt.
	b, err := json.Marshal(fileResult{Incomplete: true, IncompleteReason: "file too large"})
	if err != nil {
		t.Fatal(err)
	}
	out := string(b)
	if !strings.Contains(out, `"incompleteReason":"file too large"`) {
		t.Fatalf(`missing or renamed incompleteReason key; got %s`, out)
	}
	if !strings.Contains(out, `"incomplete":true`) {
		t.Fatalf(`the boolean must still be emitted alongside it; got %s`, out)
	}
}

// A complete scan must not emit a stale reason — otherwise the UI could render a
// caveat for a file that scanned fine.
func TestCompleteScanCarriesNoReason(t *testing.T) {
	b, _ := json.Marshal(fileResult{Incomplete: false})
	if !strings.Contains(string(b), `"incompleteReason":""`) {
		t.Fatalf("a complete scan should carry an empty reason; got %s", string(b))
	}
}

// A genuinely partial scan forwards the engine's reason all the way to the wire,
// AND reproduces the false-clean shape the UI has to defend against.
//
// This closes the coverage gap the two tests above used to carry: they pin the JSON
// key, but deleting `fr.IncompleteReason = result.IncompleteReason` still compiled
// and still passed them. What was missing was a fixture the engine genuinely reports
// partial for.
//
// Finding one took measuring rather than reasoning, and the near-misses are worth
// recording because they look right and are not:
//   - plain text in a .docx        → incomplete, but the engine's raw-text fallback
//     still FINDS the SSN, so findingCount is 1
//   - a .rtf holding an SSN        → scanned fine as text; incomplete is false
//   - a .pages file               → explicit "Unsupported file type" error, not
//     incomplete (the UI already gates the green
//     badge on error being empty)
//
// So a real DEFLATED zip with no OOXML body part, named .docx, is the fixture: the
// extractor opens the archive, finds no `word/document.xml`, and reports an empty
// extraction; the compressed bytes hide the SSN from the raw fallback. Result: a
// file that demonstrably contains an SSN, reported with zero findings.
//
// That last part is why the shape is asserted explicitly — findingCount 0, error
// EMPTY, incomplete true. All three at once are why FileFindingsView's green
// "No sensitive data detected" needs `&& !file.incomplete`: with an empty error
// there is nothing else in the payload to tell the user the file was never read.
func TestPartialScanForwardsTheEngineReasonForAFalseCleanFile(t *testing.T) {
	const secret = "449-87-4100" // a valid-form SSN the engine flags when it can see it
	path := filepath.Join(t.TempDir(), "payroll.docx")
	if err := os.WriteFile(path, zipHidingASecret(t, secret), 0o600); err != nil {
		t.Fatal(err)
	}

	req, err := json.Marshal(map[string]any{"paths": []string{path}, "checks": []string{"all"}})
	if err != nil {
		t.Fatal(err)
	}
	var resp struct {
		Results []fileResult `json:"results"`
		Error   string       `json:"error"`
	}
	if err := json.Unmarshal([]byte(ScanDocuments(string(req))), &resp); err != nil {
		t.Fatal(err)
	}
	if resp.Error != "" {
		t.Fatalf("scan failed outright: %s", resp.Error)
	}
	if len(resp.Results) != 1 {
		t.Fatalf("want 1 result, got %d", len(resp.Results))
	}
	r := resp.Results[0]

	if !r.Incomplete {
		t.Fatal("a file whose body was never extracted must be reported incomplete")
	}
	if r.IncompleteReason == "" {
		t.Fatal("the engine's reason must reach the wire — the facade used to drop it, " +
			"which is the regression this test exists to catch")
	}
	// The reason is the user-facing caveat, so it has to explain itself.
	if !strings.Contains(r.IncompleteReason, "no text extracted") {
		t.Errorf("the reason should say what went wrong; got %q", r.IncompleteReason)
	}
	// The false-clean shape: only `incomplete` separates this from a clean file.
	if r.FindingCount != 0 || r.Error != "" {
		t.Errorf("expected the false-clean shape (0 findings, empty error); got count=%d error=%q",
			r.FindingCount, r.Error)
	}

	// The engine documents this reason as payload-free. Verify rather than trust: it
	// is rendered in the UI, so an engine change that began quoting file CONTENT
	// would put a real SSN on screen under a diagnostic label.
	if strings.Contains(r.IncompleteReason, secret) {
		t.Errorf("the reason must never quote file contents; got %q", r.IncompleteReason)
	}
}

// A deflated zip containing `secret`, with no OOXML body part. Padding is included
// so the compressor definitely does not store the entry literally — otherwise the
// SSN would survive as plaintext in the bytes and the raw-text fallback would find
// it, which would quietly turn the false-clean fixture above into a found-it case.
func zipHidingASecret(t *testing.T, secret string) []byte {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	zw.RegisterCompressor(zip.Deflate, func(w io.Writer) (io.WriteCloser, error) {
		return flate.NewWriter(w, flate.BestCompression)
	})
	entry, err := zw.Create("notes.txt")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := entry.Write([]byte("SSN " + secret + " " + strings.Repeat("padding ", 200))); err != nil {
		t.Fatal(err)
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	// Guard the guard: if the SSN is visible in the raw bytes the fixture is invalid.
	if bytes.Contains(buf.Bytes(), []byte(secret)) {
		t.Fatal("fixture is not compressed — the secret is plaintext in the archive bytes")
	}
	return buf.Bytes()
}

// TestNotExaminedIsForwardedPerFile pins the v2.4.0 coverage disclosure across the JSON
// boundary.
//
// The engine gained per-file causes (upstream #391/#482) after we shipped a version that
// had only a whole-run bool plus one prose line. This asserts the structured form reaches
// the clients, because the UI now changes its WORDING based on the cause — a dropped field
// would silently revert every partial scan to the generic "nothing completed" caveat,
// including the one case where that contradicts the findings on screen.
func TestNotExaminedIsForwardedPerFile(t *testing.T) {
	const secret = "449-87-4100"
	// Same measured false-clean fixture the reason test uses: a DEFLATED zip named .docx
	// with no word/document.xml. Compression is load-bearing — stored text is recovered by
	// the engine's raw-text fallback and the file then scans normally.
	path := filepath.Join(t.TempDir(), "payroll.docx")
	if err := os.WriteFile(path, zipHidingASecret(t, secret), 0o600); err != nil {
		t.Fatal(err)
	}

	req, err := json.Marshal(map[string]any{"paths": []string{path}, "checks": []string{"all"}})
	if err != nil {
		t.Fatal(err)
	}
	var resp struct {
		Results []fileResult `json:"results"`
		Error   string       `json:"error"`
	}
	if err := json.Unmarshal([]byte(ScanDocuments(string(req))), &resp); err != nil {
		t.Fatal(err)
	}
	if resp.Error != "" {
		t.Fatalf("scan error: %s", resp.Error)
	}
	if len(resp.Results) != 1 {
		t.Fatalf("want 1 result, got %d", len(resp.Results))
	}
	r := resp.Results[0]
	if !r.Incomplete {
		t.Fatal("fixture no longer produces a partial scan; this test cannot cover the case")
	}
	if len(r.NotExamined) == 0 {
		t.Fatal("notExamined was not forwarded — every partial scan would revert to the " +
			"generic caveat, including the metadata case where that contradicts the findings")
	}
	// Assert SHAPE, not exact strings: the vocabulary is the engine's and may gain entries.
	// What must hold is that a cause arrives, that it is one the CLIENTS map to a sentence,
	// and that the path is per-file rather than a whole-run summary.
	ne := r.NotExamined[0]
	if ne.Cause == "" {
		t.Error("cause is empty; the client cannot choose its wording")
	}
	// The engine's documented taxonomy at v2.4.1 (pkg/scan.NotExaminedFile.Cause). A cause
	// outside this set means upstream added one and every client needs a new sentence, or it
	// renders as the generic fallback.
	//
	// Kotlin mirrors this list as NotExaminedInfo.DOCUMENTED_CAUSES and has a test asserting
	// each one maps to its own sentence. Swift's NotExaminedInfo.sentence switch is missing
	// "not a regular file", which therefore renders as the generic fallback on iOS.
	known := map[string]bool{
		"cannot read": true, "cannot parse": true,
		"no body text (metadata still scanned)": true, "coverage cut short": true,
		"symlink not followed": true, "file too large to scan": true,
		"not a regular file": true,
	}
	if !known[ne.Cause] {
		t.Errorf("cause %q is outside the engine's documented set — add a sentence for it in "+
			"ScanModels.kt (NotExaminedInfo) and ScanModels.swift, or it renders as the "+
			"generic fallback on both platforms", ne.Cause)
	}
	if ne.Path == "" {
		t.Error("path is empty; per-file attribution is the point of this field")
	}
	if ne.Detail == "" {
		t.Log("note: detail was empty for this cause (allowed — the client falls back to the cause)")
	}
}
