// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

/**
 * Neutralization of untrusted text before it is displayed, exported, or copied.
 * The Kotlin counterpart of `ios/FerretScan/Shared/DisplaySafeText.swift`.
 *
 * Two kinds of attacker-controlled text reach this app's UI, and neither is authored
 * by the person looking at it:
 *
 *  - file NAMES, which come from whoever wrote the file — the whole point of a
 *    scanner is pointing it at documents you received. [SafImporter] reads them from
 *    a DocumentsProvider its own comments call untrusted;
 *  - finding VALUES (`masked`, `matchText`, `rationale`, the engine's `error` and
 *    `incompleteReason`), which the engine extracts verbatim from file CONTENTS or
 *    builds by interpolating the scanned path.
 *
 * Unicode bidirectional overrides (U+202A–202E) and isolates (U+2066–2069) reorder
 * every character after them at render time. A file whose real name is
 * `invoice<U+202E>gnp.exe` therefore DISPLAYS as `invoiceexe.png`: the trailing run
 * renders right-to-left, so an executable presents itself as an image. That is the
 * Trojan-Source trick, CWE-451. Zero-width code points are the same class of problem
 * without the reordering — they let two different strings render identically, so a
 * value can disguise itself as a benign one.
 *
 * Compose `Text`, the PDF report's `Canvas.drawText`, and a CSV cell opened in a
 * spreadsheet all honour these characters. In a tool whose entire product is telling
 * someone what was found, a value that lies about itself defeats the product — so
 * neutralization happens at the boundary where the text enters the app ([Bridge]'s
 * decode, [SafImporter]) rather than at each of the ~10 render sites, which is the
 * version of this that rots the first time someone adds a view.
 *
 * ## Why a curated list and not "all Cf", and not ICU
 *
 * The Swift version uses `isDefaultIgnorableCodePoint`, a single Unicode property
 * with no list to maintain. The JVM has no equivalent on `java.lang.Character`.
 *
 * Two rejected alternatives:
 *
 *  - `Character.getType(cp) == FORMAT` (category Cf) is the obvious substitute and is
 *    WRONG: Cf is broader than default-ignorable. It includes U+0600 ARABIC NUMBER
 *    SIGN and the other Arabic prefix formatters, which are legitimate content in an
 *    Arabic file name — deleting them would corrupt names this app is supposed to
 *    display faithfully.
 *  - `android.icu.lang.UCharacter.hasBinaryProperty(cp, DEFAULT_IGNORABLE_CODE_POINT)`
 *    exists from API 24 and would be exact, but `android.icu` is a framework class:
 *    it is a non-functional stub under JVM unit tests, so the test this fix needs
 *    could not exercise the real predicate. Testability wins, because an untested
 *    sanitizer on a security path is worth less than an explicit one.
 *
 * So the set below is explicit, and scoped to the spoofing classes rather than
 * pretending to implement Default_Ignorable_Code_Point. Each range says what it is
 * for. Idempotent: applying it twice changes nothing.
 */

/**
 * Code points DELETED outright: invisible by definition, so removing them loses
 * nothing a reader can see, and all they can do is change how the characters around
 * them appear.
 */
private fun isDisplayDeceiving(cp: Int): Boolean = when (cp) {
    0x00AD -> true                        // SOFT HYPHEN
    0x061C -> true                        // ARABIC LETTER MARK (bidi)
    0x180E -> true                        // MONGOLIAN VOWEL SEPARATOR
    0xFEFF -> true                        // ZERO WIDTH NO-BREAK SPACE / BOM
    else -> when (cp) {
        // ZWSP, ZWNJ, ZWJ, then LEFT-TO-RIGHT and RIGHT-TO-LEFT MARK.
        in 0x200B..0x200F -> true
        // LRE, RLE, PDF, LRO, RLO — the embedding/override controls. The Trojan
        // Source primitive.
        in 0x202A..0x202E -> true
        // WORD JOINER and the invisible math operators.
        in 0x2060..0x2064 -> true
        // LRI, RLI, FSI, PDI — the isolate controls, the modern spelling of the
        // same attack.
        in 0x2066..0x2069 -> true
        // VARIATION SELECTOR-1..16 and the supplement. Default-ignorable, and a
        // pair of strings differing only by one renders identically.
        in 0xFE00..0xFE0F -> true
        in 0xE0100..0xE01EF -> true
        else -> false
    }
}

/**
 * This string with display-deceiving characters neutralized: safe to render, draw
 * into a PDF, write into a CSV cell, or put on the clipboard.
 *
 * Control characters and newlines are REPLACED WITH A SPACE, not deleted. Deleting
 * them glues adjacent lines into run-on tokens — `"…standard\ncards…"` becomes
 * `"standardcards"` — and a space keeps the word boundary. It also stops a value
 * containing CR/LF from forging an extra row in the CSV export, which quoting alone
 * does not prevent for every consumer.
 *
 * The accepted cost of deleting the invisibles: emoji sequences that depend on a
 * zero-width joiner or a variation selector degrade to their components (a family
 * emoji renders as separate people, ❤️ as ❤). Cosmetic, in a file name, and the
 * right trade against leaving a documented spoofing primitive in place.
 */
val String.displaySafe: String
    get() {
        if (isEmpty()) return this
        val out = StringBuilder(length)
        var i = 0
        while (i < length) {
            val cp = codePointAt(i)
            when {
                isDisplayDeceiving(cp) -> Unit                       // drop
                // U+2028/2029 are LINE and PARAGRAPH SEPARATOR: not ISO controls,
                // but they break a line in exactly the ways that matter here.
                Character.isISOControl(cp) || cp == 0x2028 || cp == 0x2029 ->
                    out.append(' ')
                else -> out.appendCodePoint(cp)
            }
            i += Character.charCount(cp)
        }
        return out.toString()
    }

/**
 * The last path component of this file path, neutralized for display.
 *
 * Several screens derive a display name from a raw path when no decoded
 * [FileFindings]/[FoundDocument] is available. Those are exactly the points where an
 * untrusted name would otherwise slip past the decode-boundary sanitizing, so they
 * go through here instead of a bare `substringAfterLast('/')`.
 *
 * The PATH ITSELF is deliberately never neutralized: it is a functional identifier —
 * a map key in `visibleFindingsByPath`, and the argument to opening the file — so
 * altering it would break lookups and file access rather than protect anything. Only
 * the name derived from it for display is sanitized.
 */
val String.displaySafeFileName: String
    get() = substringAfterLast('/').displaySafe
