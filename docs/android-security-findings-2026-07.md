# Android Security Findings & Remediation — Ferret Scan

**Date:** 2026-07-21
**Branch reviewed:** `feature/ios-telemetry` (Android source was unchanged on that branch)
**Scope:** `android/app/src/main/java/com/awslabs/ferretscan/**`, `AndroidManifest.xml`, `app/build.gradle.kts`, `proguard-rules.pro`, `gradle.properties`
**Status:** ✅ **All six findings remediated** on branch `android-security-findings-2026-07` (Android follow-up to the same review round that fixed the iOS + shared-Go findings in code). Each fix ships with a regression test in `SecurityFindingsTest.kt` (A-1/A-5/A-2/A-3) or is a documentation/manifest change (A-6/A-4). See the per-finding **Remediation (applied)** notes below.

This document is the Android half of an independent verification of an external security review. The iOS findings (history-file backup hardening, clipboard `localOnly`, exported-report cleanup, CSV formula-injection guard, and the shared Go-facade panic-return and mask-leak bugs) were remediated directly. The Android issues below were surfaced by a dedicated adversarial sweep and are all previously unreported.

---

## Acknowledged existing strengths (not re-reported)

The Android app already implements a strong privacy posture, confirmed during this sweep:

- `FLAG_SECURE` set app-wide (blocks screenshots / app-switcher thumbnails / screen recording).
- SAF path-traversal guard via `safe()` and a `MAX_TREE_DEPTH = 100` recursion cap.
- Scan history stored in `noBackupFilesDir`; `android:allowBackup="false"` in the manifest.
- CSV formula-injection guard (`ReportBuilder.q()`, CWE-1236) with a regression test.
- Clipboard copies flagged `EXTRA_IS_SENSITIVE` on API 33+, with a token-scoped delayed clear.
- The all-detectors-disabled guard in `ScanViewModel`.
- **No logging anywhere** — zero `Log.*` / `println` / `printStackTrace` in `app/src/main/java`, so no PII/secret leakage to logcat.
- **No network code** — no `INTERNET` permission, no HTTP/socket usage; the on-device promise holds at the network layer.
- **No `FileProvider`** — report exports go through SAF `CreateDocument`, so the app vends no `content://` URIs and there is no over-scoped `filepaths.xml` to misconfigure.
- Only `MainActivity` is exported; no exported providers/services/receivers, no deep-link intent filters, no `PendingIntent` anywhere, no `android:debuggable`.
- Release build has `isMinifyEnabled` + `isShrinkResources`; ProGuard keeps are limited to the JNI-reached `gomobile`/`go.**` packages.
- `SampleData` is gated behind `BuildConfig.DEBUG` at every call site and stripped from release by R8; its "secrets" are AWS-reserved documentation example values.

---

## Findings

| #   | Title                                                                        | Severity   | Location                                                   | Status                                 |
| --- | ---------------------------------------------------------------------------- | ---------- | ---------------------------------------------------------- | -------------------------------------- |
| A-1 | `safe()` misses `.`/`..` → scratch-mirror escape + in-sandbox file overwrite | **MEDIUM** | `SafImporter.kt`                                           | ✅ Fixed                               |
| A-2 | Unvalidated exported `EXTRA_ROUTE` → `navigate()` crash DoS / forced nav     | LOW        | `AppShortcuts.kt`                                          | ✅ Fixed                               |
| A-3 | Engine panic / empty JSON decoded as "no findings" (silent false-negative)   | LOW        | `Bridge.kt`; `ScanViewModel.kt`                            | ✅ Fixed                               |
| A-4 | No `android:dataExtractionRules` — device-to-device transfer not excluded    | LOW        | `AndroidManifest.xml`; `res/xml/data_extraction_rules.xml` | ✅ Fixed                               |
| A-5 | `deleteMirror` prefix check lacks a trailing separator                       | INFO       | `SafImporter.kt`                                           | ✅ Fixed                               |
| A-6 | Scan history persists user filenames inside stored paths                     | INFO       | `InsightsStore.kt`                                         | ✅ Fixed (invariant wording corrected) |

---

