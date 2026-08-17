// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// U+202E RIGHT-TO-LEFT OVERRIDE, spelled out once so the JSON fixtures below stay
/// readable. Embedding it literally would make this file render misleadingly in the
/// very editors it is about.
private let RLO = "\u{202E}"

/// `String.displaySafe` neutralizes untrusted text — scanned file names, and the
/// values the engine pulls out of file CONTENTS — before any of it is rendered,
/// drawn into the PDF report, written to a CSV cell, or copied to the clipboard.
///
/// The attack (CWE-451, "Trojan Source"): a bidi override makes a name or a finding
/// value DISPLAY as something other than what it is, in the one app whose entire
/// product is telling the user what it found.
final class DisplaySafeTextTests: XCTestCase {

    // MARK: - Bidi reordering

    /// The headline case. These bytes spell `invoice` + RLO + `gnp.exe`, and RLO
    /// renders the run after it right-to-left — so the row DISPLAYS "invoiceexe.png"
    /// and an executable passes for an image. Stripping the override makes the name
    /// render as what it actually is.
    func testStripsRightToLeftOverride() {
        let spoofed = "invoice\(RLO)gnp.exe"
        XCTAssertEqual(spoofed.displaySafe, "invoicegnp.exe",
                       "RLO must be removed so the name renders in its true order")
        XCTAssertFalse(spoofed.displaySafe.unicodeScalars.contains { $0 == "\u{202E}" })
    }

    /// The full explicit-bidi set: embeddings, the override pair, the pop, the
    /// isolates and their pop, and the plain marks. Each can reorder or re-base the
    /// text around it, so a gap in any one of them leaves the spoof available.
    func testStripsEveryBidiControl() {
        let controls: [Unicode.Scalar] = [
            "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",  // LRE RLE PDF LRO RLO
            "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}",              // LRI RLI FSI PDI
            "\u{200E}", "\u{200F}", "\u{061C}",                          // LRM RLM ALM
        ]
        for c in controls {
            let hex = String(c.value, radix: 16, uppercase: true)
            XCTAssertEqual("safe\(String(c))name".displaySafe, "safename",
                           "U+\(hex) must be stripped")
        }
    }

    // MARK: - Invisible / zero-width characters

    /// No reordering, same deception: two different strings that render identically,
    /// so a value can pass itself off as an unrelated one.
    func testStripsZeroWidthAndInvisibleCharacters() {
        let invisible: [Unicode.Scalar] = [
            "\u{200B}", "\u{200C}", "\u{200D}",   // ZWSP, ZWNJ, ZWJ
            "\u{2060}", "\u{FEFF}", "\u{00AD}",   // word joiner, BOM, soft hyphen
            "\u{FE0F}",                            // variation selector-16
        ]
        for c in invisible {
            let hex = String(c.value, radix: 16, uppercase: true)
            XCTAssertEqual("AKIA\(String(c))IOSFODNN7".displaySafe, "AKIAIOSFODNN7",
                           "U+\(hex) must be stripped")
        }
    }

    // MARK: - Control characters become spaces, not nothing

    /// Deleting newlines glues adjacent lines into a run-on token — the bug
    /// `FindingVerifier.sanitize` was fixed for, where "…standard\ncards…" became
    /// "standardcards" and the model read a nonsense word out of it. A space keeps
    /// the boundary.
    func testControlCharactersBecomeSpacesSoTokensStaySeparate() {
        XCTAssertEqual("standard\ncards".displaySafe, "standard cards")
        XCTAssertEqual("a\tb".displaySafe, "a b")
        XCTAssertEqual("a\u{0000}b".displaySafe, "a b", "NUL must not delete the boundary")
        XCTAssertEqual("a\u{2028}b".displaySafe, "a b", "LINE SEPARATOR is a newline, not a control char")
        XCTAssertEqual("a\u{2029}b".displaySafe, "a b", "PARAGRAPH SEPARATOR likewise")
    }

    /// A CR/LF inside a value must not be able to forge an extra row in the CSV
    /// export. RFC 4180 quoting permits an embedded newline, so quoting alone does
    /// not stop a consumer that splits on line breaks.
    func testCarriageReturnCannotForgeACSVRow() {
        let safe = "value\r\nInjected,Row,Here".displaySafe
        XCTAssertFalse(safe.contains("\r"))
        XCTAssertFalse(safe.contains("\n"))
        XCTAssertEqual(safe, "value  Injected,Row,Here")
    }

    // MARK: - Must not damage legitimate text

    func testLeavesOrdinaryTextUntouched() {
        for ordinary in ["invoice.pdf", "Q3 Report (final).docx", "état-civil.txt",
                         "履歴書.pdf", "•••-••-••••", "jordan@example.com",
                         "receipt — copy 2.png", "a/b\\c:d"] {
            XCTAssertEqual(ordinary.displaySafe, ordinary, "\(ordinary) must pass through unchanged")
        }
    }

