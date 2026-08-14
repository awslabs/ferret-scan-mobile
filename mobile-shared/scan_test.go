// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

func decodeScan(t *testing.T, s string) scanResponse {
	t.Helper()
	var r scanResponse
	if err := json.Unmarshal([]byte(s), &r); err != nil {
		t.Fatalf("scan response not valid JSON: %v\n%s", err, s)
	}
	return r
}

func TestScanDocuments_DetectsAndMasks(t *testing.T) {
	dir := t.TempDir()
	// Reserved documentation values — safe test data.
	f := filepath.Join(dir, "leak.txt")
	mustWrite(t, f, "Contact jordan@example.com about card 5500-0000-0000-0004.\n")

	req, _ := json.Marshal(scanRequest{Paths: []string{f}})
	resp := decodeScan(t, ScanDocuments(string(req)))

	if resp.Error != "" {
		t.Fatalf("unexpected fatal error: %s", resp.Error)
	}
	if len(resp.Results) != 1 {
		t.Fatalf("want 1 file result, got %d", len(resp.Results))
	}
	fr := resp.Results[0]
	if fr.FindingCount == 0 {
		t.Fatal("expected at least one finding (email/credit card)")
	}
	// Default must NOT leak raw values.
	for _, find := range fr.Findings {
		if find.MatchText != "" {
			t.Errorf("MatchText should be empty when ShowMatch is false, got %q", find.MatchText)
		}
		if find.Masked == "" {
			t.Errorf("masked preview should never be empty")
		}
		// A masked value must not contain the raw digits/letters it stands for.
		if strings.Contains(find.Masked, "5500") || strings.ContainsAny(find.Masked, "jordan") {
			t.Errorf("masked value leaked characters: %q", find.Masked)
		}
	}
}

func TestScanDocuments_ShowMatchRevealsRaw(t *testing.T) {
	dir := t.TempDir()
	f := filepath.Join(dir, "leak.txt")
	mustWrite(t, f, "email jordan@example.com here\n")

	req, _ := json.Marshal(scanRequest{Paths: []string{f}, ShowMatch: true, Checks: []string{"EMAIL"}})
	resp := decodeScan(t, ScanDocuments(string(req)))

	if len(resp.Results) != 1 || resp.Results[0].FindingCount == 0 {
		t.Fatalf("expected an email finding, got %+v", resp.Results)
	}
	found := false
	for _, find := range resp.Results[0].Findings {
		if find.MatchText != "" {
			found = true
		}
	}
	if !found {
		t.Error("ShowMatch=true should populate MatchText")
	}
}

// The order of emitted findings must be DETERMINISTIC and identical between a
// masked scan and a ShowMatch reveal re-scan of the same file. The mobile
// clients derive a finding's identity partly from its position, so an unstable
// order made a revealed row's id change out from under the reveal-tracking sets
// (the "tap the eye twice" bug). Guards the sort.SliceStable in ScanDocuments.
func TestScanDocuments_FindingOrderDeterministicAcrossReveal(t *testing.T) {
	dir := t.TempDir()
	f := filepath.Join(dir, "mixed.txt")
	// Several validators across several lines, so the engine's concurrent
	// completion order would otherwise reshuffle emission order between scans.
	mustWrite(t, f, "email: jordan@example.com\nssn: 856-45-6789\n"+
		"card: 4111 1111 1111 1111\nphone: 206-555-0123\nssn2: 274-98-1234\n")
	checks := []string{"EMAIL", "SSN", "CREDIT_CARD", "PHONE"}

	// A stable per-finding key from ShowMatch-invariant fields (NOT position).
	key := func(fnd finding) string {
		return fmt.Sprintf("%d|%s|%s|%s", fnd.Line, fnd.Type, fnd.Validator, fnd.Masked)
	}
	order := func(showMatch bool) []string {
		req, _ := json.Marshal(scanRequest{Paths: []string{f}, ShowMatch: showMatch, Checks: checks})
		resp := decodeScan(t, ScanDocuments(string(req)))
		if len(resp.Results) != 1 {
			t.Fatalf("expected 1 result, got %d", len(resp.Results))
		}
		var ks []string
		for _, fnd := range resp.Results[0].Findings {
			ks = append(ks, key(fnd))
		}
		return ks
	}

	// Run the masked scan a few times: each run must produce the identical order
	// (proves determinism, not just masked==revealed by luck of one run).
	base := order(false)
	if len(base) < 2 {
		t.Fatalf("expected multiple findings, got %d", len(base))
	}
	for i := 0; i < 3; i++ {
		if got := order(false); !equalStrings(got, base) {
			t.Errorf("masked scan order not deterministic: run %d = %v, base = %v", i, got, base)
		}
	}
	// The reveal (ShowMatch) scan must emit the SAME order as the masked scan.
	if got := order(true); !equalStrings(got, base) {
		t.Errorf("reveal re-scan reordered findings vs masked scan:\n reveal = %v\n masked = %v", got, base)
	}
}

