<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ferret Scan — Telemetry

**What this is:** Ferret Scan runs entirely on-device and nothing a scan touches
leaves the device. The **one** sanctioned exception is anonymous usage telemetry
via [TelemetryDeck](https://telemetrydeck.com), used to understand how the app is
used and where to invest. This document is the source of truth for exactly what
is collected and how privacy is preserved. See also SPEC §2.14 / §7.1 and the
two implementations, which are kept deliberately identical in events, parameter
keys and bucket boundaries: `ios/FerretScan/Utilities/Telemetry.swift` and
`android/app/src/main/java/com/awslabs/ferretscan/Telemetry.kt`.

**Both platforms are implemented.** Everything below applies to each, with these
Android-specific mechanics: the App ID arrives as a manifest `meta-data`
placeholder from the empty-by-default Gradle property `telemetryDeckAppId`
(rather than an xcconfig); the TelemetryDeck AAR's auto-start `ContentProvider`
is removed so `Telemetry.configure()` is the only thing that can start the SDK;
`INTERNET` is declared explicitly in the app manifest (the AAR adds it
transitively regardless, so the app states the decision rather than inheriting it
invisibly) while `ACCESS_NETWORK_STATE` stays removed; the identifier salt is a
separate committed constant, since the two platforms have separate install-id
spaces; and `aiDownRanked` is always `0` because Android's AI verdict model is
raise-only — it is still sent so the parameter set matches iOS and a non-zero
value would visibly mean that invariant had broken.

## Design in one paragraph

All telemetry routes through a single choke point — the `Telemetry` enum. Events
are a **closed set** (call sites cannot invent event names) and parameters are
**typed**: bucketed counts, booleans, and closed-enum "choices". There is
**deliberately no String-typed parameter**, so file names, paths, raw
extensions, finding values, masked shapes, OCR text, and error-message text are
*structurally impossible* to send — a content leak would be a compile error, not
a policy someone has to remember. The SDK is **dormant** until an App ID is
injected at build time (empty by default → no SDK init, no network), so local,
CI, and fork builds never transmit. DEBUG builds send to TelemetryDeck's Test
Mode; unit/UI tests never send.

## Privacy verdict

An independent adversarial audit (one skeptic per metric plus a whole-surface
correlation pass) reviewed this surface. Verdict: **privacy-preserving.** Every
field is a low-entropy enum/bool or a bucketed count; joined with the pseudonymous
install id the incremental re-identification risk is negligible (dominated by
TelemetryDeck's own device/OS base parameters). The audit's one HIGH finding —
emitting one signal *per validator that fired*, which would let the backend
reconstruct the exact **set** of sensitive-data categories a device holds — was
**fixed before this doc**: we now send only a bucketed *breadth* count (how many
distinct validators fired, never which).

The app's privacy manifest, `ios/FerretScan/Shared/PrivacyInfo.xcprivacy` (shipped
in the iOS app, the widget and the Mac app), declares exactly what this surface
sends: **Product Interaction** and **Device ID** (the pseudonymous install id),
analytics purpose only, not linked to the user, not used for tracking, no tracking
domains. That matches the manifest TelemetryDeck's SDK ships for itself. A new
metric that would collect any other Apple data type must update the manifest too.

## What we capture

Counts are **bucketed**, never exact. Two tiers:
- **behavioral** (activity: files, photos) — fine at the bottom, exact `0–5`, then
  `6-10 · 11-25 · 26-50 · 51-100 · 101-500 · 501-1000 · 1001-5000 · 5001-25000 ·
  25001-100000 · 100000+`.
- **sensitive** (anything describing the user's data footprint) — coarser:
  `0 · 1 · 2 · 3-5 · 6-10 · 11-25 · 26-100 · 100+`.

Both tiers end in an **unbounded catch-all** (`100000+` for behavioral, `100+`
for sensitive), so any value above the listed ranges — no matter how large —
collapses into that top bucket. No exact number ever escapes, and there is no
value a count can take that falls outside a bucket. In the table below, count
rows show a representative low-to-high span; every one of them ends in its tier's
`+` catch-all even where the example is abbreviated.

| Event | Field | Type / shape | Example values | Why | Privacy safeguard |
|---|---|---|---|---|---|
| `App.launched` | firstLaunch | flag (bool) | true / false | Activation funnel (first-ever vs returning) | Local UserDefaults bit; not scan content; ≤1 bit |
| `App.launched` | aiCapability | choice — 6-case enum | available, unsupportedOS, deviceNotEligible, appleIntelligenceNotEnabled, modelNotReady, unavailableOther | Why the on-device AI can/can't run — where to invest | Device-capability state only; localized explanation string **not** sent; low cardinality |
| `App.launched` | detectorsEnabled | choice — 6-case fraction | all, most, half, few, minimal, none | Is the detector surface under-used? | Coarse fraction only — never the exact toggle combination (that would be a multi-bit quasi-identifier). Total = `Scanner.availableChecks().count` (the live engine list — currently 20), computed, never hardcoded |
| `Scan.folder.completed` | files | count — behavioral | 3, 6-10, 5001-25000, **100000+** | Folder size / large-scan performance | Exact only at small common counts; ranges above; unbounded `100000+` catch-all |
| `Scan.folder.completed` | findings | count — sensitive | 0, 3-5, 26-100, **100+** | Overall detection volume | Aggregate count; no value/type/name/path; unbounded `100+` catch-all |
| `Scan.folder.completed` | high / medium / low | count — sensitive (×3) | 0, 1, 3-5, **100+** | Confidence-band mix for detector calibration | Aggregate counts; never combined with a type/validator token; `100+` catch-all |
| `Scan.folder.completed` | hadFindings | flag (bool) | true / false | Fast "found anything?" funnel bit | Determined by findings>0 |
| `Scan.folder.completed` | firstScan | flag (bool) | true (once) / false | Is the first scan an aha or a dud? | One-shot local bit; not content |
| `Scan.folder.completed` | scanDuration | choice — 5-bucket enum | <1s, 1-5s, 5-30s, 30-120s, 120s+ | Scan performance sizing | Bucketed wall-clock; never raw ms |
| `Scan.folder.completed` | topBand | choice — 4-case enum | none, low, medium, high | Peak severity present (none = clean); is detection landing? | Sealed enum; derivable from h/m/l already sent |
| `Scan.folder.completed` | scannedImages / scannedPdf / scannedDocument / scannedSpreadsheet / scannedCode | flag (bool) presence, ×5 | scannedPdf=true, scannedCode=false | Which coarse file-type categories users scan (format/perf priorities) | **Presence only**, from extension → closed `FileCategory` on-device; raw ext/name/path never sent; **not counts** |
| `Scan.folder.completed` | distinctValidatorTypes | count — sensitive | 0, 1, 3-5, **100+** | Breadth of detection (how many *kinds* found) for detector tuning | Count only — reveals breadth, **never which** validators (no category-set leak); sensitive tier, `100+` catch-all |
| `Scan.photo.completed` | photos | count — behavioral | 1, 6-10, **100000+** | Photo-batch size / performance | Same as `files`; unbounded `100000+` catch-all |
| `Scan.photo.completed` | findings / high / medium / low | count — sensitive | 0, 1, 3-5, **100+** | Detection volume + band mix for photo OCR | Aggregate only; `100+` catch-all |
| `Scan.photo.completed` | hadFindings / firstScan | flag (bool) | true / false | Funnel bits | As above |
| `Scan.photo.completed` | scanDuration / topBand | choice | <1s…120s+ / none…high | OCR performance / peak severity | As above (no file-type flags — inputs are all images) |
| `Scan.photo.completed` | distinctValidatorTypes | count — sensitive | 0, 1, 3-5, **100+** | Detection breadth | As above; `100+` catch-all |
| `Findings.revealUsed` | *(none)* | event only | — | User tapped to reveal a masked value (feature usage) | Signal name only — **never what was revealed** |
| `AI.secondOpinionUsed` | findings | count — sensitive | 0, 1, 3-5, **100+** | How many findings the AI reviewed | Aggregate; no value/type/text; `100+` catch-all |
| `AI.secondOpinionUsed` | aiUpRanked / aiDownRanked / aiUnchanged | count — sensitive (×3) | 0, 1, 3-5, **100+** | Directional AI impact. The AI is **raise-only**: `aiUpRanked` counts findings raised to High (catching under-scored risk); `aiUnchanged` counts everything else, including advisory `likelyTest` (which no longer moves the band). `aiDownRanked` is retained for schema stability but is now always 0. | Aggregate only; never combined with type/band/validator; `100+` catch-all |
| `Report.exported` | pdf **or** csv | flag (bool) | true | Which export format is used | Single format bool — no file name / path / size / content |
| `Scan.error` | *(none)* | event only | — | A scan hit an error (reliability) | Presence only — no category, path, or message text |
| *(all events)* | install id | salted hash | opaque | Unique-user / retention counts | `sha256(identifierForVendor + fixed app salt)` — app-specific (no cross-app correlation), salt never transmitted |
| *(all events)* | device / OS base params | TelemetryDeck auto | model, OS, locale, screen, app version, a11y flags | TelemetryDeck's standard analytics context | Sent by the SDK, not by our code; no IP stored, no cross-app tracking |

## What we deliberately do NOT send

- **File / folder names and paths** — no parameter type can hold them.
- **Raw file extensions** — collapsed on-device to a closed `FileCategory`; only presence booleans leave.
- **Finding values, masked shapes, or the revealed value** — `Findings.revealUsed` is event-only.
- **OCR text or any extracted content.**
- **Error-message text** — `Scan.error` is presence-only, no category/path/message.
- **Which validators fired** — only a bucketed *count* of distinct validators, never the set of categories.
- **The exact detector toggle combination** — only a coarse enabled-fraction bucket.
- **Exact counts** — everything countable is bucketed.
- **Raw scan duration in ms** — coarsened to 5 buckets.
- **The localized AI-availability text** — only the closed `AICap` enum case.
- **IP addresses / cross-app identifiers** — TelemetryDeck stores no IP; the app-specific salt blocks cross-app correlation.

## How to add a metric safely

1. Add a case to the closed `Event`, `CountKey`, `FlagKey`, or `Choice` — never a String parameter.
2. A count that describes the user's data footprint goes in the **sensitive** tier; activity counts in **behavioral**.
3. A categorical value must be a concrete closed enum's `rawValue` (add the enum if needed).
4. Never emit one signal *per item* of a sensitive set (it reconstructs the set server-side); send a bucketed breadth count instead.
5. Update this doc's table and SPEC §2.14.

## Enabling / configuring

Telemetry is dormant unless a build injects `TELEMETRY_DECK_APP_ID_IOS`. The App ID
is kept **out of version control** in a gitignored `ios/Config/Local.xcconfig`
(see `Local.xcconfig.example`); release/CI builds may inject it via
`xcodebuild … TELEMETRY_DECK_APP_ID_IOS=<uuid>`. Settings shows a disclosure row
(active / not-active + what is and isn't collected).
