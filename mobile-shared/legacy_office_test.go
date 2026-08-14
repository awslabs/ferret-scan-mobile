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

// Legacy MS Office (.doc/.xls/.ppt, the OLE Compound File formats) became
// scannable in engine v2.3.0. These formats are the reason the engine gained
// the mscfb/msoleps dependencies. This test proves the capability reaches the
// MOBILE FACADE — the exact FindDocuments/ScanDocuments path both apps call —
// rather than only the engine internals, which have their own golden coverage.
//
// The fixture is a COMMITTED binary (testdata/legacy-report.doc, 2.5 KB): a real
// OLE2 container that `file` identifies as "Composite Document File V2 Document
// … Title: Quarterly Review, Author: Jane Analyst".
//
// It used to be synthesized in-process by the engine's internal/olefixture. That
// import died with the move to the public pkg/scan API — Go forbids importing
// another module's internal/, which is the whole reason this repo can now be a
// normal module. The generator is 844 lines of OLE2 container-writing; copying it
// here would duplicate engine logic we would then have to maintain, so the fixture
// it produces is committed instead. Regenerate (only if the engine's OLE writer
// changes in a way this test should track) with a throwaway program inside an
// engine checkout:
//
//	doc := olefixture.LegacyDoc(
//	    "Quarterly summary follows.\r"+
//	        "Employee SSN: 449-87-4100 on file.\r"+
//	        "Card 4532-0151-1283-0366 expires soon.\r",
//	    map[uint32]string{
//	        olefixture.PropAuthor:     "Jane Analyst",
//	        olefixture.PropLastAuthor: "Ops Reviewer",
//	        olefixture.PropAppName:    "Microsoft Word 97",
//	        olefixture.PropTitle:      "Quarterly Review",
//	    })
//
// The values inside are synthetic: an invented name and AWS-style test SSN/card
// numbers, nothing real.
func TestLegacyDoc_ScansThroughFacade(t *testing.T) {
	// Copy the fixture into a temp dir so the finder walks a directory containing
	// exactly one file (and so the test never writes into testdata/).
	dir := t.TempDir()
	path := filepath.Join(dir, "report.doc")
	doc, err := os.ReadFile(filepath.Join("testdata", "legacy-report.doc"))
	if err != nil {
		t.Fatalf("reading fixture: %v", err)
	}
	if err := os.WriteFile(path, doc, 0o600); err != nil {
		t.Fatalf("writing fixture: %v", err)
	}

	// 1. The finder must classify the legacy .doc as scannable (before v2.3.0
	//    it was skipped as an unsupported type).
	var fr struct {
		TotalFiles int `json:"totalFiles"`
		Documents  []struct {
			Name string `json:"name"`
		} `json:"documents"`
		SkippedFiles []struct {
			Name   string `json:"name"`
			Reason string `json:"reason"`
		} `json:"skippedFiles"`
	}
	req, _ := json.Marshal(findRequest{Root: dir})
	if err := json.Unmarshal([]byte(FindDocuments(string(req))), &fr); err != nil {
		t.Fatalf("finder decode: %v", err)
	}
	if len(fr.Documents) != 1 {
		for _, s := range fr.SkippedFiles {
			t.Logf("  skipped %s: %s", s.Name, s.Reason)
		}
		t.Fatalf("legacy .doc not scannable: %d documents, %d skipped",
			len(fr.Documents), len(fr.SkippedFiles))
	}

	// 2. The scanner must surface findings from BOTH halves of the container:
	//    the WordDocument body and the SummaryInformation property stream.
	var sr struct {
		TotalFindings int `json:"totalFindings"`
		Results       []struct {
			Error    string `json:"error"`
			Findings []struct {
				Type   string `json:"type"`
				Masked string `json:"masked"`
			} `json:"findings"`
		} `json:"results"`
	}
	sreq, _ := json.Marshal(scanRequest{Paths: []string{path}})
	if err := json.Unmarshal([]byte(ScanDocuments(string(sreq))), &sr); err != nil {
		t.Fatalf("scan decode: %v", err)
	}
	if len(sr.Results) == 0 {
		t.Fatal("no scan results")
	}
	if e := sr.Results[0].Error; e != "" {
		t.Fatalf("scan error: %s", e)
	}

	types := map[string]bool{}
	for _, f := range sr.Results[0].Findings {
		types[f.Type] = true
		// Privacy invariant holds on this new path: the raw SSN must never
		// appear in a masked (showMatch=false) finding.
		if strings.Contains(f.Masked, "449-87-4100") {
			t.Errorf("LEAK: full SSN in masked field %q", f.Masked)
		}
	}

	// Body half — completely unscannable before v2.3.0.
	if !types["SSN"] {
		t.Errorf("SSN from WordDocument body not found; types=%v", mapKeys(types))
	}
	// Property-stream (metadata) half.
	meta := false
	for k := range types {
		if strings.Contains(k, "AUTHOR") || strings.Contains(k, "APPLICATION") || strings.Contains(k, "PERSON") {
			meta = true
			break
		}
	}
	if !meta {
		t.Errorf("no property-stream metadata surfaced; types=%v", mapKeys(types))
	}
}

func mapKeys(m map[string]bool) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	return out
}
