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

// A TRIPWIRE for threat-model I-9, at the engine boundary rather than the UI.
//
// The engine logs a failed media extraction with a message that embeds the FULL
// FILE PATH, and a filename can itself be PII (a real corpus file is named
// c1-SSN-449-87-4100.jpg). It does this despite the facade setting
// ScanConfig.LogWriter = io.Discard, which exists precisely to keep payloads out
// of logs. The Swift side mitigates it by redirecting the fds around every engine
// call (EngineStdoutGuard) — a workaround for an upstream defect.
//
// This test asserts the defect is STILL PRESENT, and on which fd. That sounds
// backwards, but it is the only thing that tells us when the workaround can go:
//
//   - It FAILS with "no longer leaks" once upstream honors LogWriter. That is the
//     signal to delete the redirect in EngineStdoutGuard and this test.
//   - It FAILS with "moved fd" if a release relocates the write. That already
//     happened silently: up to v2.3.1-0.20260812030445 it was fmt.Printf
//     (stdout); v2.3.2 made it fmt.Fprintf(os.Stderr) so that `--format json`
//     stdout stays valid JSON. A stdout-only redirect was left mitigating
//     nothing, and the Swift canary of the day could not see it because its
//     fixture had also stopped triggering the message.
//
// The trigger is an image EXTENSION over non-image CONTENT. A merely corrupt
// EXIF/APP1 segment does NOT trigger it on v2.3.2 — that is what made the old
// canaries vacuous, so this fixture is deliberately the crude one.
func TestEngineStillLeaksPathAndOnWhichFD(t *testing.T) {
	dir := t.TempDir()
	const marker = "leaktripwire-SSN-449-87-4100"
	path := filepath.Join(dir, marker+".jpg")
	if err := os.WriteFile(path, []byte("not a jpeg at all, just text"), 0o600); err != nil {
		t.Fatal(err)
	}

	capture := func(fd **os.File) string {
		r, w, _ := os.Pipe()
		orig := *fd
		*fd = w
		req, _ := json.Marshal(map[string]any{"paths": []string{path}})
		_ = ScanDocuments(string(req))
		w.Close()
		*fd = orig
		buf := make([]byte, 128*1024)
		n, _ := r.Read(buf)
		return string(buf[:n])
	}

	stdoutLeaks := strings.Contains(capture(&os.Stdout), marker)
	stderrLeaks := strings.Contains(capture(&os.Stderr), marker)

	if !stdoutLeaks && !stderrLeaks {
		t.Fatalf("the engine no longer leaks the file path on either fd — the upstream " +
			"LogWriter fix has landed. Remove the fd redirect from " +
			"ios/FerretScan/Platform/EngineStdoutGuard.swift (and its two Swift " +
			"canaries), then delete this test.")
	}
	if stdoutLeaks {
		t.Errorf("the path now leaks on STDOUT as well as/instead of stderr — the write " +
			"moved. Confirm EngineStdoutGuard still redirects fd 1.")
	}
	if !stderrLeaks {
		t.Errorf("the path no longer leaks on STDERR — the write moved. Re-check which " +
			"fd EngineStdoutGuard must cover.")
	}
}
