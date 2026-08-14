<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# iOS issue: `FindingSignature` collapses distinct values, breaking two Insights numbers

**For:** the iOS app (`ios/FerretScan/InsightsStore.swift`).
**Status on Android:** **FIXED** — see the parity reference at the end for the exact
change and its tests. Android and iOS now disagree until this lands.
**Severity:** medium-high. No crash, no data loss, but two user-facing numbers are
wrong and one of them looks self-contradictory on screen.

---

## Summary

`FindingSignature`'s identity is value-blind — `masked` erases the value's characters
— so **several *different* values of the same shape on the same line share one
signature**. Two separate numbers derive from that set, and both are wrong:

1. **`All-Time Total` displays LOWER than `Active Findings`.** Reproduced on a real
   6-file scan: **131 active vs 90 all-time**. A total below the current count reads
   as broken regardless of how the grouping is explained.
2. **`New (Last Scan)` misses a genuinely new value** landing on an already-flagged
   line — already found and pinned on iOS as
   `ios/FerretScanTests/InsightsDeltaTests.swift`
   (branch `fix/golden-counts-and-defect-tests`, commit `143d99f`).

**These are one bug, not two.** #2 is already acknowledged in `docs/backlog.md`;
#1 is not, and the same one-field change fixes both.

---

## Why #1 is a defect, not disclosed grouping

`docs/backlog.md` on that branch concludes *"the grouping is intended; only the delta
is [broken],"* citing the footer at `InsightsView.swift:563`:

> "Repeats are grouped here — the same value on the same line shows once — so N
> findings appear as M rows."

Two problems with resting on that:

- **It is on the wrong screen.** That footer is in **Scan Detail**. The contradictory
  tiles are on the **Insights summary**, where nothing explains why an all-time count
  is smaller than an active one. A user comparing two adjacent tiles sees a
  contradiction with no explanation in view.
- **The copy does not describe what actually happens.** It says *"the same value on
  the same line"* — i.e. deduplicating identical repeats, which is reasonable. But the
  collapse also merges **distinct values that merely share a mask shape**. In the real
  scan below, `ferret-default-config.yaml` line 12 held **three different
  intellectual-property markers**; they are not "the same value."

So: intended for identical repeats, unintended for distinct values. The all-time count
loses real findings, and cannot recover them because the merge happens before persist.

---

## Reproduction

Verified twice — from the persisted history of a real device scan, and by
transcribing iOS's own formulas and running them over that same history.

**Fixture:** 6 files in `/sdcard/Download`, including a 10 MB `.docx` with many
findings per line. Engine `aed0678`.

**Measured (Android, pre-fix):** engine reported **128** findings; **87** signatures
persisted; **41 lost**.

**iOS's own math over the same history** — `currentExposure.total`
(`InsightsStore.swift:228-235`, sums raw `totalFindings`) and `totalUniqueFindings`
(`:202-208`, counts distinct signatures):

```
Active Findings (currentExposure.total): 131
All-Time Total  (totalUniqueFindings):    90
→ iOS would display the identical inversion.
```

**Minimal case** (no large fixture needed):

```swift
// Three DIFFERENT SSNs on line 1 — all mask to "•••-••-••••".
store.recordScan(folderPath: "/f", folderName: "f", totalFiles: 1,
                 findingsByPath: file("/f/roster.tsv", [
                     finding("•••-••-••••", line: 1),
                     finding("•••-••-••••", line: 1),
                     finding("•••-••-••••", line: 1),
                 ]))
let rec = store.records.last!
rec.totalFindings   // 3  ← raw count, correct
rec.findings.count  // 1  ← collapsed; the other two are gone from all-time
```

`InsightsDeltaTests.testCollapseAffectsRowsButNotTheTotal` already asserts exactly
this — it currently pins it as intended. That assertion needs to flip.

---

## The fix

Add an **occurrence index** to `FindingSignature`: which occurrence this is among
findings sharing all the other fields, in the engine's deterministic order.

```swift
struct FindingSignature: Codable, Hashable {
    let filePath: String
    let validator: String
    let type: String
    let line: Int
    let masked: String
    /// 0 for the first finding in its same-shape group, 1 for the next, …
    /// Distinguishes different values that mask to the same shape on one line.
    let occurrence: Int
    var confidence: String = ""
}
```

