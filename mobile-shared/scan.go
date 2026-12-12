// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"sort"
	"strings"

	"github.com/awslabs/ferret-scan/v2/pkg/scan"
)

// scanRequest is the JSON payload accepted by ScanDocuments.
type scanRequest struct {
	// Paths is the list of file paths to scan (typically the paths returned
	// by FindDocuments). Each is scanned independently.
	Paths []string `json:"paths"`
	// Checks selects validators; empty or ["all"] runs every validator.
	Checks []string `json:"checks"`
	// ShowMatch, when true, includes the raw matched substring in each finding.
	// Default false: findings carry only a masked, shape-preserving preview so
	// the results are safe to display/share without leaking the sensitive value.
	ShowMatch bool `json:"showMatch"`
}

// finding is one detection surfaced to the UI. By default it carries no raw
// sensitive bytes — only a masked preview plus classification metadata.
type finding struct {
	Type            string `json:"type"`            // e.g. "SSN", "VISA", "EMAIL"
	Validator       string `json:"validator"`       // validator that produced it
	Confidence      string `json:"confidence"`      // "HIGH" | "MEDIUM" | "LOW"
	ConfidenceScore int    `json:"confidenceScore"` // 0-100
	Line            int    `json:"line"`            // 1-based line number
	Masked          string `json:"masked"`          // shape-preserving mask, always safe
	MatchText       string `json:"matchText"`       // raw value; empty unless showMatch
	Rationale       string `json:"rationale"`       // plain-language "why flagged"
	Verdict         string `json:"verdict"`         // likely_real | likely_test | uncertain
	// Surrounding context (raw file text near the match), included ONLY when
	// showMatch is true — same sensitivity as MatchText. Lets an on-device
	// consumer judge the match in context. Empty when showMatch is false.
	ContextBefore string `json:"contextBefore"`
	ContextAfter  string `json:"contextAfter"`
	// EmbeddedPart is the name of the file inside the scanned file that this finding
	// was found in: a picture stored in a Word file ("image1.jpg"), a document
	// attached to another ("attachment.docx"). Empty for a finding in the scanned
	// file itself. See embeddedPartName for where it comes from and what it is not.
	//
	// It is a name chosen by whoever wrote the scanned file, so a consumer treats it
	// as untrusted text, like the file's own name. It is not sensitive in the way
	// MatchText is, and is present on a masked scan.
	EmbeddedPart string `json:"embeddedPart"`
}

// fileResult groups the findings for a single scanned file.
type fileResult struct {
	Path         string `json:"path"`
	Name         string `json:"name"`
	FindingCount int    `json:"findingCount"`
	High         int    `json:"high"`
	Medium       int    `json:"medium"`
	Low          int    `json:"low"`
	Incomplete   bool   `json:"incomplete"` // scan did not fully complete
	// Why the scan was partial, verbatim from the engine. The boolean alone lets
	// the UI say "results may be partial" but not WHY, which is the difference
	// between a caveat a user can act on and one they cannot. Empty when
	// Incomplete is false, and possibly empty even when true — the engine does
	// not guarantee a reason for every partial scan.
	IncompleteReason string `json:"incompleteReason"`
	// Per-file, structured coverage disclosure — engine v2.4.0's scan.NotExamined
	// (upstream #391/#482). Strictly better than IncompleteReason above, which is one
	// prose line for the whole run and degrades to "2 of 3 files" the moment more than
	// one file is affected, naming none of them.
	//
	// Kept ALONGSIDE the reason rather than replacing it: the engine does not promise a
	// NotExamined entry for every partial scan, so the prose line is still the fallback.
	// Empty for a fully-examined file.
	NotExamined []notExamined `json:"notExamined"`
	Error       string        `json:"error"` // per-file error; empty on success
	Findings    []finding     `json:"findings"`
}

