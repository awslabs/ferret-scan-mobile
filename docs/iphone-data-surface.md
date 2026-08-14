<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# iPhone data surface — where a user's sensitive info actually lives

**Audience:** product planning. A PC-derived scanner thinks in folders; an
iPhone user's sensitive data lives in app silos, most of which have dedicated
iOS frameworks (or no access at all). This doc maps every meaningful data
location on an iPhone, whether ferret-scan can reach it today, what integration
work each needs, and which upstream validator gaps they expose.

Legend: 🟢 scannable today · 🟡 reachable with new integration work ·
🔴 walled off by iOS (no third-party access)

---

## 1. Reachable today (Files-app visible; the current folder picker covers these)

| Location                                                     | Access path                                                    | What sensitive data lives there                               | Status                             |
| ------------------------------------------------------------ | -------------------------------------------------------------- | ------------------------------------------------------------- | ---------------------------------- |
| On My iPhone (app containers exposed to Files)               | `UIDocumentPicker(.folder)` — current flow                     | Downloaded PDFs, bank statements, tax docs, scans, exports    | 🟢                                 |
| iCloud Drive                                                 | Same picker; `FileMaterializer` already downloads placeholders | Everything users park in iCloud: IDs, contracts, spreadsheets | 🟢                                 |
| Downloads folder                                             | Files app → Downloads (iCloud or local)                        | Email attachments saved, web downloads, e-tickets, statements | 🟢                                 |
| Third-party File Providers (Google Drive, Dropbox, OneDrive) | Same picker — File Provider extension surfaces them            | Whole personal cloud accounts                                 | 🟢 (materializer handles download) |
| Documents shared into our app ("Open In" / share sheet)      | Scan-on-share (Enhanced roadmap item)                          | Any single file from Mail, Safari, Messages                   | 🟡 planned                         |

**Product note:** users don't think "folders." First-run smart suggestions
("Scan your Downloads", "Scan iCloud Drive") would turn the picker from a
filesystem chore into a one-tap action. Already on the Basic candidate list.

---

## 2. Reachable with dedicated iOS framework integrations (new code, real value)

Each of these needs a purpose-built importer (like `SafImporter`/`FolderPicker`)
that pulls content into the scan pipeline, plus a privacy-string in Info.plist.
The engine consumes text/files — so each importer's job is "turn this silo into
scannable text/files, scan, delete the temp copy" (same lifecycle discipline as
today).

| Location                      | iOS API                                                                   | What sensitive data lives there                                                                                                                                 | Engine gap                                                                                                           |
| ----------------------------- | ------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| **Photo library**             | `PhotosPicker` / PhotoKit (user-selected subset; `.limited` supported)    | Photos of passports, driver's licenses, insurance cards, whiteboards, screenshots of 2FA codes/banking apps — arguably the #1 sensitive-data store on any phone | None (see §4) — Vision OCR text → scratch file → `ScanDocuments`                                                     |
| **Screenshots specifically**  | PhotoKit smart album `screenshots`                                        | Screenshots are disproportionately sensitive: bank balances, SSNs from web forms, password managers, private chats                                              | Same OCR gap; also a natural "quick scan" preset                                                                     |
| **Contacts**                  | `CNContactStore`                                                          | Notes fields on contacts often hold SSNs, door codes, account numbers; contact records hold DOBs, addresses                                                     | Validators handle the field _values_; need a contacts→text serializer feeding the engine's stdin/content path        |
| **Calendar & Reminders**      | EventKit                                                                  | Event notes with dial-in codes/passwords, medical appointments (PHI-adjacent), reminders like "renew passport #A1234567"                                        | Same — serialize events/reminders to text, scan content                                                              |
| **Notes app**                 | ❌ No public API for Apple Notes                                          | The single richest free-text store — but Apple provides no third-party read access                                                                              | 🔴 workaround: user exports a note via share sheet → scan-on-share                                                   |
| **Voice Memos / audio files** | Files-visible if saved to Files; Speech framework for transcription       | Recorded meetings, dictated numbers                                                                                                                             | None (see §4) — `SFSpeechRecognizer` transcript → scratch file → scan                                                |
| **Pasteboard (clipboard)**    | `UIPasteboard` (triggers iOS paste notice)                                | Copied passwords, card numbers, addresses — transient but high-risk                                                                                             | None — it's already text. A "check my clipboard" one-tap action. Must be user-initiated (iOS shows the paste banner) |
| **Wallet passes (.pkpass)**   | PassKit can't enumerate other apps' passes; user can share a .pkpass file | Boarding passes (PNR + name), event tickets, loyalty cards with member numbers                                                                                  | .pkpass = zip of JSON — engine likely scans it if unzipped; add a pkpass preprocessor upstream                       |
| **vCard / .ics files**        | Already file-based                                                        | Shared contact cards and invites carry full PII payloads                                                                                                        | Verify engine's router accepts .vcf/.ics as text (likely trivial upstream tweak)                                     |

---

## 3. Walled off — iOS will not let ANY third-party app read these

