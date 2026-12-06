// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

// Package mobile is a gomobile-friendly facade over ferret-scan's public API.
//
// gomobile bind can only export functions whose signatures use bindable types
// (string, numeric, bool, []byte, and a few others). It cannot export
// context.Context, arbitrary structs, or slices of structs. So every function
// here takes a JSON string and returns a JSON string; the Swift/Kotlin side
// encodes the request and decodes the response.
//
// This file provides the "document finder": given a directory path, it returns
// the files that ferret-scan is able to scan (PDFs, Office docs, source, text,
// images with metadata, ...). The set of "scannable" files is decided by the
// real engine gate (pkg/scan.CanProcessFile), NOT a hand-maintained
// extension list, so the finder stays in lockstep with what the engine can
// actually process.
//
// What lives here vs. the app:
//   - Go  (here):  deciding which files are scannable documents (engine logic).
//   - Swift (app):  choosing WHICH folder to walk (UIDocumentPicker + security-
//     scoped URLs) and deleting files (FileManager). Those are
//     sandbox/UX concerns and do not belong in portable Go.
package mobile

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"time"

	"github.com/awslabs/ferret-scan/v2/pkg/scan"
)

// findRequest is the JSON payload accepted by FindDocuments.
type findRequest struct {
	// Root is the absolute directory (or single file) path to inspect.
	Root string `json:"root"`
	// Recursive walks subdirectories when true; otherwise only Root's
	// immediate children are considered.
	Recursive bool `json:"recursive"`
	// IncludeHidden includes dotfiles/dot-dirs when true (default: skipped).
	IncludeHidden bool `json:"includeHidden"`
}

// document describes one scannable file the finder discovered.
type document struct {
	Path      string `json:"path"`
	Name      string `json:"name"`
	Ext       string `json:"ext"`
	Size      int64  `json:"size"`
	SizeHuman string `json:"sizeHuman"`
	// ModTimeUnix is the file's last-modified time, seconds since the Unix epoch.
	//
	// Emitted for a consumer that wants to tell "this file changed since I last looked"
	// without reading its bytes. Nothing in the app uses it yet; it is here because the
	// walk already has the FileInfo in hand, so producing it costs one call, whereas
	// adding it later means re-walking every tree to build a baseline.
	//
	// Deliberately (mtime, size) rather than a content hash: hashing means reading every
	// file, which is the cost the comparison exists to avoid. The pair is a cheap
	// CHANGE HINT, not proof of equality — a same-size edit inside one mtime granularity
	// is undetectable, so a consumer that needs certainty must still read the file.
	ModTimeUnix int64 `json:"modTimeUnix"`
}

// skippedFile describes a regular file the engine cannot scan, and why.
type skippedFile struct {
	Path      string `json:"path"`
	Name      string `json:"name"`
	Ext       string `json:"ext"`
	Size      int64  `json:"size"`
	SizeHuman string `json:"sizeHuman"`
	Reason    string `json:"reason"` // e.g. "Unsupported file type", "File too large"
}

// findResponse is the JSON returned by FindDocuments.
type findResponse struct {
	Root         string        `json:"root"`
	Documents    []document    `json:"documents"`
	SkippedFiles []skippedFile `json:"skippedFiles"` // files the engine can't scan, with reasons
	TotalFiles   int           `json:"totalFiles"`   // every regular file seen
	Skipped      int           `json:"skipped"`      // count of skipped files
	Errors       []string      `json:"errors"`       // per-path access errors (non-fatal)
	Error        string        `json:"error"`        // fatal error; empty on success
	// Truncated is true when a list above was capped, so Documents/SkippedFiles/Errors
	// do NOT hold everything found. TotalFiles and Skipped stay exact counts. A consumer
	// must treat a truncated response as incomplete, never as a full inventory.
	Truncated      bool   `json:"truncated"`
	TruncationNote string `json:"truncationNote,omitempty"`
}

