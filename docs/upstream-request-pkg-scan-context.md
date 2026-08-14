<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Upstream request to ferret-scan: expose match context on `pkg/scan.Finding`

**Requested by:** the `ferret-scan-mobile` team (iOS + Android apps).
**Against:** ferret-scan `v2.3.0` (`cd4156a0c5ad29d617f77bb2bc1072f2acc07960`).
**Size:** 3 struct fields + 3 assignments in one file. No new detection logic, no
behavior change for existing callers.

---

## TL;DR

`pkg/scan.ScanFile` already gives us everything we need to drop our dependency on
ferret-scan's `internal/` packages — **except the surrounding text of a match.**
`mapResult` copies 6 fields off the internal `detector.Match` and drops
`m.Context`, so `BeforeText` / `AfterText` / `FullLine` are unreachable from
outside the module.

Please add them to the public `Finding` and populate them in `mapResult`.

---

## Why we need it

The mobile apps ask an **on-device** model for a second opinion on a finding the
engine already flagged ("is this a genuine SSN, or a form example?"). The prompt
includes the text immediately around the match, because that is what separates a
real value from a placeholder:

```
Corporate card ⟦value⟧ expires soon        → probably real
Example: ⟦value⟧ (do not use)              → probably a placeholder
```

Without context, the model judges a bare string and gets measurably worse at
exactly the distinction it exists to make. We currently read
`match.Context.BeforeText` / `.AfterText` from `internal/detector`, which is why
our build still has to compile our facade *inside* an upstream checkout instead of
importing ferret-scan as a normal Go module.

This is the last blocker. Everything else we need is already public — see
"What already works" below.

---

## The change

**File:** `pkg/scan/scan.go`

### 1. Add three fields to `Finding`

```go
 type Finding struct {
 	Type         string  // validator-assigned classification (e.g. "SSN", "VISA", "EMAIL")
 	Validator    string  // which validator produced it
 	Confidence   float64 // 0–100
 	LineNumber   int     // 1-based
 	Text         string  // the matched substring (handle with care)
 	Filename     string  // source file or label
 	Rationale    string  // plain-language "why flagged" (empty unless Explain=true)
 	Verdict      string  // "likely_real" | "likely_test" | "uncertain" (empty unless Explain)
 	SuppressedBy string  // non-empty if this finding was suppressed
+
+	// Surrounding text from the source, excluding the match itself. Same
+	// sensitivity as Text: raw content from the scanned file. Callers that
+	// display or transmit findings should treat these like Text.
+	ContextBefore string
+	ContextAfter  string
+	FullLine      string
 }
```

### 2. Populate them in `mapResult` (the single mapping point)

```go
 		f := Finding{
 			Type:       m.Type,
 			Validator:  m.Validator,
 			Confidence: m.Confidence,
 			LineNumber: m.LineNumber,
 			Text:       m.Text,
 			Filename:   m.Filename,
+
+			ContextBefore: m.Context.BeforeText,
+			ContextAfter:  m.Context.AfterText,
+			FullLine:      m.Context.FullLine,
 		}
```

`internal/detector.ContextInfo` already carries all three, and `mapResult` already
holds the `Match` — nothing needs to be computed or plumbed.

Because `ScanText` and `ScanFile` both go through `mapResult`, one edit covers
both entry points.

### Naming

We used `ContextBefore` / `ContextAfter` to match the existing flat, prefix-grouped
style of `Finding` (rather than nesting a `Context` struct, which would expose more
of `ContextInfo` — keywords, `ConfidenceImpact` — than callers need). If you'd
rather nest, or prefer different names, that is entirely your call; we will follow
whatever you ship. `FullLine` is a nice-to-have — if you'd rather expose only
before/after, that is enough for us.

---

## Verification already done

We applied exactly this patch to a **scratch copy** of the v2.3.0 tree (we did not
modify any ferret-scan checkout) and confirmed:

1. `gofmt` clean; `go build ./pkg/scan/` succeeds.
2. **`go test ./pkg/scan/` passes unchanged** — `ok github.com/awslabs/ferret-scan/v2/pkg/scan`.
   No existing test needed editing, since the change is additive.
3. A **downstream module** (its own `go.mod`, importing `pkg/scan`, not inside the
   engine) now receives the context:

   ```
   VISA         line=3
     before="Corporate card "
     after=" expires soon"
     fullline="Corporate card 4111-1111-1111-1111 expires soon"
   ```

4. Against released v2.3.0 the same consumer fails to compile, confirming the gap
   is real and not a misuse on our side:

   ```
   f.ContextBefore undefined (type scan.Finding has no field or method ContextBefore)
   f.ContextAfter undefined  (type scan.Finding has no field or method ContextAfter)
   f.FullLine undefined      (type scan.Finding has no field or method FullLine)
   ```