func equalStrings(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func TestScanDocuments_CleanFileNoFindings(t *testing.T) {
	dir := t.TempDir()
	f := filepath.Join(dir, "clean.txt")
	mustWrite(t, f, "the quick brown fox jumps over the lazy dog\n")

	req, _ := json.Marshal(scanRequest{Paths: []string{f}})
	resp := decodeScan(t, ScanDocuments(string(req)))
	if resp.Error != "" {
		t.Fatalf("unexpected error: %s", resp.Error)
	}
	if resp.Results[0].FindingCount != 0 {
		t.Errorf("clean file should have 0 findings, got %d", resp.Results[0].FindingCount)
	}
	if resp.FilesWithHits != 0 {
		t.Errorf("FilesWithHits should be 0, got %d", resp.FilesWithHits)
	}
}

func TestScanDocuments_ErrorPaths(t *testing.T) {
	if e := decodeScan(t, ScanDocuments("{bad")).Error; e == "" {
		t.Error("expected error for bad JSON")
	}
	if e := decodeScan(t, ScanDocuments(`{"paths":[]}`)).Error; e == "" {
		t.Error("expected error for empty paths")
	}
}

// A panic inside ScanDocuments must cross the bind boundary as a valid JSON
// error string, never "" (which would decode to empty results and read as
// "clean"). Regression guard for the named-return + recover contract.
func TestScanDocuments_PanicReturnsJSONError(t *testing.T) {
	panicHookForTest = func() { panic("boom") }
	defer func() { panicHookForTest = nil }()

	out := ScanDocuments(`{"paths":["/whatever"]}`)
	if out == "" {
		t.Fatal("panic produced empty string across the boundary; named-return recover contract broken")
	}
	resp := decodeScan(t, out)
	if !strings.Contains(resp.Error, "panic") {
		t.Errorf("expected panic error in response, got %q", resp.Error)
	}
}

func TestMaskValue(t *testing.T) {
	cases := map[string]string{
		"5500-0000-0000-0004": "••••-••••-••••-••••",
		"jordan@example.com":  "••••••@•••••••.•••",
		"123-45-6789":         "•••-••-••••",
		"":                    "",
	}
	for in, want := range cases {
		if got := maskValue(in); got != want {
			t.Errorf("maskValue(%q) = %q, want %q", in, got, want)
		}
	}
	// Long values are truncated with an ellipsis.
	long := strings.Repeat("a", 100)
	if got := maskValue(long); !strings.HasSuffix(got, "…") {
		t.Errorf("long value should be truncated with …, got %q", got)
	}
}

// Symbol-dense secrets (e.g. the SECRETS validator's matches) must not leak
// their non-separator symbols through the "always safe" Masked field: only the
// small allowlist of shape separators may survive, everything else is '•'.
func TestMaskValue_DoesNotLeakSecretSymbols(t *testing.T) {
	cases := map[string]string{
		"p@$$w0rd!X#":   "•@•••••••••",   // @ preserved (separator); $, !, # masked
		"hunter2!":      "••••••••",      // trailing ! must be masked, not revealed
		"a_b*c=d":       "•••••••",       // _, *, = are not separators → masked
		"AKIA/EXAMPLE":  "••••/•••••••",  // / kept as a separator, letters masked
		"key:secretval": "•••:•••••••••", // : kept, value masked
	}
	for in, want := range cases {
		if got := maskValue(in); got != want {
			t.Errorf("maskValue(%q) = %q, want %q", in, got, want)
		}
	}
}