// Caps on the lists in findResponse, so a huge tree cannot grow the response (and the
// process) without bound. Counts keep counting past the cap; only list entries stop.
// Variables, not constants, so tests can lower them instead of creating 50k files.
var (
	maxFindDocuments    = 50000
	maxFindSkippedFiles = 10000
	maxFindErrors       = 1000
)

// FindProgressListener receives running counts while FindDocumentsWithProgress walks.
//
// The walk returns nothing until it has seen every file, and on a large folder that
// is a long silence: a full iCloud Drive is thousands of files, and deciding whether
// one is scannable can make the provider download it first. The app implements this
// to show a count that moves, so a slow walk does not look like a hung one.
//
// gomobile binds an interface whose methods take only bindable types; the app passes
// its own object and Go calls it. It is the one export here that is not string in,
// string out, because a count that has to arrive DURING the call cannot ride in the
// call's return value.
type FindProgressListener interface {
	// OnFindProgress reports how many regular files the walk has looked at so far and
	// how many of those are scannable. The total is not known until the walk ends, so
	// these are counts, never a fraction.
	//
	// Called on the walking goroutine, never concurrently, at most about ten times a
	// second, and once more when the walk ends with the final counts (the response's
	// totalFiles, and totalFiles minus skipped). The app must return quickly: the walk
	// waits for it.
	OnFindProgress(filesSeen int, documents int)
}

// findProgressInterval is the least time between two OnFindProgress calls, so a walk
// over tens of thousands of files crosses the bind boundary a few times a second
// instead of once per file. A variable so tests can report every file.
var findProgressInterval = 100 * time.Millisecond

// FindDocuments walks the directory in the request and returns, as a JSON
// string, every file ferret-scan is able to scan. It never panics across the
// bind boundary: any unexpected failure is captured and returned in the
// response's "error" field.
//
// gomobile-exported: string in, string out.
func FindDocuments(reqJSON string) string {
	return findDocuments(reqJSON, nil)
}

// FindDocumentsWithProgress is FindDocuments that also reports running counts to
// listener while it walks; see FindProgressListener. The response is the same one
// FindDocuments returns for the same request, and a nil listener is allowed.
//
// gomobile-exported.
func FindDocumentsWithProgress(reqJSON string, listener FindProgressListener) string {
	return findDocuments(reqJSON, listener)
}