### A-1 — `safe()` does not neutralize `.`/`..` path components (MEDIUM)

**What the code does.** `SafImporter.safe()` sanitizes untrusted SAF display names before they are used to build cache paths:

```kotlin
// SafImporter.kt:156
private fun safe(name: String): String = name.replace(File.separatorChar, '_')
```

It is applied to directory names at `SafImporter.kt:147` (`File(dest, safe(name))`, which controls the recursion destination) and to file names at `SafImporter.kt:149` (`uniquePath(dest, safe(name), used)`, which controls the materialized cache path).

**The issue.** `safe()` only replaces the `/` separator. A SAF `DocumentFile.name` of exactly `"."` or `".."` passes through unchanged. The class's own docstring (`SafImporter.kt:43-50`) explicitly names a **hostile or buggy DocumentsProvider** in its threat model — that is the stated reason `MAX_TREE_DEPTH` exists. Under that same threat model, a malicious cloud-connector / DocumentsProvider that the user grants a tree URI to can legitimately report a child directory named `".."`. This is untrusted input (BSC1 — Input Validation: SAF display names must be validated as an allowlist / normalized, not filtered with a single-character denylist).

**Failure scenario (recursive scan).** `collect()` recurses into a `".."` directory with `dest = File(mirrorRoot, "..")`, which resolves to `noBackupFilesDir` — one level _above_ the `scan-import` mirror root. Files under it get materialized (plaintext) into `noBackupFilesDir` directly. Two cleanup invariants then break:

- `deleteMirror` (`SafImporter.kt:101-105`) refuses the file because `absolutePath.startsWith(mirrorRoot.absolutePath)` is now false, so the **per-file cleanup silently no-ops**.
- `clearMirror` (`SafImporter.kt:112-114`) and the launch purge (`MainActivity.kt:74`) only delete the `scan-import` subtree, so the escaped plaintext copy **persists on disk past the scan session** — directly violating the app's central "scanned copies are deleted immediately / ~one file peak on disk" promise shown to the user at `MainActivity.kt:1226`.
- With nested components (`".."/".."/databases/x`), `File(cachePath).outputStream()` resolves `..` at the OS level, allowing **overwrite of arbitrary app-private files** (DataStore prefs, `scan_history.json`) with provider-controlled bytes. This stays within the app's UID sandbox (Linux permissions prevent cross-app writes), but is a within-sandbox path-traversal / integrity issue (CWE-22).

**Fix.** Harden `safe()` to reject empty, `.`, and `..` names, and add a canonical-path containment check before writing in `importOne`:

```kotlin
// SafImporter.kt — safe()
private fun safe(name: String): String {
    val stripped = name.replace(File.separatorChar, '_').replace('\\', '_')
    return when (stripped.trim()) { "", ".", ".." -> "_"; else -> stripped }
}

// SafImporter.kt — importOne(), defense-in-depth before writing the copy
val out = File(entry.cachePath)
if (!out.canonicalPath.startsWith(mirrorRoot.canonicalFile.path + File.separator)) return null
```

This is the highest-value Android fix: it is the one issue that breaks the app's core on-disk-cleanup invariant, and it does so under exactly the hostile-provider threat model the code already claims to defend against.

