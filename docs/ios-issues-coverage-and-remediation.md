<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# iOS issues: coverage disclosure in exports, the Insights delta, and remediation

**For:** the iOS app (`ios/FerretScan/`).
**Found:** while porting PR #45's device-scan work to Android — each of these was fixed on
Android and the iOS counterpart verified as still present by reading the Swift, not assumed.
**Status:** Android and iOS disagree on every item below until these land.

Six findings. **#1 and #2 are the ones worth acting on first**: they are in the exported
report, which outlives the screen that produced it and gets forwarded as evidence.

| # | Issue | Severity | Android |
|---|---|---|---|
| 1 | Exported PDF prints a green clean claim with **no coverage gate at all** | **high** | fixed |
| 2 | CSV silently loses a file it could not read; carries no scope | **high** | fixed |
| 3 | Insights delta: a finding that comes back is never "new" again | medium | fixed |
| 4 | `notFullyExamined` ignores the engine's stated causes | medium | fixed |
| 5 | `NotExaminedInfo.sentence` is missing a documented cause | low | fixed |
| 6 | No remediation tracking (feature gap, not a defect) | — | added |

---

## 1. The exported PDF prints a clean claim over files it could not read

`ReportGenerator.swift:234-255`:

```swift
let filesWithFindings = ...
    .filter { $0.findingCount > 0 }
...
if filesWithFindings.isEmpty {
    _ = drawBody(sensitivity.cleanHeadline + ".", 12, .green)
```

The claim is gated on the **sensitivity level only**. There is no check on `incomplete`, on
`error`, on `notExamined`, or on whether the scan was stopped — and grepping the whole file
for `incomplete`, `not fully`, `could not`, `unread` and `partial` returns **nothing**, so
the PDF has no partial-scan disclosure anywhere.

A file the engine could not read comes back with **zero findings and an empty error**, so it
is dropped by `.filter { $0.findingCount > 0 }` and does not stop `filesWithFindings` being
empty. Scan a folder of undecodable documents and the PDF prints, in green:

> No sensitive data found.

The summary line at `:227` compounds it:

```swift
"\(documents.count) files scanned · …"
```

`documents.count` is every file **offered**, not every file **read**, so the count asserts
coverage the scan did not have.

This is the same defect the on-screen surfaces were fixed for — `FileFindingsView.swift`
gates its green seal on `isVerifiedClean` — so the export is the one surface still doing it,
and it is the one that gets shared.

**Suggested fix**, mirroring Android:

- suppress the clean claim entirely when any file is `notFullyExamined` (Android:
  `ReportBuilder.pdf`'s `emptyMessage` is `nil` in that case, deliberately keeping the
  coverage gate *and* the level gate — both halves are needed);
- draw an "Incomplete" section **above** the findings, so a reader who stops after the
  summary still sees it, with one line per unread file naming the file and the cause;
- qualify the file count in the summary line (`"12 files scanned (1 not fully read)"`).

## 2. The CSV loses an unreadable file entirely, and states no scope

`ReportGenerator.swift:50-66` emits one row **per finding**:

```swift
for (_, file) in findingsByPath.sorted(...) {
    for f in file.findings { lines.append(...) }
}
```

A file with zero findings produces **no row at all**, so a file the engine could not read is
absent from the CSV rather than present with a caveat — and an absent row reads as "nothing
was found in it".

Separately, `generateCSV` does not take `sensitivity` (unlike `generatePDF`), so the CSV
carries no indication of which confidence bands the scan reported. A CSV is filtered, pivoted
and re-shared away from any covering note, so the scope has to be in the data.

**Suggested fix:** a caveat row per unread file in the same shape as the finding rows, with
the type column reading `(not fully scanned)` and the reason in the assessment column; plus
one trailing `(scan narrowed)` row when the level or the detector set narrowed the scan.
Android does both, and pins the row width against the header — a short row silently shifts
every cell after it in a spreadsheet.

## 3. A finding that was cleaned up and comes back is never "new" again

`InsightsStore.swift:167-168` compares against `knownSignatures(for:)`, which at `:429-435`
unions **every record ever** for that location:

```swift
for r in records where Self.locationKey(forPath: r.folderPath) == key {
    sigs.formUnion(r.findings)
}
```

Once a signature has been recorded it can never be new again. So: find a secret, delete it,
re-introduce it, re-scan — `newFindingsCount` is **0**. The "New (Last Scan)" tile stays
flat, the trend chart's new-per-scan bar shows nothing, and the scan reminder that keys off a
new-findings delta never fires. The user is told nothing changed, about the exact event they
would most want to know about.