Include `occurrence` in the hand-written `==`/`hash` (`InsightsStore.swift:40-47`)
alongside the existing fields. **Keep `confidence` out of identity** — a band wobble
must still not count as "new."

Then assign it where signatures are extracted, visiting files in a **stable order**:

```swift
var seenInGroup: [FindingSignature: Int] = [:]   // group key → next occurrence
for path in findingsByPath.keys.sorted() {       // stable across scans
    for f in findingsByPath[path]!.findings {    // engine's deterministic order
        let group = FindingSignature(filePath: path, validator: f.validator,
                                     type: f.type, line: f.line, masked: f.masked,
                                     occurrence: 0)
        let n = seenInGroup[group] ?? 0
        seenInGroup[group] = n + 1
        // …store the signature with occurrence: n
    }
}
```

### Do NOT reuse the existing `ordinal`

`Finding.id` already folds in an `ordinal` to solve the same collision for list keys,
so reaching for it is the obvious move — **it is the wrong key here.** `ordinal` is
the finding's index in the whole **file**, so deleting one finding shifts every later
ordinal, and the delta (a set difference) would then report untouched findings as
new. I verified this before implementing:

```
file-wide ordinal:        deleting an early finding ⇒ line 9 reports as NEW (wrong)
per-group occurrence:     deleting an early finding ⇒ nothing new (correct)
```

The occurrence index is scoped to its group, so it is stable under unrelated edits.

### Migration

The persisted schema has no version field and decodes tolerantly, so:

- Decode a missing `occurrence` as **0** — precisely the identity old records were
  written with. History survives, and no existing finding is re-reported as new.
- **Old records cannot be repaired.** Their duplicates were merged before persisting,
  so those counts stay understated; the numbers become correct for scans recorded
  after the fix. Worth stating in the PR so nobody expects a retroactive change.
- On Android this required no schema version bump (`optInt` → 0). Swift's `Codable`
  will need `decodeIfPresent(…) ?? 0` (or a default) so pre-existing JSON still
  decodes — a plain `let occurrence: Int` makes old records fail to decode, and
  `decode()` skips unparseable records, so **history would silently vanish**.

### Tests to add (mirroring the Android set)

1. Three same-shape values on one line ⇒ **3** signatures, and
   `totalFindings == findings.count`.
2. **Invariant:** `totalUniqueFindings >= currentExposure.total` for any history. This
   is the assertion that would have caught the bug on sight.
3. A new value on an already-flagged line ⇒ `newFindingsCount == 1`
   (**flip `InsightsDeltaTests.testNewValueOnAnAlreadyFlaggedLineIsInvisibleToTheDelta`**,
   which currently asserts `0` as a regression marker).
4. An identical re-scan ⇒ `0` new; and after **deleting an earlier finding**, the
   survivors still report `0` new (this is what fails if you use `ordinal`).
5. Legacy JSON with no `occurrence` decodes to 0, and re-scanning that same finding
   reports `0` new.
6. `occurrence` survives an encode/decode round-trip.

All six exist on Android and were **mutation-tested** — reverting the one-line
identity change fails four of them.

### Also worth fixing while here

Reword the `InsightsView.swift:563` footer. Once distinct values stop collapsing, the
remaining grouping really is identical repeats, so *"the same value on the same line
shows once"* becomes accurate — but the count in that sentence changes meaning. Check
it still reads correctly.

---

## Android parity reference

| | |
|---|---|
| Fix | `android/…/InsightsStore.kt` — `FindingSignature.occurrence` + per-group assignment in `extractSigned` |
| Persistence | `InsightsJson` encode/decode, `optInt("occurrence")` ⇒ 0 for legacy records |
| Tests | `InsightsStoreTest.kt` — the six above |
| Verified | 216 unit tests green; on-device re-scan of the same 6 files now shows **128 active / 128 all-time** (was 131 / 90) |

The Android commit message records the reasoning, the rejected `ordinal` approach, and
the mutation-test results.

**Credit:** the delta half of this was found independently on iOS
(`InsightsDeltaTests.swift`); that investigation is what made the shared root cause
obvious. This issue extends it to the summary tiles and proposes the shared fix.