**Remediation (applied).** `SafImporter.safe()` now replaces both `/` and `\`, then maps empty/`.`/`..` (after trim) to `_`. A pure `SafImporter.contains(root, file)` was added and is called in **both** `importOne` (before any write) and `deleteMirror`: it canonicalizes the target, appends a trailing `File.separator` to both sides, and requires the target to be under `mirrorRoot + separator`, failing closed on a canonicalization error. `safe()` and `contains()` are exercised by `SecurityFindingsTest` (`safeRejectsTraversalAndSeparatorNames`, `containsRejectsTraversalEscapeAboveRoot`, `containsRejectsSiblingSharingRootPrefix`, `containsAcceptsFilesStrictlyUnderRoot`).

---

### A-2 — Unvalidated exported `EXTRA_ROUTE` reaches `navController.navigate()` (LOW)

**What the code does.** `MainActivity` is `android:exported="true"` (`AndroidManifest.xml:20-30`, required for the launcher). The launch intent's string extra is read at `AppShortcuts.routeFrom` (`AppShortcuts.kt:86`), seeded into `pendingShortcutRoute` on cold start (`MainActivity.kt:85`) and in `onNewIntent` (`MainActivity.kt:112-116`), then in a `LaunchedEffect` (`MainActivity.kt:244-256`) any value other than `null`/`"scan"` falls through to `else -> navigateTopLevel(route)`, which calls `navController.navigate(route)` (`MainActivity.kt:225-230`).

**The issue.** The route token is never validated against the known destinations. `EXTRA_ROUTE`'s key is a public constant (`AppShortcuts.kt:25`), so any app on the device (or ADB) can `startActivity` targeting `MainActivity` with an arbitrary `EXTRA_ROUTE`.

**Failure scenario.** A route string matching no registered destination makes `NavController.navigate` throw `IllegalArgumentException` on the main thread → **app crash (DoS of the security tool)**. A crafted token can also force navigation to arbitrary in-app destinations, though they render nothing sensitive without an active scan session, so real impact is limited to DoS + UX hijack. Local vector only; no data exfiltration, no remote path.

**Fix.** Allowlist the untrusted extra against the three known tokens (BSC1 — Input Validation):

```kotlin
// MainActivity.kt / AppShortcuts.kt
fun routeFrom(intent: Intent?): String? =
    intent?.getStringExtra(EXTRA_ROUTE)?.takeIf {
        it in setOf(ROUTE_SCAN, ROUTE_DASHBOARD, ROUTE_INSIGHTS)
    }
