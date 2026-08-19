// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import (
	"os"
	"testing"
)

// SetScratchDir must update the env the engine's os.TempDir()/os.CreateTemp
// read (via os.Setenv, which — unlike a C setenv after the Go runtime starts —
// updates Go's OWN environment copy). This is the mechanism that fixes the
// sandboxed-macOS embedded-media metadata loss.
func TestSetScratchDirUpdatesTempDir(t *testing.T) {
	orig := os.Getenv("TMPDIR")
	t.Cleanup(func() { _ = os.Setenv("TMPDIR", orig) })

	dir := t.TempDir()
	SetScratchDir(dir)
	if got := os.TempDir(); got != dir {
		t.Fatalf("os.TempDir() = %q, want %q (SetScratchDir must redirect the engine's temp)", got, dir)
	}

	// Empty path is a no-op (leaves the current setting untouched).
	SetScratchDir("")
	if got := os.TempDir(); got != dir {
		t.Fatalf("empty SetScratchDir changed TMPDIR to %q; must be a no-op", got)
	}
}