// notExamined mirrors scan.NotExaminedFile for the JSON boundary.
//
// `Cause` is one of a documented fixed set of strings, deliberately NOT an enum on our
// side: the engine renders the identical strings in the CLI, so a value we show in-app
// matches what an operator reads in a terminal, with no mapping table to drift. The one
// that changes behaviour is "no body text (metadata still scanned)" — that file's
// metadata WAS scanned and may already have produced findings, so the UI must not call
// it unread.
//
// `Detail` is documented payload-free ("permission denied", which bound fired), unlike
// IncompleteReason which embeds the absolute path.
type notExamined struct {
	Path   string `json:"path"`
	Cause  string `json:"cause"`
	Detail string `json:"detail"`
}

// scanResponse is the JSON returned by ScanDocuments.
type scanResponse struct {
	Results       []fileResult `json:"results"`
	TotalFindings int          `json:"totalFindings"`
	FilesWithHits int          `json:"filesWithHits"`
	Error         string       `json:"error"` // fatal error; empty on success
	// Truncated is true when a facade cap cut the request short, so Results does NOT
	// cover everything asked for. A consumer must treat a truncated response as
	// incomplete, never as "clean". TruncationNote says what was cut and by how much.
	Truncated      bool   `json:"truncated"`
	TruncationNote string `json:"truncationNote,omitempty"`
}

// Facade limits. A mobile process has a hard memory ceiling and the request comes
// across a bind boundary, so every unbounded input needs a bound.

// maxScanPaths caps len(scanRequest.Paths). Each path costs a result entry in the
// response; beyond this the request is cut and the response says so. A variable so a
// test can lower it.
var maxScanPaths = 10000

const (
	// scanMaxLiveBytes is passed to the engine as FileOptions.MaxLiveBytes: the cap on
	// extracted content held in memory at once (a large container can extract to many
	// times its own size). 256 MiB leaves headroom under the per-app memory limit that
	// iOS enforces on a foreground app on current devices, while staying well above
	// ordinary documents. The engine default is unlimited.
	scanMaxLiveBytes int64 = 256 << 20
)

// findingLess is the TOTAL order that gives finding identity its stability.
//
// Extracted from the sort closure so it can be tested directly. Exercised only through a real
// scan, the tiebreak below is untestable: pkg/scan decides the input order, and for the
// colliding case it happens to emit source order, which sort.SliceStable then preserves — so a
// scan-level test passes with or without the tiebreak and proves nothing.
//
// The fifth key is the raw text, and that is deliberate. The four visible keys (line, type,
// validator, masked) COLLIDE for two different values on one line that mask to the same shape —
// two distinct SSNs, say. Without a further key those two are "equal", sort.SliceStable keeps
// whatever order the engine emitted, and pkg/scan promises no order: so they can swap between
// scans, and a reveal would attach each raw value to the other one's row. Upstream #321
// describes this and calls it indistinguishable "by any consumer".
//
// It is not indistinguishable here. pkg/scan.FileOptions has no ShowMatch — Finding.Text is
// populated on EVERY scan — so showMatch is this facade's choice about what to FORWARD, not a
// limit on what it receives. Ordering on Text is therefore identical between a masked scan and
// a reveal re-scan, while the raw value still never crosses the boundary unless asked for.
//
// After the text comes the engine's source label (Finding.Filename), because the text can
// collide too. A document that stores one picture twice reports each of the picture's values
// twice, on the same line of each picture's own metadata: the two findings agree on every key
// above and differ only in the part they were found in (measured: 4 such pairs in a Word file
// holding the same JPEG as image1.jpg and image2.jpg). The label is forwarded as EmbeddedPart,
// so without this key the part named on a row could change between the masked scan and the
// reveal re-scan. The label of a file's own findings is its path, which is the same for all
// of them, so this key changes the order of nothing that was ordered before it existed.
func findingLess(a, b scan.Finding) bool {
	if a.LineNumber != b.LineNumber {
		return a.LineNumber < b.LineNumber
	}
	if a.Type != b.Type {
		return a.Type < b.Type
	}
	if a.Validator != b.Validator {
		return a.Validator < b.Validator
	}
	if ma, mb := maskValue(a.Text), maskValue(b.Text); ma != mb {
		return ma < mb
	}
	// The raw text is never emitted by this comparison: it is used only to order.
	if a.Text != b.Text {
		return a.Text < b.Text
	}
	// Final tiebreak: the engine's source label.
	return a.Filename < b.Filename
}