```

**Remediation (applied).** `AppShortcuts` now has an `internal sanitizeRoute(route)` that returns the token only if it is in `KNOWN_ROUTES = {ROUTE_SCAN, ROUTE_DASHBOARD, ROUTE_INSIGHTS}`, else null; `routeFrom` funnels the intent extra through it. An unknown token becomes null, which the `MainActivity` `LaunchedEffect`'s `null -> {}` branch already ignores (no `navigate`, no crash). Covered by `SecurityFindingsTest.sanitizeRouteAllowsOnlyPublishedTokens` / `sanitizeRouteDropsUnknownOrHostileTokens`.

---

### A-3 — Engine panic / empty JSON return decoded as "no findings" (LOW)

**What the code does.** `Scanner.decode` (`Bridge.kt:114-116`):

```kotlin
val obj = runCatching { JSONObject(json) }.getOrNull() ?: return emptyList()
```

An empty string or malformed JSON yields `emptyList()`, not an error. In the scan loop (`ScanViewModel.kt:496-503`), `Scanner.scan(...).firstOrNull()` then becomes `null`, so no `FileFindings` and no `accessErrors` entry is recorded for that file.

**The issue.** This is safely _non-crashing_ (it correctly withstands the Go facade's panic return — which, note, this review separately fixed on the Go side so the facade now returns a JSON error rather than `""`). But on the Android side an engine-level failure is **silently indistinguishable from a clean or not-yet-scanned file**: the file appears un-scanned in the UI, yet `recordCompletedScan` (`ScanViewModel.kt:622`) marks the scan complete. This contrasts sharply with the deliberate "fail loudly" handling for _read_ failures (`ScanViewModel.kt:467-493`, which surface a `SkippedFile` + `accessError`). For a security tool, a false-negative that reads as "clean" is the worst-shaped failure.

**Fix.** Distinguish a decode failure from a genuine empty result and surface it. Have `Scanner.decode` return `null` (not `emptyList()`) on unparseable/empty input, and in the scan loop treat a null result for a classified document as an access error / incomplete file — the same channel already used for read failures — rather than dropping it silently.

> Note: The paired Go-side fix (named return + `recover` re-marshalling in `ScanDocuments`/`FindDocuments`) has been applied in `mobile-shared/`, so in practice the facade now returns a JSON error string. A-3 is still worth fixing because the Android decoder should not treat _any_ empty/garbage input as "clean," regardless of the engine's behavior.

**Remediation (applied).** `Scanner.decode(json)` now returns `List<FileFindings>?` and yields **null** on an undecodable response (empty string, malformed JSON, or a missing `results` array), while a genuine parseable `{"results":[]}` still returns an empty list. A new `Scanner.scanOrNull(...)` surfaces that distinction; `Scanner.scan(...)` remains a non-null convenience wrapper (`.orEmpty()`) for the reveal-rescan and sample-data callers that don't need it. The per-file scan loop (`ScanViewModel`) uses `scanOrNull`: on a null result for a document it classified as scannable, it drops the doc, emits a `"Could not be read"` skip, and records an `accessError` — the same fail-loud channel used for read failures — instead of silently reading as clean. `decode` is `internal` and covered by `SecurityFindingsTest` (`decodeReturnsNullOnEmptyOrGarbage`, `decodeReturnsEmptyListForAGenuineCleanScan`, `decodeParsesFindingsForAPopulatedResult`).

> **Review follow-up (all-files-fail case).** An adversarial review of the fix found a residual gap: because `ScanUiState.hasScanned` was defined as `findingsByPath.isNotEmpty()`, an _engine-wide_ failure — where **every** classified document returns null (a panic / JNI-init failure) — left `findingsByPath` empty, so `hasScanned` was false and the "results are partial" warning + scan-completion flow (both gated on `hasScanned`) were suppressed; the failure then read like an ordinary "N skipped" chip. Fixed by adding `ScanUiState.contentScanCompleted` (set true when a content scan finishes, even with zero findings) and redefining `hasScanned = findingsByPath.isNotEmpty() || contentScanCompleted`; the findings-present sense is now `hasFindings`, used by `recordCompletedScan` so an engine-failure scan is never persisted as a misleading clean record. Covered by `SecurityFindingsTest` (`allFilesFailScanStillCountsAsScannedButHasNoFindings`, `notYetScannedIsNeitherScannedNorHasFindings`, `aScanWithFindingsMapNonEmptyReadsAsScanned`).

---

### A-4 — No `android:dataExtractionRules`; `allowBackup=false` doesn't cover device-to-device transfer on API 31+ (LOW)

**What the code does.** `targetSdk = 36` (`app/build.gradle.kts:20`); the manifest sets `android:allowBackup="false"` (`AndroidManifest.xml:13`) but declares no `android:dataExtractionRules` / `android:fullBackupContent`. The preferences DataStore lives in the regular files dir, **not** `noBackupFilesDir` (`SettingsStore.kt:18`, `preferencesDataStore(name = "ferret_scan_prefs")`), and persists `last_tree_uri` (`SettingsStore.kt:37,67-71`) plus all scan settings.

**The issue.** On Android 12+ (`targetSdk 31+`), `allowBackup="false"` disables cloud/adb backup but **not** device-to-device (D2D) migration. Without a `dataExtractionRules` `<device-transfer>` exclusion, the DataStore prefs — including the last-scanned folder URI, which embeds a user folder name hinting where sensitive data lives — are eligible for D2D transfer. Low impact: no raw values migrate, and the URI _grant_ does not transfer (so the URI is dead on the new device), but the folder-name string still migrates as metadata. The masked `scan_history.json` is safe here — it is in `noBackupFilesDir` (`InsightsStore.kt:398`), excluded from both channels.

**Fix.** Add `android:dataExtractionRules="@xml/data_extraction_rules"` to the `<application>` tag, with both `<cloud-backup>` and `<device-transfer>` disabled (or explicitly excluding `datastore/`), so the privacy posture holds across D2D migration.

```xml
<!-- res/xml/data_extraction_rules.xml -->
<data-extraction-rules>
    <cloud-backup><exclude domain="file" /></cloud-backup>
    <device-transfer><exclude domain="file" /></device-transfer>