Note this is a *different* bug from the one already pinned in
`InsightsDeltaTests.swift` — that one is about the signature's identity collapsing distinct
values (see `ios-issue-insights-signature-occurrence.md`); this one is about the baseline the
set difference is taken against.

**Suggested fix:** compare against the location's **previous** record, not the union of all
of them. Android's `InsightsMath.previousForLocation` picks it by `dateMillis` rather than
list position, so a restored file or a clock change cannot make an older scan the baseline
for a newer one. This also makes "new" and "cleared up" two directions of one comparison, so
they can never disagree about which scan they are relative to.

## 4. `notFullyExamined` ignores the engine's own stated causes

`ScanModels.swift:389-398`:

```swift
var isVerifiedClean: Bool { findingCount == 0 && error.isEmpty && !incomplete }
var notFullyExamined: Bool { !error.isEmpty || incomplete }
```

Neither consults `notExamined`, even though the same struct carries it. The engine sets
`Incomplete` and `NotExamined` **independently** (`pkg/scan.Result`), so a file can arrive
with a stated cause and `incomplete == false` — and then zero findings reads as a clean bill
of health for a file the engine has explicitly said it did not examine.

**Suggested fix:** `notFullyExamined` also returns true when `notExamined` is non-empty.
Cheap, and only ever conservative — the failure mode it prevents is a false clean, and the
failure mode it introduces is an unnecessary caveat.

## 5. `NotExaminedInfo.sentence` is missing "not a regular file"

`ScanModels.swift:266-289` maps six causes plus a default. The engine documents **seven**
named causes at v2.4.1 (`pkg/scan.NotExaminedFile.Cause`); the missing one is:

```
"not a regular file"   a named pipe, socket, device node, or a Windows junction/reparse
                       point; the entry is not readable content and was not opened
```

It currently renders as the generic *"This file was not fully examined."*, which is not wrong
but loses the actionable part.

Android's wording: *"This isn't an ordinary file — it may be a device, pipe or shortcut — so
it was not opened."*

The Go contract test `mobile-shared/incomplete_reason_test.go`'s known-cause set has been
widened to the engine's full taxonomy and now names both platforms, so a cause added upstream
fails there first, before either client silently degrades.

## 6. No remediation tracking (feature gap)

Grepping `ios/FerretScan/` for `remediat`, `clearedUp` and `cleared up` returns nothing.

After tidying a folder, "no current findings" alone does not tell the user whether the
exposure was **dealt with** or merely **not looked for** — and those are the two outcomes a
security tool must not conflate. Android now shows what the last scan cleared up on Home and
an all-time total in Insights.

The part worth copying rather than re-deriving is the **honesty guard**: turning a detector
off makes everything it produced vanish from the next scan, and a naive diff reports that as
remediation — the app congratulating the user for data still sitting on the device. Android
stamps each record with a fingerprint of the detectors that ran and only compares two scans
that carry the same one; an empty fingerprint means *unknown*, so pre-feature history refuses
to act as a baseline instead of claiming existing findings were freshly cleared.

All-time is a count of **events**, not the size of a set: clear a finding, watch it return,
clear it again — that is 2, which no set difference over the history can express. It depends
on #3 above being fixed first.

---

## Parity reference

| Item | Android change | Tests |
|---|---|---|
| 1, 2 | `ReportBuilder.kt` (`emptyMessage`/`emptyCaveat`/`incompleteNote`, CSV caveat rows), `ReportExporter.kt` (`notFullyExamined`, `coverageExplanation`) | `CleanClaimTest`, `NotExaminedTest`, `FalseCleanTest` |
| 3 | `InsightsMath.appended` + `previousForLocation`; `knownSignatures` deleted | `RemediationTest.aFindingThatComesBackIsNewAgainAndCanBeRemediatedTwice` |
| 4 | `FileFindings.notFullyExamined` | `NotExaminedTest.aStatedCauseAloneIsEnoughToDisqualifyAClean` |
| 5 | `NotExaminedInfo.sentence` + `DOCUMENTED_CAUSES` | `NotExaminedTest.everyCauseTheEngineDocumentsHasItsOwnSentence` |
| 6 | `ScanRecord.remediatedCount`/`coverageKey`, `InsightsMath.remediation` | `RemediationTest` (19 cases) |

One Android-only detail worth knowing for #1: Android's per-file caveat used to render the
engine's whole-run prose line verbatim, which — measured from the facade, not assumed — is an
absolute path inside the app's own scratch directory plus engine vocabulary
(`cannot parse: /…/scan-import/<uuid>/payroll.docx: Text Extractor: no text extracted…`).
iOS avoided that from the start by mapping the cause to a sentence, which is why #5 is the
only cause-related item on the iOS list.