### Suggested test

```go
func TestScanFileExposesMatchContext(t *testing.T) {
	// Write a file where the match is surrounded by distinctive text.
	path := filepath.Join(t.TempDir(), "ctx.txt")
	if err := os.WriteFile(path,
		[]byte("Corporate card 4111-1111-1111-1111 expires soon\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	r, err := scan.ScanFile(context.Background(), path, scan.FileOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if len(r.Findings) == 0 {
		t.Fatal("expected at least one finding")
	}
	f := r.Findings[0]
	if !strings.Contains(f.ContextBefore, "Corporate card") {
		t.Errorf("ContextBefore = %q, want it to contain the preceding text", f.ContextBefore)
	}
	if !strings.Contains(f.ContextAfter, "expires soon") {
		t.Errorf("ContextAfter = %q, want it to contain the following text", f.ContextAfter)
	}
	// The context must NOT be the match itself — that is what Text is for.
	if strings.Contains(f.ContextBefore, f.Text) {
		t.Error("ContextBefore must exclude the matched value")
	}
}
```

---

## Compatibility / risk

- **Additive only.** New fields on a struct; no signature, behavior, or output
  change. Existing callers compile and behave identically.
- **Not a breaking change** for anyone constructing `Finding` with field names.
  (It *would* break unkeyed positional literals — `Finding{a, b, c, ...}` — but
  those are already fragile and we found none in the tree.)
- **No new dependency or detection code.** The data is already in hand at the
  mapping point.
- **Privacy note worth putting in the doc comment** (we added it above): these
  fields are raw file content, same sensitivity as `Text`. Our apps already treat
  them that way — they are only sent to the on-device model, are never persisted,
  and are excluded from exported reports.

---

## What already works (no action needed — thank you)

For context on why this is now such a small ask: `pkg/scan` in v2.3.0 already
covers everything else our facade uses. We verified each from a downstream module
(19 validators reported, real findings returned with rationale and verdict):

| What we need | Public API in v2.3.0 | Status |
|---|---|---|
| Path-based scan with preprocessors (PDF/DOCX/XLSX/image extraction) | `scan.ScanFile(ctx, path, FileOptions{...})` — sets `EnablePreprocessors: true` internally | works |
| Canonical validator IDs | `scan.CheckNames()` | works |
| "Can this file be scanned?" gate | `scan.CanProcessFile(path)` — a direct wrapper of `router.NewFileRouter(false).CanProcessFile(path, true)`, which is exactly what we call today | works |
| Rationale + verdict | `Finding.Rationale` / `.Verdict` with `FileOptions{Explain: true}` | works |
| Default config load | handled inside `ScanFile` | works |
| **Surrounding match context** | — | **this request** |

`pkg/scan`'s own package doc already names "the gomobile facade" as an intended
consumer, so this seems in keeping with the package's purpose.

---

## Two smaller observations (separate from the ask — your call)

These came up while verifying; neither blocks us.

1. **`Finding.SuppressedBy` is declared but never populated.** `mapResult` never
   sets it, and the field it would come from lives on
   `internal/detector.SuppressedMatch` (a different type from the `Match` values in
   `ScanResult.Matches`), not on `Match` itself. So a caller checking
   `f.SuppressedBy != ""` today always sees `""` and would silently conclude
   nothing was suppressed. Either populate it or drop it from the public struct —
   possibly a real bug for anyone relying on it. (We do not use it. We attempted to
   map it while prototyping and hit
   `m.SuppressedBy undefined (type detector.Match has no field or method SuppressedBy)`,
   which is how we noticed.)

2. **Test fixture for legacy OLE documents.** Our test suite synthesizes a real
   `.doc` in-process using `internal/olefixture` to prove legacy Office metadata
   scanning works. It is test-only, so it does not block the migration — we can
   check in a small binary fixture instead. But if you ever consider a public
   testing helper (e.g. `pkg/scantest`), that would let downstream consumers test
   legacy-Office paths without one.

---

## What happens on our side once this lands

We drop the checkout-and-inject build entirely: `ferret-scan-mobile` gets its own
`go.mod` with a plain `require github.com/awslabs/ferret-scan/v2 vX.Y.Z`, our
facade imports `pkg/scan` instead of `internal/...`, and `gomobile bind` runs
directly on our module. No engine clone per build, no copying our source into a
checkout of yours, and a normal versioned Go dependency instead of a pinned commit
SHA plus a custom lock-verification script.

Happy to open the PR ourselves if that is easier — just say which naming you
prefer.