// findDocuments is the walk behind both exports. `out` is a named return so the
// deferred recover can replace it — mutating the local resp alone would not
// affect an unnamed return that was never assigned, so a recovered panic would
// otherwise cross the boundary as "". A panic in the listener is recovered here too.
func findDocuments(reqJSON string, listener FindProgressListener) (out string) {
	resp := findResponse{Documents: []document{}, SkippedFiles: []skippedFile{}, Errors: []string{}}

	defer func() {
		// gomobile surfaces panics poorly; convert to a clean JSON error.
		if r := recover(); r != nil {
			resp.Error = fmt.Sprintf("panic: %v", r)
			out = marshal(resp)
		}
	}()

	if panicHookForTest != nil {
		panicHookForTest()
	}

	var req findRequest
	if err := json.Unmarshal([]byte(reqJSON), &req); err != nil {
		resp.Error = fmt.Sprintf("invalid request JSON: %v", err)
		return marshal(resp)
	}
	if req.Root == "" {
		resp.Error = "root is required"
		return marshal(resp)
	}

	root := filepath.Clean(req.Root)
	resp.Root = root

	info, err := os.Stat(root)
	if err != nil {
		resp.Error = fmt.Sprintf("cannot access root: %v", err)
		return marshal(resp)
	}

	// scan.CanProcessFile is the single source of truth for "is this a document
	// the engine can scan" — the engine's own gate, not a hand-maintained
	// extension list, so the finder stays in lockstep with what the engine can
	// actually process. It wraps the same router call with preprocessors enabled,
	// so binary docs (PDF/DOCX/XLSX/images...) count.
	var omittedDocs, omittedSkipped, omittedErrors int

	// Running counts for the listener. Both come from the exact counters, not from the
	// lists, so they keep counting past a list cap and end on the response's own totals.
	var lastReport time.Time
	reportProgress := func(final bool) {
		if listener == nil {
			return
		}
		now := time.Now()
		if !final && now.Sub(lastReport) < findProgressInterval {
			return
		}
		lastReport = now
		listener.OnFindProgress(resp.TotalFiles, resp.TotalFiles-resp.Skipped)
	}

	consider := func(path string, fi os.FileInfo) {
		// After the file is counted, on every way out of this function.
		defer reportProgress(false)
		resp.TotalFiles++
		if ok, reason := scan.CanProcessFile(path); ok {
			if len(resp.Documents) >= maxFindDocuments {
				omittedDocs++
				return
			}
			resp.Documents = append(resp.Documents, document{
				Path:        path,
				Name:        fi.Name(),
				Ext:         filepath.Ext(path),
				Size:        fi.Size(),
				SizeHuman:   humanBytes(fi.Size()),
				ModTimeUnix: fi.ModTime().Unix(),
			})
		} else {
			resp.Skipped++
			if len(resp.SkippedFiles) >= maxFindSkippedFiles {
				omittedSkipped++
				return
			}
			resp.SkippedFiles = append(resp.SkippedFiles, skippedFile{
				Path:      path,
				Name:      fi.Name(),
				Ext:       filepath.Ext(path),
				Size:      fi.Size(),
				SizeHuman: humanBytes(fi.Size()),
				Reason:    reason,
			})
		}
	}

	// Say so explicitly when a cap cut a list; runs on every return after the walk.
	markTruncated := func() {
		if omittedDocs+omittedSkipped+omittedErrors == 0 {
			return
		}
		resp.Truncated = true
		resp.TruncationNote = fmt.Sprintf(
			"lists were capped: %d documents, %d skipped files and %d errors omitted (totalFiles and skipped remain exact counts)",
			omittedDocs, omittedSkipped, omittedErrors)
	}

	// Single-file root: report just that file.
	if !info.IsDir() {
		consider(root, info)
		reportProgress(true)
		return marshal(resp)
	}

	walkErr := filepath.Walk(root, func(path string, fi os.FileInfo, err error) error {
		if err != nil {
			if len(resp.Errors) >= maxFindErrors {
				omittedErrors++
				return nil
			}
			resp.Errors = append(resp.Errors, fmt.Sprintf("%s: %v", path, err))
			return nil // keep walking past unreadable entries
		}

		name := fi.Name()
		hidden := len(name) > 1 && name[0] == '.'

		if fi.IsDir() {
			if path == root {
				return nil
			}
			if hidden && !req.IncludeHidden {
				return filepath.SkipDir
			}
			if !req.Recursive {
				return filepath.SkipDir // only immediate children
			}
			return nil
		}

		if hidden && !req.IncludeHidden {
			return nil
		}
		if fi.Mode().IsRegular() {
			consider(path, fi)
		}
		return nil
	})
	if walkErr != nil {
		resp.Error = fmt.Sprintf("walk failed: %v", walkErr)
	}

	reportProgress(true)
	markTruncated()
	return marshal(resp)
}

// panicHookForTest is nil in production (one negligible nil-check per exported
// call). Tests set it to force a panic inside the recover-protected region,
// verifying the bind boundary still returns a valid JSON error rather than ""
// — guarding the named-return contract on ScanDocuments/FindDocuments.
var panicHookForTest func()

func marshal(v interface{}) string {
	b, err := json.Marshal(v)
	if err != nil {
		// Should never happen for these types; return a minimal literal.
		return fmt.Sprintf(`{"error":%q}`, err.Error())
	}
	return string(b)
}

// humanBytes renders a byte count as a short human-readable string.
func humanBytes(n int64) string {
	const unit = 1024
	if n < unit {
		return fmt.Sprintf("%d B", n)
	}
	div, exp := int64(unit), 0
	for x := n / unit; x >= unit; x /= unit {
		div *= unit
		exp++
	}
	return fmt.Sprintf("%.1f %cB", float64(n)/float64(div), "KMGTPE"[exp])
}
