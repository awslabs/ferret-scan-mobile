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

// A TRIPWIRE for the one finding field that is NOT behind the mask gate.
//
// scan.go copies MatchText and ContextBefore/After only when req.ShowMatch is set,
// because those carry raw file content. Rationale is copied UNCONDITIONALLY
// (scan.go:256), and both UIs render it with no reveal check — FindingRow.swift
// draws it on a masked row. That asymmetry is deliberate and it is only safe while
// the rationale is value-free BY CONSTRUCTION: upstream builds it from the type,
// the names of the checks that passed or failed, and a context-impact percentage,
// never from the matched text. The engine's own validator contract says so
// ("Rationale must NOT include the raw matched value").
//
// The reason to spend a test on a property upstream promises: the promise is not
// ours, the field is prose rather than a typed shape, and it CHANGES. v2.4.3
// (#536) rewrote rationale generation to add per-validator proofs — bank_account's
// mod-97, address's street-suffix requirement, cloudresources' and secrets' checks
// — precisely the kind of "quote the evidence" work whose next honest step is to
// quote the value it proves. Nothing in this repo would notice: masked stays
// masked, showMatch stays false, no existing assertion reads the prose, and the
// finding renders with the leak sitting next to the mask that hides the same
// digits.
//
// So this asserts the invariant rather than the wording. It deliberately does NOT
// pin rationale strings: upstream is expected to keep improving them, and a golden
// here would fail on every enrichment and get updated without being read, which is
// how a real leak would get waved through.
//
// FAILS when a rationale echoes its own value → the mask gate has a hole, and
// FindingRow must stop rendering rationale unmasked (or the facade must strip it)
// before the next release ships.
func TestRationaleNeverEchoesTheValueItDescribes(t *testing.T) {
	// One value per validator family that v2.4.3 touched, plus SSN as the control
	// (its rationale was already the richest). All synthetic: the card is the
	// canonical Visa test number, the AWS key is Amazon's documented example, the
	// IBAN is the ISO example, and the SSN is drawn from the 4xx test range.
	secrets := map[string]string{
		"SSN":            "412-73-6601",
		"Visa":           "4111111111111111",
		"AWS access key": "AKIAIOSFODNN7EXAMPLE",
		"IBAN":           "GB82WEST12345698765432",
		"email":          "marta.kowalczyk@example.com",
	}

	var body strings.Builder
	for label, v := range secrets {
		body.WriteString(label + ": " + v + "\n")
	}

	dir := t.TempDir()
	path := filepath.Join(dir, "rationale-probe.txt")
	if err := os.WriteFile(path, []byte(body.String()), 0o600); err != nil {
		t.Fatalf("could not write the probe file: %v", err)
	}

	// showMatch:false is the whole point — this is the masked-by-default path the
	// app uses everywhere except an explicit per-finding reveal.
	req, err := json.Marshal(map[string]any{
		"paths":       []string{path},
		"showMatch":   false,
		"sensitivity": "medium",
	})
	if err != nil {
		t.Fatalf("could not encode the request: %v", err)
	}

	var resp struct {
		Results []struct {
			Error    string `json:"error"`
			Findings []struct {
				Type      string `json:"type"`
				Masked    string `json:"masked"`
				MatchText string `json:"matchText"`
				Rationale string `json:"rationale"`
			} `json:"findings"`
		} `json:"results"`
	}
	if err := json.Unmarshal([]byte(ScanDocuments(string(req))), &resp); err != nil {
		t.Fatalf("could not decode the response: %v", err)
	}

	found := 0
	withRationale := 0
	for _, r := range resp.Results {
		if r.Error != "" {
			t.Fatalf("the probe file did not scan (%s) — this test would pass vacuously", r.Error)
		}
		for _, f := range r.Findings {
			found++
			if f.Rationale != "" {
				withRationale++
			}
			// The gate itself, asserted alongside: if showMatch stopped being
			// honored, every conclusion below would be about the wrong build.
			if f.MatchText != "" {
				t.Errorf("%s: matchText is populated with showMatch=false — the mask gate is open: %q",
					f.Type, f.MatchText)
			}
			for label, v := range secrets {
				if strings.Contains(f.Rationale, v) {
					t.Errorf("%s: rationale echoes the raw %s value, which the UI renders unmasked "+
						"next to masked=%q. Rationale: %q", f.Type, label, f.Masked, f.Rationale)
				}
			}
		}
	}

	// Both guards are anti-vacuity: an engine that stopped detecting, or one that
	// stopped populating Rationale (FileOptions.Explain silently dropped), would
	// otherwise make every assertion above trivially true.
	if found == 0 {
		t.Fatal("no findings in the probe file — the fixture no longer triggers anything, " +
			"so this test proves nothing. Fix the fixture, do not delete the test.")
	}
	if withRationale == 0 {
		t.Fatalf("%d findings and not one carried a rationale — FileOptions.Explain is no longer "+
			"reaching the engine, so the field this test guards is untested", found)
	}
	t.Logf("%d findings, %d carrying a rationale, none echoing its value", found, withRationale)
}
