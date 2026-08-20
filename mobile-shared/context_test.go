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

// Guards the pkg/scan migration's load-bearing field. The facade moved off
// ferret-scan's internal packages onto the public pkg/scan API; the one thing
// pkg/scan did not expose was a match's surrounding text, which the on-device AI
// second opinion uses to tell a live value from a form example. Upstream added
// ContextBefore/ContextAfter for exactly this (engine aed0678, requested in
// docs/upstream-request-pkg-scan-context.md).
//
// Asserted through the FACADE'S JSON, not the Go struct, because that is what the
// apps decode: a mapping regression would compile, pass every Kotlin/Swift test,
// and silently leave the AI judging bare values with no context — the failure mode
// that made this a blocker rather than a nice-to-have.
//
// Note pkg/scan documents these as MAY BE EMPTY per field (METADATA gives FullLine
// only; multi-line SECRETS types give none), so this uses a validator that does
// record context — the point is that the plumbing carries it, not that every
// finding has it.
func TestContextReachesTheFacadeJSON(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "notes.txt")
	if err := os.WriteFile(p,
		[]byte("Corporate card 4111-1111-1111-1111 expires soon\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	req, _ := json.Marshal(scanRequest{Paths: []string{p}, ShowMatch: true})
	var sr struct {
		Results []struct {
			Findings []struct {
				Type          string `json:"type"`
				ContextBefore string `json:"contextBefore"`
				ContextAfter  string `json:"contextAfter"`
			} `json:"findings"`
		} `json:"results"`
	}
	if err := json.Unmarshal([]byte(ScanDocuments(string(req))), &sr); err != nil {
		t.Fatal(err)
	}
	found := false
	for _, f := range sr.Results[0].Findings {
		t.Logf("%s before=%q after=%q", f.Type, f.ContextBefore, f.ContextAfter)
		if strings.Contains(f.ContextBefore, "Corporate card") &&
			strings.Contains(f.ContextAfter, "expires soon") {
			found = true
		}
	}
	if !found {
		t.Fatal("no finding carried the surrounding context")
	}
}

// The masked path must NOT carry context. It is raw file content — the engine's own
// doc calls it "exactly as sensitive as Text and frequently more revealing, since a
// line of prose around a value can identify the person the value belongs to" — so it
// is gated behind ShowMatch with the raw value, never emitted in a masked finding
// (SPEC §7.2).
func TestContextAbsentWhenMasked(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "notes.txt")
	os.WriteFile(p, []byte("Corporate card 4111-1111-1111-1111 expires soon\n"), 0o600)
	req, _ := json.Marshal(scanRequest{Paths: []string{p}}) // ShowMatch defaults false
	var sr struct {
		Results []struct {
			Findings []struct {
				ContextBefore string `json:"contextBefore"`
				ContextAfter  string `json:"contextAfter"`
				MatchText     string `json:"matchText"`
			} `json:"findings"`
		} `json:"results"`
	}
	json.Unmarshal([]byte(ScanDocuments(string(req))), &sr)
	for _, f := range sr.Results[0].Findings {
		if f.ContextBefore != "" || f.ContextAfter != "" || f.MatchText != "" {
			t.Errorf("masked finding leaked raw content: before=%q after=%q match=%q",
				f.ContextBefore, f.ContextAfter, f.MatchText)
		}
	}
}