No integration can reach them; be explicit in marketing/docs so users
understand the boundary (trust through honesty — SPEC's transparency posture).

| Location                                               | Why unreachable                                                                                  | What we can say/do instead                                                        |
| ------------------------------------------------------ | ------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------- |
| iMessage / SMS history                                 | No API, period                                                                                   | Scan message _attachments_ the user explicitly shares to us                       |
| Mail mailboxes                                         | No API for other apps' mail stores                                                               | Scan attachments saved to Files, or shared via share sheet                        |
| Safari history/passwords/Keychain                      | Keychain is per-app; passwords locked to Apple                                                   | Out of scope — passwords are _supposed_ to be there. Not a gap.                   |
| Health data                                            | HealthKit is read-gated per-type & purpose-reviewed; scanning it wholesale would fail App Review | Out of scope; document why                                                        |
| Other apps' sandboxes (WhatsApp, Signal, banking apps) | App sandbox isolation                                                                            | Only what those apps export to Files/share sheet                                  |
| Deleted files / device-wide sweep                      | No raw filesystem access on iOS                                                                  | Never promise "whole-device scan" — position as "scan what you can see and share" |

---

## 4. What needs NO engine changes (most of it)

Two key realizations that make §2 cheaper than it looks:

**Text silos need no new engine capability.** The engine already scans text
files. Contacts, calendar, clipboard, OCR output, and transcripts can all be
serialized to a scratch file → `ScanDocuments` → deleted in a defer — the exact
materialize→scan→delete lifecycle already shipped. An in-memory `ScanText`
facade entry is a **privacy optimization** (keeps clipboard/contact text off
disk entirely, even transiently), not a blocker. Ask upstream eventually; gate
nothing on it.

**OCR is the platform's job, not the engine's.** iOS has shipped on-device OCR
since iOS 15 — Live Text is built on Vision's `VNRecognizeTextRequest`, and we
call the same API (ML Kit Text Recognition on Android). The gap Live Text
leaves: it extracts text for user interaction but never _audits_ it for
sensitive data across the photo library. That audit is our feature — plumbing,
not ML. Zero OCR work upstream or in-app.

## 5. Upstream engine asks (the actual short list)

Per SPEC §8: these go **upstream** — never vendored into this repo. The six
consumer-PII validators originally asked for here (BANK_ACCOUNT, OTP,
DATE_OF_BIRTH, PHYSICAL_ADDRESS, DRIVERS_LICENSE, MEDICAL_ID) **SHIPPED** in engine
**v2.1.1** and the app already surfaces them (the current `engine.lock` pin is
**v2.1.2**, `68a89e2b`). The remaining gaps
are format routing and an optional in-memory entry point:

| # | Ask                                                                                                     | Why (which surface it unlocks)                                                                                           |
| - | ------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| 7 | **.pkpass / .vcf / .ics routing** — accept these formats in `router.CanProcessFile` (pkpass = zip+JSON) | Wallet passes, shared contacts, invites                                                                                  |
| 8 | _(Optimization, not blocker)_ **`ScanText` in-memory entry point** in the mobile facade                 | Keeps clipboard/contact/OCR text off disk during scans — tightens the temp-plaintext window to zero for non-file sources |

_Shipped in v2.1.1:_ **BANK_ACCOUNT / IBAN / routing**, **TWO_FACTOR_CODES / OTP
secrets** (otpauth:// URIs, recovery codes), **DATE_OF_BIRTH**, **PHYSICAL_ADDRESS**,
**DRIVERS_LICENSE** (state formats), and **MEDICAL_ID / PHI markers** (MRN, insurance
member IDs) are all live validators, and the app maps their finer finding types
(`ScanSettings.swift`, `FindingTypeNames`).

---

## 6. Suggested product sequencing

| Phase | Ship                                                                                                                    | Rationale                                                                                                                                                                                                                   |
| ----- | ----------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1     | **Screenshots + photo OCR scan** — ✅ **SHIPPED (iOS)** (PhotosPicker + Vision OCR → scratch file → existing validators) | Highest-value silo; screenshots are where users leak the most; differentiating feature no folder-scanner has                                                                                                                |
| 2     | **Clipboard check** (one-tap, user-initiated)                                                                           | Trivial — clipboard text → scratch file → scan; great "aha" demo                                                                                                                                                            |
| 3     | **Contacts + Calendar audit**                                                                                           | Clear consumer story ("find PII hiding in your contact notes"); the DATE_OF_BIRTH and PHYSICAL_ADDRESS validators it benefits from already ship (engine v2.1.1), so this is now gated only on the iOS/Android importer work |
| 4     | **Smart folder suggestions + scan-on-share**                                                                            | Already on the roadmap; rounds out the file story                                                                                                                                                                           |
| 5     | **Voice memo transcripts**                                                                                              | Niche but unique; after 1-4                                                                                                                                                                                                 |

All of the above preserve the core invariants: on-device only, masked by
default, temp artifacts deleted after scan, engine is the sole detector.

**Android parity note:** every §2 silo has an Android analog (MediaStore,
ContactsContract, CalendarContract, ClipboardManager, ML Kit OCR) — nothing
here is iOS-only, so the parity contract (SPEC §5) holds.
