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

// progressCall is one OnFindProgress call, as the app would receive it.
type progressCall struct{ filesSeen, documents int }

// recordingListener keeps every call so a test can check what the app is told.
type recordingListener struct{ calls []progressCall }

func (r *recordingListener) OnFindProgress(filesSeen int, documents int) {
	r.calls = append(r.calls, progressCall{filesSeen, documents})
}

// setFindProgressInterval swaps the throttle for one test and restores it afterwards.
func setFindProgressInterval(t *testing.T, d time.Duration) {
	t.Helper()
	old := findProgressInterval
	findProgressInterval = d
	t.Cleanup(func() { findProgressInterval = old })
}

// progressFixture is a folder with three scannable files and two the engine skips.
func progressFixture(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	mustWrite(t, filepath.Join(dir, "notes.txt"), "hello")
	mustWrite(t, filepath.Join(dir, "data.csv"), "a,b\n1,2\n")
	mustWrite(t, filepath.Join(dir, "sub", "config.yaml"), "k: v\n")
	mustWrite(t, filepath.Join(dir, "archive.zip"), "PK\x03\x04binary")
	mustWrite(t, filepath.Join(dir, "sub", "movie.mkv"), "\x00\x00binary video")
	return dir
}

// With no throttle the listener hears about every file, in order, and the last call
// carries the totals the response reports. That last call is what the app's count
// lands on, so it must agree with the listing the app is about to show.
func TestFindDocumentsWithProgress_ReportsEveryFileThenTheFinalCounts(t *testing.T) {
	setFindProgressInterval(t, 0)
	dir := progressFixture(t)
	req, _ := json.Marshal(findRequest{Root: dir, Recursive: true})

	listener := &recordingListener{}
	resp := decode(t, FindDocumentsWithProgress(string(req), listener))
	if resp.Error != "" {
		t.Fatalf("unexpected fatal error: %s", resp.Error)
	}
	if resp.TotalFiles != 5 || len(resp.Documents) != 3 {
		t.Fatalf("fixture drifted: totalFiles=%d documents=%d, want 5 and 3",
			resp.TotalFiles, len(resp.Documents))
	}

	// One call per file, plus the final one.
	if got, want := len(listener.calls), resp.TotalFiles+1; got != want {
		t.Fatalf("calls = %d, want %d: %+v", got, want, listener.calls)
	}
	for i, call := range listener.calls[:resp.TotalFiles] {
		if call.filesSeen != i+1 {
			t.Errorf("call %d: filesSeen = %d, want %d", i, call.filesSeen, i+1)
		}
		if i > 0 && call.documents < listener.calls[i-1].documents {
			t.Errorf("call %d: documents went down, %d after %d",
				i, call.documents, listener.calls[i-1].documents)
		}
		if call.documents > call.filesSeen {
			t.Errorf("call %d: %d documents out of %d files", i, call.documents, call.filesSeen)
		}
	}
	last := listener.calls[len(listener.calls)-1]
	if want := (progressCall{resp.TotalFiles, resp.TotalFiles - resp.Skipped}); last != want {
		t.Errorf("final call = %+v, want %+v", last, want)
	}
	if last.documents != len(resp.Documents) {
		t.Errorf("final documents = %d, but the response lists %d", last.documents, len(resp.Documents))
	}
}

// The throttle is what keeps a walk over tens of thousands of files from crossing the
// bind boundary once per file. With an interval no walk can outlast, exactly two calls
// are made: the first file (so the app's count leaves zero at once) and the final counts.
func TestFindDocumentsWithProgress_ThrottlesBetweenTheFirstAndTheFinalCall(t *testing.T) {
	setFindProgressInterval(t, time.Hour)
	dir := t.TempDir()
	for i := 0; i < 40; i++ {
		mustWrite(t, filepath.Join(dir, fmt.Sprintf("f%02d.txt", i)), "x")
	}
	req, _ := json.Marshal(findRequest{Root: dir, Recursive: true})

	listener := &recordingListener{}
	resp := decode(t, FindDocumentsWithProgress(string(req), listener))

	if len(listener.calls) != 2 {
		t.Fatalf("calls = %d, want 2 (first file, final): %+v", len(listener.calls), listener.calls)
	}
	if first := listener.calls[0]; first != (progressCall{1, 1}) {
		t.Errorf("first call = %+v, want the first file", first)
	}
	if last := listener.calls[1]; last != (progressCall{resp.TotalFiles, 40}) {
		t.Errorf("final call = %+v, want all %d files", last, resp.TotalFiles)
	}
}