    /// Right-to-left SCRIPT is ordinary text and must keep rendering normally. Only
    /// the explicit bidi CONTROL characters are the problem — a filter that broke
    /// Arabic or Hebrew file names would be worse than the bug.
    func testLeavesRightToLeftScriptIntact() {
        for rtl in ["فاتورة.pdf", "חשבונית.pdf"] {
            XCTAssertEqual(rtl.displaySafe, rtl)
        }
    }

    func testIsIdempotent() {
        let spoofed = "invoice\(RLO)gnp.exe\u{200B}"
        XCTAssertEqual(spoofed.displaySafe.displaySafe, spoofed.displaySafe,
                       "applying it at more than one boundary must be harmless")
    }

    func testEmptyAndAllInvisibleInput() {
        XCTAssertEqual("".displaySafe, "")
        XCTAssertEqual("\(RLO)\u{200B}\u{FEFF}".displaySafe, "",
                       "a name made only of invisibles has no displayable content")
    }

    // MARK: - displaySafeFileName

    func testDisplaySafeFileNameTakesLastComponentAndSanitizes() {
        XCTAssertEqual("/private/docs/invoice\(RLO)gnp.exe".displaySafeFileName, "invoicegnp.exe")
        XCTAssertEqual("/private/docs/plain.txt".displaySafeFileName, "plain.txt")
        XCTAssertEqual("bare.txt".displaySafeFileName, "bare.txt")
    }

    /// A directory component can carry the override just as easily as the file
    /// component; taking the last component must not leave one behind.
    func testDisplaySafeFileNameIgnoresSpoofedDirectories() {
        XCTAssertEqual("/docs\(RLO)/report.pdf".displaySafeFileName, "report.pdf")
    }

    // MARK: - The decode boundary actually applies it

    /// A file name arriving from the Go scan boundary is sanitized on the way in, so
    /// every screen rendering `FileFindings.name` is covered by construction rather
    /// than by each view remembering to call something.
    func testScanDecodeSanitizesFileNameButNotPath() {
        let json = """
        {"results":[{"path":"/d/invoice\(RLO)gnp.exe","name":"invoice\(RLO)gnp.exe",
        "findingCount":0,"high":0,"medium":0,"low":0,"findings":[]}]}
        """
        guard let file = Scanner.decodeStrict(json)?.first else { return XCTFail("must decode") }
        XCTAssertEqual(file.name, "invoicegnp.exe", "name is display text and must be sanitized")
        XCTAssertEqual(file.path, "/d/invoice\(RLO)gnp.exe",
                       "path is a filesystem key and must stay byte-exact")
    }

    func testScanDecodeSanitizesFindingValues() {
        let json = """
        {"results":[{"path":"/d/a.txt","name":"a.txt","findingCount":1,"high":1,"medium":0,"low":0,
        "findings":[{"type":"AWS_ACCESS_KEY","validator":"secrets","confidence":"HIGH",
        "confidenceScore":95,"line":3,"masked":"AKIA\(RLO)••••","matchText":"AKIA\(RLO)IOSFODNN7",
        "rationale":"looks like\(RLO) a key","verdict":"likely_real",
        "contextBefore":"key =\(RLO) ","contextAfter":"\(RLO) # prod"}]}]}
        """
        guard let f = Scanner.decodeStrict(json)?.first?.findings.first else {
            return XCTFail("must decode")
        }
        XCTAssertEqual(f.masked, "AKIA••••")
        XCTAssertEqual(f.matchText, "AKIAIOSFODNN7")
        XCTAssertEqual(f.rationale, "looks like a key")
        XCTAssertEqual(f.contextBefore, "key = ", "context feeds the AI prompt and must be clean too")
        XCTAssertEqual(f.contextAfter, " # prod")
    }

    /// The decode boundary is where this HAS to happen. `Finding.id` embeds
    /// `masked`, so sanitizing in a view layer instead would have made a row's
    /// identity differ between the masked scan and the reveal re-scan — the historic
    /// "tap the eye twice" regression. Both passes run through this decode, so both
    /// sides of the comparison are sanitized and the id stays stable.
    func testFindingIdIsStableAcrossMaskedAndRevealedDecode() {
        func json(matchText: String) -> String {
            """
            {"results":[{"path":"/d/a.txt","name":"a.txt","findingCount":1,"high":1,"medium":0,
            "low":0,"findings":[{"type":"AWS_ACCESS_KEY","validator":"secrets","confidence":"HIGH",
            "confidenceScore":95,"line":3,"masked":"AKIA\(RLO)••••","matchText":"\(matchText)"}]}]}
            """
        }
        guard let masked = Scanner.decodeStrict(json(matchText: ""))?.first?.findings.first,
              let revealed = Scanner.decodeStrict(json(matchText: "AKIAIOSFODNN7EXAMPLE"))?
                  .first?.findings.first else {
            return XCTFail("both responses must decode")
        }
        XCTAssertEqual(masked.id, revealed.id, "row identity must survive a reveal")
        XCTAssertEqual(masked.masked, "AKIA••••", "the spoofing character must be gone from the mask")
        XCTAssertEqual(revealed.matchText, "AKIAIOSFODNN7EXAMPLE")
    }
}