// maxEmbeddedPartRunes bounds the embedded part name forwarded with a finding.
//
// The name is the last element of a ZIP entry name, which the author of the scanned file
// chooses, and a ZIP entry name can be 65,535 bytes long. The name rides on every finding
// of that part, so without a bound a crafted document decides how large a response the app
// has to hold in memory. The apps show the name on one line, which needs far less.
const maxEmbeddedPartRunes = 120

// embeddedPartName returns the name of the embedded part the engine attributes a finding
// to, or "" when the finding is in the scanned file itself.
//
// The engine says where a finding came from in scan.Finding.Filename. For the scanned
// file's own findings that is the path it was given. For a finding inside a file embedded
// in it (a picture in an Office document, a document attached to another) it is
// "<base name of the scanned file> -> <base name of the part>". The preprocessor that read
// the archive member builds that label; it is not read out of the file's text
// (ProcessEmbeddedMedia in the engine's internal/preprocessors).
//
// The prefix is matched whole, base name and arrow, against the path this facade asked
// for. A file that merely has " -> " in its own name is therefore not mistaken for a part:
// its own findings carry its path, which does not start with its base name followed by
// another arrow.
//
// What the result is NOT:
//   - Not a path. It is the last element of the part's name inside the archive, so two
//     parts in different folders of one document can share it.
//   - Not nested. A picture inside an attached document is reported under the attachment's
//     name: the engine labels one level.
//   - Not complete. A finding another validator raises from a part's metadata text (a
//     person's name in a picture's Artist field) carries the scanned file's own path, so
//     it returns "" here. Measured on engine v2.7.0, v2.8.0 and v2.9.0
//     (awslabs/ferret-scan#1196, open).
func embeddedPartName(filename, path string) string {
	part, ok := strings.CutPrefix(filename, baseName(path)+" -> ")
	if !ok {
		return ""
	}
	runes := 0
	for i := range part {
		if runes == maxEmbeddedPartRunes {
			return part[:i] + "…"
		}
		runes++
	}
	return part
}

