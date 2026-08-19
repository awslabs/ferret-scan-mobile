// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"encoding/json"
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
// COVERAGE LIMIT, stated rather than implied: these assert the WIRE CONTRACT
// (the JSON key and that a complete scan carries no stale reason). They do NOT
// cover the copy `fr.IncompleteReason = result.IncompleteReason` — deleting that
// line still compiles and these still pass. Provoking a genuinely partial scan
// deterministically needs a fixture that trips an engine limit, which does not
// exist here yet; the removal-of-the-field case IS caught, since this file then
// fails to build. Tracked in docs/backlog.md.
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
