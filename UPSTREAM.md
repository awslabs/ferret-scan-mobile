<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Upstream request to ferret-scan

**Goal:** let `ferret-scan-mobile` depend on ferret-scan with a plain
`require` + public-API import, so `scripts/bind.sh` no longer has to inject
`mobile-shared/` into an upstream checkout.

## STATUS: RESOLVED (2026-08-12) — the ask landed, the injection is gone

**Everything below is history.** ferret-scan exposed the public `pkg/scan` package
(`ScanFile`, `CheckNames`, `CanProcessFile`, `Explain`-driven rationale/verdict),
and engine commit `aed0678` added the last missing piece — a match's surrounding
text on `Finding.ContextBefore`/`ContextAfter`, which we requested in
[`docs/upstream-request-pkg-scan-context.md`](docs/upstream-request-pkg-scan-context.md).

The migration described in "Migration once it lands" is **done**: this repo is its
own Go module, `mobile-shared/` imports `pkg/scan`, and `scripts/bind.sh` binds this
module directly. `.engine/`, `engine.lock` and `scripts/check-engine-lock.sh` are
deleted; the pin is `go.mod` + `go.sum`, verified by `go mod verify`. See
[SPEC §8](SPEC.md#8-engine-dependency-an-ordinary-pinned-go-module) for the
current architecture.

Retained below for the reasoning and for the record of what was asked.

## Why the build injects today (the blocker)

`mobile-shared/` needs file-scan capability from ferret-scan's **`internal/`** packages:

- `core.ScanFile(ScanConfig)` — path-based scan with the worker pool + preprocessors (PDF/DOCX/XLSX/image extraction).
- `core.CheckNames()` — canonical validator IDs.
- `router.FileRouter` / `router.NewFileRouter` / `CanProcessFile` — the "can this file be scanned" gate + document routing.
- `config.LoadConfigOrDefault`, `explain.FromMatch`.
- (Future, when re-added) `core.RedactFile` + `core.NewDefaultRedactionManager`.

Go **forbids importing another module's `internal/`** (verified:
`use of internal package github.com/awslabs/ferret-scan/v2/internal/core not allowed`).
The public `pkg/redact` is **in-memory / single-content only** — it has no
file walking, no `CanProcessFile`, no PDF/Office/image extraction — so it cannot
back the mobile finder/scanner. That is why the build compiles the facade
_inside_ a pinned upstream checkout (`scripts/bind.sh`) instead of importing it.
**No engine code is committed to this repo.**

## The ask

Expose a **public** file-scan surface in ferret-scan's `pkg/` (proposed
`pkg/mobilescan`, or extend `pkg/redact`) that a downstream module can import:

```go
package mobilescan // github.com/awslabs/ferret-scan/v2/pkg/mobilescan

// Walk a directory; classify scannable vs skipped (wraps router.CanProcessFile).
func FindDocuments(root string, recursive, includeHidden bool) (FindResult, error)

// Scan paths; return findings (type, confidence, line, verdict, rationale),
// masked unless showMatch. Wraps core.ScanFile.
func ScanDocuments(paths []string, checks []string, showMatch bool) (ScanResult, error)

// Canonical validator IDs (wraps core.CheckNames).
func CheckNames() []string

// (Paid) Write a redacted copy of the same file type. Wraps core.RedactFile.
func RedactFile(path, outputDir, strategy string, checks []string) (RedactResult, error)
```

These are thin public wrappers over the existing `internal/core` + `internal/router`
logic — no new detection code, just an exported entry point. The JSON shapes in
`mobile-shared/finder.go` / `mobile-shared/scan.go` document the exact fields needed.

The facade's `ScanDocuments` emits findings in a **deterministic order** (stable sort
by line, type, validator, masked — see `mobile-shared/scan.go`), because the engine's
`result.Matches` ordering is not stable across scans. Mobile clients derive a finding's
identity partly from its ordinal and re-scan on reveal, so a stable order is required to
keep identities put. A future `pkg/mobilescan` must either sort deterministically itself
or preserve this sort in the thin wrapper — do not drop it during migration.

## Migration once it lands

1. Give this repo its own module (`go.mod`, path `.../ferret-scan-mobile`).
2. `require github.com/awslabs/ferret-scan/v2 vX.Y.Z`.
3. Update `mobile-shared/finder.go` + `scan.go` (+ future `redact.go`) to import `pkg/mobilescan` instead of `internal/...` — preserving `scan.go`'s deterministic finding sort (see above); do not drop it.
4. Drop the checkout+inject steps from `scripts/bind.sh` — `gomobile bind` runs directly on this module. Both apps unchanged.

## Process

Per project owner: **if upstream changes are needed, contact the ferret-scan
developers** — do not fork/modify the engine here. This repo's dependency on the
engine is one-way and pinned; nothing from upstream is committed here.