// ScanDocuments runs ferret-scan's detection engine over each path in the
// request and returns, as a JSON string, what was detected in each file. This
// is the "what's inside" companion to FindDocuments.
//
// Safety: matched values are masked by default (ShowMatch=false). The masked
// preview preserves shape (length + separators) but reveals no characters, so
// results are safe to render and share. Set ShowMatch=true to include raw
// values (e.g. behind an explicit "reveal" toggle in the UI).
//
// gomobile-exported: string in, string out. Never panics across the boundary.
//
// The result is a named return so the deferred recover can rewrite it: mutating
// the local resp in a defer does NOT change an unnamed return value that was
// never assigned (a recovered panic would otherwise return ""), so on panic we
// re-marshal the error into `out` explicitly.
func ScanDocuments(reqJSON string) (out string) {
	resp := scanResponse{Results: []fileResult{}}

	defer func() {
		if r := recover(); r != nil {
			resp.Error = fmt.Sprintf("panic: %v", r)
			out = marshal(resp)
		}
	}()

	if panicHookForTest != nil {
		panicHookForTest()
	}

	var req scanRequest
	if err := json.Unmarshal([]byte(reqJSON), &req); err != nil {
		resp.Error = fmt.Sprintf("invalid request JSON: %v", err)
		return marshal(resp)
	}
	if len(req.Paths) == 0 {
		resp.Error = "paths is required"
		return marshal(resp)
	}

	// scan.ScanFile normalizes an empty list to "all" itself, but be explicit so
	// the intent is readable at the call site.
	checks := req.Checks
	if len(checks) == 0 {
		checks = []string{"all"}
	}

	paths := req.Paths
	if len(paths) > maxScanPaths {
		resp.Truncated = true
		resp.TruncationNote = fmt.Sprintf("request had %d paths; only the first %d were scanned and %d were NOT scanned",
			len(paths), maxScanPaths, len(paths)-maxScanPaths)
		paths = paths[:maxScanPaths]
	}

	// One context for the whole request. The engine's public API takes a
	// context.Context but does not currently observe cancellation; the mobile
	// clients cancel by abandoning the call, so Background is correct and honest
	// here rather than a TODO.
	ctx := context.Background()

	for _, path := range paths {
		fr := fileResult{Path: path, Name: baseName(path), Findings: []finding{}}

		// Public API. Preprocessors (PDF/DOCX/XLSX/image extraction) are enabled
		// inside ScanFile, and the default config is loaded there too, so neither
		// is passed. Explain attaches rationale + verdict.
		result, err := scan.ScanFile(ctx, path, scan.FileOptions{
			Checks:    checks,
			Explain:   true,
			LogWriter: io.Discard, // never emit progress/payload to logs
			// Built-in defaults only. Without this the engine discovers a config
			// from the process working directory, so detection would depend on an
			// ambient file rather than on what this app ships.
			DisableConfigDiscovery: true,
			MaxLiveBytes:           scanMaxLiveBytes,
		})
		if err != nil {
			fr.Error = err.Error()
			resp.Results = append(resp.Results, fr)
			continue
		}

		fr.Incomplete = result.Incomplete
		fr.IncompleteReason = result.IncompleteReason
		for _, ne := range result.NotExamined {
			fr.NotExamined = append(fr.NotExamined, notExamined{
				Path: ne.Path, Cause: ne.Cause, Detail: ne.Detail,
			})
		}

		// Emit findings in a DETERMINISTIC, content-derived order. The engine
		// aggregates matches in concurrent-validator-goroutine completion order
		// (and even launches validators in Go-map iteration order), so
		// result.Findings is NOT stable across two scans of the same file. The
		// mobile clients derive a finding's identity partly from its position
		// (ordinal), and reveal re-scans the file with ShowMatch=true — so an
		// unstable order made a finding's id change when a reveal landed, silently
		// reverting the just-revealed row to masked (the "tap the eye twice" bug)
		// and mis-keying the on-device AI verdict overlay. A total order over every
		// scan of the same file keeps identities put.
		//
		// THE RAW TEXT IS A KEY, and that is the point. The four visible keys
		// (line, type, validator, masked) COLLIDE for two different values on one line
		// that mask to the same shape — two distinct SSNs, say. `sort.SliceStable`
		// preserves input order for equal elements, and pkg/scan promises no order, so
		// those two findings could swap between scans: on reveal the app would attach
		// each raw value to the other one's row. Upstream #321 describes exactly this
		// and calls it indistinguishable "by any consumer".
		//
		// It is NOT indistinguishable here. pkg/scan.FileOptions has no ShowMatch —
		// `Finding.Text` is populated on EVERY scan — so `showMatch` is this facade's
		// own choice about what to FORWARD, not a limit on what it receives. Sorting on
		// Text is therefore stable between a masked scan and a reveal re-scan, while the
		// raw value still never crosses the boundary unless the caller asked for it.
		// The engine's source label breaks the tie that is left, between the same value
		// in two embedded parts; findingLess says why.
		//
		// MUST SURVIVE any future engine migration: pkg/scan makes no ordering promise,
		// so this sort is the only thing holding finding identity stable.
		sort.SliceStable(result.Findings, func(i, j int) bool {
			return findingLess(result.Findings[i], result.Findings[j])
		})

		for _, m := range result.Findings {
			tier := confidenceTierName(m.Confidence)
			f := finding{
				Type:            m.Type,
				Validator:       m.Validator,
				Confidence:      tier,
				ConfidenceScore: int(m.Confidence),
				Line:            m.LineNumber,
				Masked:          maskValue(m.Text),
				// Rationale/Verdict come straight off the public Finding now
				// (populated because FileOptions.Explain is set above), rather than
				// via internal/explain.FromMatch.
				Rationale: m.Rationale,
				Verdict:   m.Verdict,
				// Which file inside this one the finding is in, if any. Sent on a
				// masked scan too: it names a part of the file, not a value in it.
				EmbeddedPart: embeddedPartName(m.Filename, path),
			}
			if req.ShowMatch {
				f.MatchText = m.Text
				// Surrounding context is raw file text — same sensitivity as the
				// match, so only when showMatch is set. Either field may be empty:
				// per pkg/scan's contract that means "not recorded" (METADATA gives
				// FullLine only; multi-line SECRETS types give none), NOT that the
				// value stood alone. Consumers treat empty as "no context to show".
				f.ContextBefore = m.ContextBefore
				f.ContextAfter = m.ContextAfter
			}
			switch tier {
			case "HIGH":
				fr.High++
			case "MEDIUM":
				fr.Medium++
			default:
				fr.Low++
			}
			fr.Findings = append(fr.Findings, f)
		}
		fr.FindingCount = len(fr.Findings)
		resp.TotalFindings += fr.FindingCount
		if fr.FindingCount > 0 {
			resp.FilesWithHits++
		}
		resp.Results = append(resp.Results, fr)
	}

	return marshal(resp)
}

