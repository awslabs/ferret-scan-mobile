// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package mobile

import "os"

// SetScratchDir points the engine's transient extraction at a caller-supplied
// writable directory. It exists to fix a specific, measured platform bug — NOT
// to configure detection (the engine stays the source of truth; this only tells
// it WHERE it may write the short-lived temp files it already creates).
//
// THE BUG (macOS App Sandbox): to read the EXIF of images embedded in an Office
// document, the engine extracts each image to a temp file via os.CreateTemp("")
// — i.e. os.TempDir(). On a sandboxed macOS app the sandbox rewrites $TMPDIR to
// the app's container tmp, but the gomobile Go runtime SNAPSHOTS the environment
// when it loads (before that rewrite is visible to it), so Go's os.TempDir()
// still returns the system /var/folders/.../T path — which the sandbox denies
// ("operation not permitted"). Every embedded-image metadata finding is then
// silently dropped (extractImageToTemp errors and the caller `continue`s). This
// did NOT affect iOS (its $TMPDIR is the container from process start) or a
// non-sandboxed/native build (no sandbox, /var/folders is writable), which is
// why the same engine gave 75 there and 68 in the sandboxed macOS slice.
//
// THE FIX: the host app knows its real writable temp (FileManager
// .temporaryDirectory / NSTemporaryDirectory — the container tmp when sandboxed,
// the normal per-user temp otherwise) and passes it here at startup. os.Setenv
// updates Go's OWN environment copy (unlike a C setenv after runtime start,
// which Go never sees), so the engine's subsequent os.TempDir()/os.CreateTemp
// resolve to a path that is writable in BOTH the sandboxed and non-sandboxed
// case. Idempotent and safe to call on every platform: on iOS/Android/native it
// simply pins TMPDIR to a directory that was already writable.
//
// Empty path is a no-op (leaves the engine's default behavior untouched).
func SetScratchDir(path string) {
	if path == "" {
		return
	}
	_ = os.Setenv("TMPDIR", path)
}
