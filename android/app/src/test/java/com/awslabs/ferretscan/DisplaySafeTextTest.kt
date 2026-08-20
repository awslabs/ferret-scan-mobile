// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Mirrors `ios/FerretScanTests/DisplaySafeTextTests.swift` so the two platforms cannot
 * drift on what "safe to display" means, plus the export-sink cases Android needs
 * specifically — `ReportBuilder.q()` is a second sink the decode boundary does not
 * cover.
 *
 * Real behavioural tests, not source reading: [displaySafe] is pure Kotlin with no
 * Android framework dependency, which is the reason it is a hand-written character set
 * rather than `android.icu`'s Default_Ignorable_Code_Point property (see
 * DisplaySafeText.kt for that trade).
 *
 * Every deceiving character is written as a `\u` ESCAPE, never as the literal
 * character. They are invisible by definition, so a literal one is unreviewable in a
 * diff, survives a careless copy-paste as something else, and can be silently
 * normalized away by an editor — which would leave a test that passes while asserting
 * nothing. The iOS suite spells them out for the same reason.
 */
class DisplaySafeTextTest {

    private companion object {
        const val RLO = "‮"    // RIGHT-TO-LEFT OVERRIDE — the Trojan Source primitive
        const val ZWSP = "​"   // ZERO WIDTH SPACE
        const val BOM = "﻿"    // ZERO WIDTH NO-BREAK SPACE / BOM
    }

    @Test
    fun stripsRightToLeftOverride() {
        // The headline case. These characters spell `invoice` + RLO + `gnp.exe`, and
        // the override renders the run after it right-to-left, so the row DISPLAYS
        // "invoiceexe.png" — an executable presenting itself as an image.
        val spoofed = "invoice${RLO}gnp.exe"
        assertEquals("invoicegnp.exe", spoofed.displaySafe)
        assertFalse(
            "the override itself must not survive",
            spoofed.displaySafe.contains('‮'),
        )
    }

    @Test
    fun stripsEveryBidiControlAndIsolate() {
        val controls = listOf(
            '‪', '‫', '‬', '‭', '‮',   // LRE RLE PDF LRO RLO
            '⁦', '⁧', '⁨', '⁩',             // LRI RLI FSI PDI
            '‎', '‏',                                 // LRM RLM
            '؜',                                           // ALM
        )
        controls.forEach { c ->
            assertEquals(
                "U+%04X must be removed".format(c.code),
                "safename",
                "safe${c}name".displaySafe,
            )
        }
    }

    @Test
    fun stripsZeroWidthAndInvisibleCharacters() {
        // The same class of problem without the reordering: two different strings that
        // render identically, so a value can disguise itself as a benign one. An
        // access-key-shaped string is the case that matters for this app.
        val invisibles = listOf(
            '​', '‌', '‍',   // ZWSP, ZWNJ, ZWJ
            '⁠', '﻿', '­',   // word joiner, BOM, soft hyphen
        )
        invisibles.forEach { c ->
            assertEquals(
                "U+%04X must be removed".format(c.code),
                "AKIAIOSFODNN7",
                "AKIA${c}IOSFODNN7".displaySafe,
            )
        }
    }

    @Test
    fun stripsVariationSelectorsIncludingAstralOnes() {
        assertEquals("abc", "a️bc".displaySafe)
        // U+E0101 is a surrogate pair (󠄁), so this also pins that the scan
        // walks CODE POINTS rather than UTF-16 chars — a char-wise loop would see two
        // unpaired halves and mangle the string.
        assertEquals("abc", "ab󠄁c".displaySafe)
    }

    @Test
    fun controlCharactersBecomeSpacesSoTokensStaySeparate() {
        // Deleting a newline glues the words into a token that was never in the file.
        assertEquals("standard cards", "standard\ncards".displaySafe)
        assertEquals("a b", "a\tb".displaySafe)
        // U+2028/2029 are LINE and PARAGRAPH SEPARATOR: not ISO controls, but they
        // break a line in exactly the ways that matter here.
        assertEquals("a b", "a b".displaySafe)
        assertEquals("a b", "a b".displaySafe)
    }