// CheckNames returns, as a JSON array of strings, the canonical validator IDs
// the engine recognizes (e.g. "EMAIL", "SSN", "CREDIT_CARD"). The UI uses this
// to offer a check filter instead of hardcoding a list that could drift.
//
// gomobile-exported: string out.
func CheckNames() string {
	return marshal(scan.CheckNames())
}

// confidenceTierName mirrors pkg/redact's banding: HIGH >=90, MEDIUM >=60, else LOW.
func confidenceTierName(c float64) string {
	switch {
	case c >= 90:
		return "HIGH"
	case c >= 60:
		return "MEDIUM"
	default:
		return "LOW"
	}
}

// maskShapeSeparators is the small set of runes preserved verbatim by
// maskValue: only the structural separators that let a reader recognize a
// value's SHAPE (SSN "•••-••-••••", card groups, an email's @/. , a phone's
// +()- spacing). Every other rune — letters, digits, AND any symbol not listed
// here — is replaced with '•'. This matters for the SECRETS validator, whose
// matches can be symbol-dense passwords/tokens (e.g. "p@$$w0rd!"): emitting
// arbitrary symbols verbatim would leak real characters of the secret into the
// "always safe" Masked field, so only these separators survive.
var maskShapeSeparators = map[rune]bool{
	'-': true, '.': true, '@': true, ' ': true,
	'/': true, ':': true, '+': true, '(': true, ')': true,
}

// maskValue returns a shape-preserving mask of a matched value: every rune
// becomes '•' EXCEPT the structural separators in maskShapeSeparators, which
// are kept so the reader can recognize the shape (e.g. "•••-••-••••" for an
// SSN) without seeing any real characters — including for symbol-dense secrets.
// Long values are truncated to keep the UI tidy.
func maskValue(s string) string {
	const maxRunes = 40
	out := make([]rune, 0, len(s))
	n := 0
	for _, r := range s {
		if n >= maxRunes {
			out = append(out, '…')
			break
		}
		if maskShapeSeparators[r] {
			out = append(out, r)
		} else {
			out = append(out, '•')
		}
		n++
	}
	return string(out)
}

// baseName returns the final path element without importing path/filepath twice.
func baseName(p string) string {
	for i := len(p) - 1; i >= 0; i-- {
		if p[i] == '/' {
			return p[i+1:]
		}
	}
	return p
}