</data-extraction-rules>
```

**Remediation (applied).** Added `res/xml/data_extraction_rules.xml` excluding the `file`, `database`, `sharedpref`, `external`, and `root` domains from **both** `<cloud-backup>` and `<device-transfer>`, and set `android:dataExtractionRules="@xml/data_extraction_rules"` on the `<application>` tag. `allowBackup="false"` is retained (it governs pre-API-31 devices); together they close the cloud/adb _and_ D2D channels, so the last-scanned tree URI (and its folder-name hint) no longer migrates.

---

### A-5 — `deleteMirror` prefix check lacks a trailing separator (INFO / hardening)

**What the code does.** `SafImporter.kt:103`:

```kotlin
if (!f.absolutePath.startsWith(mirrorRoot.absolutePath)) return false
```

**The issue.** A sibling directory such as `.../scan-import-tmp` would satisfy `startsWith(".../scan-import")`. Not currently exploitable (all inputs originate from `importOne` under the mirror), but it is a brittle containment check that becomes relevant once A-1's canonicalization is in place.

**Fix.** Append the separator and compare canonical paths:

```kotlin
if (!f.canonicalPath.startsWith(mirrorRoot.canonicalFile.path + File.separator)) return false
```

**Remediation (applied).** Folded into the A-1 change: the shared `SafImporter.contains(root, file)` helper canonicalizes and appends the trailing separator, so `deleteMirror` (and `importOne`) both reject a sibling like `scan-import-tmp`. Pinned by `SecurityFindingsTest.containsRejectsSiblingSharingRootPrefix`.

---

### A-6 — Scan history persists user filenames inside stored paths (INFO)

**What the code does.** `FindingSignature.filePath` is persisted (`InsightsStore.kt:19-25`, encoded at `:311-318`; `extractSigned` at `:289` uses the cache path, which contains the original display name). The class comment claims "Only masked shapes and counts are persisted; no raw values" (`InsightsStore.kt:394-395`).

**The issue.** Values are indeed masked, but the persisted `filePath` / `folderPath` / `folderName` retain user file and folder names on disk (e.g. a file literally named `john-doe-ssn.pdf`). This is app-private and in `noBackupFilesDir`, so exposure is minimal, but a sensitive _filename_ is retained across launches — a slight deviation from the stated "shapes and counts only" invariant.

**Fix.** Either hash/truncate the stored path if filename retention is a concern, or update the invariant wording to acknowledge that file/folder _names_ (not contents) are retained. (This mirrors an equivalent iOS observation; the iOS history file was additionally hardened for backup exclusion + at-rest protection in this review round.)

**Remediation (applied).** Chose the wording correction over hashing: the folder _name_ is intentionally shown in Insights and on the Home landing, and `folderPath` is the rescan dedup identity, so hashing would break real UX and dedup for a marginal, already-bounded exposure (app-private, `noBackupFilesDir`, and now — via A-4 — excluded from D2D too). Updated the `InsightsStore` KDoc to state precisely that masked shapes + counts are persisted and that file/folder _names_ (never contents) are retained, with the exposure bounds. Matches the iOS resolution (names kept; backup/at-rest hardened instead).

---

## Suggested remediation order

All six were remediated together on branch `android-security-findings-2026-07`, in this order:

1. **A-1** (MEDIUM) — harden `safe()` + add the canonical-path containment check in `importOne`. This is the only issue that breaks a core security invariant. ✅
2. **A-5** (INFO) — fold the trailing-separator/canonical fix into the same change as A-1 (they touch adjacent code). ✅
3. **A-2** (LOW) — allowlist `EXTRA_ROUTE` (a few lines, removes a crash DoS). ✅
4. **A-3** (LOW) — make the engine-return decoder fail loudly instead of silently. ✅
5. **A-4** (LOW) — add `data_extraction_rules.xml`. ✅
6. **A-6** (INFO) — decide between hashing stored paths or correcting the invariant wording (chose wording). ✅

10 regression tests (`SecurityFindingsTest.kt`) cover the four code-logic fixes; the full suite is 103 tests, debug + release (R8) clean.

## Cross-references

- iOS parity: the CSV formula-injection guard (Android's `ReportBuilder.q()`) was ported to iOS `ReportGenerator` in this review round; the shared Go-facade panic-return and `maskValue` symbol-leak bugs (which affect both platforms) were fixed in `mobile-shared/`.
- Governance: ARCC was queried; **BSC1 (Input Validation)** applies to A-1/A-2 (untrusted SAF names and intent extras), and **BSC4 (never log secrets/PII)** was verified as satisfied (no logging anywhere in the Android source).