// Reporting must not change what is found: the app shows the same listing whether or
// not it asked for progress, and Android (which does not ask) sees no difference.
func TestFindDocumentsWithProgress_ReturnsTheSameResponseAsFindDocuments(t *testing.T) {
	setFindProgressInterval(t, 0)
	dir := progressFixture(t)
	req, _ := json.Marshal(findRequest{Root: dir, Recursive: true})

	plain := FindDocuments(string(req))
	if got := FindDocumentsWithProgress(string(req), &recordingListener{}); got != plain {
		t.Errorf("response differs with a listener:\n got %s\nwant %s", got, plain)
	}
	if got := FindDocumentsWithProgress(string(req), nil); got != plain {
		t.Errorf("response differs with a nil listener:\n got %s\nwant %s", got, plain)
	}
}

// The counts come from the exact counters, not from the capped lists: a folder past
// the cap must still count every file, or the app's number would stop at the cap while
// the walk went on.
func TestFindDocumentsWithProgress_CountsPastTheListCap(t *testing.T) {
	setFindProgressInterval(t, 0)
	old := maxFindDocuments
	maxFindDocuments = 2
	t.Cleanup(func() { maxFindDocuments = old })

	dir := t.TempDir()
	for i := 0; i < 5; i++ {
		mustWrite(t, filepath.Join(dir, fmt.Sprintf("f%d.txt", i)), "x")
	}
	req, _ := json.Marshal(findRequest{Root: dir, Recursive: true})

	listener := &recordingListener{}
	resp := decode(t, FindDocumentsWithProgress(string(req), listener))
	if !resp.Truncated || len(resp.Documents) != 2 {
		t.Fatalf("cap not applied: truncated=%v documents=%d", resp.Truncated, len(resp.Documents))
	}
	if last := listener.calls[len(listener.calls)-1]; last != (progressCall{5, 5}) {
		t.Errorf("final call = %+v, want all 5 files counted past the cap of 2", last)
	}
}

// A single file is a walk of one: it is reported like any other.
func TestFindDocumentsWithProgress_SingleFileRoot(t *testing.T) {
	setFindProgressInterval(t, time.Hour)
	file := filepath.Join(t.TempDir(), "one.md")
	mustWrite(t, file, "# hi")
	req, _ := json.Marshal(findRequest{Root: file})

	listener := &recordingListener{}
	FindDocumentsWithProgress(string(req), listener)

	want := []progressCall{{1, 1}, {1, 1}}
	if len(listener.calls) != len(want) || listener.calls[0] != want[0] || listener.calls[1] != want[1] {
		t.Errorf("calls = %+v, want %+v", listener.calls, want)
	}
}

// A request that never starts a walk has no counts to report.
func TestFindDocumentsWithProgress_NoCallsWhenTheWalkNeverStarts(t *testing.T) {
	setFindProgressInterval(t, 0)
	for _, req := range []string{"{not json", `{"root":""}`, `{"root":"/no/such/path/xyz123"}`} {
		listener := &recordingListener{}
		if e := decode(t, FindDocumentsWithProgress(req, listener)).Error; e == "" {
			t.Errorf("%s: expected an error", req)
		}
		if len(listener.calls) != 0 {
			t.Errorf("%s: %d progress calls for a walk that never started", req, len(listener.calls))
		}
	}
}

// panickingListener stands for an app-side listener that fails.
type panickingListener struct{}

func (panickingListener) OnFindProgress(int, int) { panic("listener failed") }

// A panic in the listener is still a panic inside the exported call. It must cross the
// bind boundary as a JSON error, never as "" (the named-return recover contract).
func TestFindDocumentsWithProgress_ListenerPanicReturnsJSONError(t *testing.T) {
	setFindProgressInterval(t, 0)
	dir := progressFixture(t)
	req, _ := json.Marshal(findRequest{Root: dir, Recursive: true})

	out := FindDocumentsWithProgress(string(req), panickingListener{})
	if out == "" {
		t.Fatal("a listener panic produced an empty string across the boundary")
	}
	if e := decode(t, out).Error; e == "" {
		t.Error("expected the listener panic in the response's error")
	}
}