    @Test
    fun carriageReturnCannotForgeACsvRow() {
        val forged = "value\r\nInjected,Row,Here"
        val safe = forged.displaySafe
        assertFalse("no CR may survive", safe.contains('\r'))
        assertFalse("no LF may survive", safe.contains('\n'))
        assertEquals("value  Injected,Row,Here", safe)
    }

    @Test
    fun leavesOrdinaryTextUntouched() {
        listOf(
            "invoice.pdf",
            "Q3 payroll (final) v2.xlsx",
            "449-87-4100",
            "a file with  double  spaces.txt",
            "émigré—naïve.doc",
            "日本語.pdf",
        ).forEach { assertEquals(it, it.displaySafe) }
    }

    @Test
    fun leavesRightToLeftScriptItselfIntact() {
        // Neutralizing the CONTROLS must not touch legitimate RTL content — and this
        // is exactly why the implementation does not delete all of category Cf:
        // U+0600 ARABIC NUMBER SIGN is Cf but is real content in an Arabic name.
        val arabic = "ملف.pdf"
        assertEquals(arabic, arabic.displaySafe)
        val withNumberSign = "؀123.pdf"
        assertEquals(withNumberSign, withNumberSign.displaySafe)
    }

    @Test
    fun isIdempotent() {
        val once = "invoice${RLO}gnp${ZWSP}.exe".displaySafe
        assertEquals(once, once.displaySafe)
    }

    @Test
    fun handlesEmptyAndAllInvisibleInput() {
        assertEquals("", "".displaySafe)
        assertEquals("", "$RLO$ZWSP$BOM".displaySafe)
    }

    @Test
    fun displaySafeFileNameTakesTheLastComponentAndSanitizes() {
        assertEquals("invoicegnp.exe", "/tmp/scan/invoice${RLO}gnp.exe".displaySafeFileName)
        assertEquals("file.txt", "file.txt".displaySafeFileName)
        assertEquals("", "/tmp/dir/".displaySafeFileName)
    }

    @Test
    fun displaySafeFileNameIgnoresASpoofedDirectoryComponent() {
        // A directory carrying an override must not be able to reorder the file name
        // that follows it, because only the last component is taken.
        assertEquals("real.pdf", "/tmp/ev${RLO}il/real.pdf".displaySafeFileName)
    }

    // --- the export sink, which the decode boundary does not cover ---------------

    private fun flat(fileName: String, masked: String) = FlatFinding(
        finding = Finding(
            type = "SSN",
            validator = "ssn",
            confidence = Confidence.HIGH,
            confidenceScore = 90,
            line = 1,
            masked = masked,
            matchText = "",
            rationale = "",
            verdict = "",
        ),
        filePath = "/tmp/$fileName",
        fileName = fileName,
        fileExt = "exe",
    )

    @Test
    fun theCsvExportNeutralizesASpoofedName() {
        // A spreadsheet honours a bidi override in a cell exactly as Compose does, so
        // a name neutralized for the screen must also be neutralized on the way into
        // the file. Asserted through the public csv() so this covers the real path.
        val csv = ReportBuilder.csv(listOf(flat("invoice${RLO}gnp.exe", "449-**-****")))
        assertFalse("the override must not reach the CSV", csv.contains('‮'))
        assertTrue("the neutralized name must be present", csv.contains("invoicegnp.exe"))
    }

    @Test
    fun theCsvFormulaGuardSeesThroughAHiddenPrefix() {
        // Ordering matters inside q(): neutralizing FIRST means a leading `=` hidden
        // behind a zero-width character is still caught by the formula-injection
        // guard. A guard running on the raw string would see the ZWSP, not the `=`,
        // and wave the formula through.
        val csv = ReportBuilder.csv(listOf(flat("a.txt", "${ZWSP}=cmd|'/c calc'!A1")))
        assertTrue(
            "the formula must be quote-prefixed once the zero-width char is removed",
            csv.contains("\"'=cmd"),
        )
    }
}
