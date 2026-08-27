// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// The per-file coverage disclosure (engine v2.4.0 `scan.NotExamined`).
///
/// The point of adopting it is not extra detail for its own sake — it is that ONE of the
/// six causes contradicts the caveat we previously showed everyone. With only the old
/// `incomplete` bool, a file whose metadata was scanned (and which may have produced the
/// findings on screen) got the same "nothing completed" banner as a file that could not be
/// opened at all. These pin that distinction, and pin that engine strings never reach the
/// user raw.
final class CoverageDisclosureTests: XCTestCase {

    private func file(notExamined: [NotExaminedInfo], reason: String = "") -> FileFindings {
        FileFindings(path: "/f/x.docx", name: "x.docx", findingCount: 0,
                     high: 0, medium: 0, low: 0,
                     incomplete: true, incompleteReason: reason,
                     notExamined: notExamined, error: "", findings: [])
    }

    // MARK: - The case the whole adoption is for

    /// "no body text (metadata still scanned)" must NOT claim nothing was checked. The
    /// engine states the metadata WAS scanned and may already have produced findings, so
    /// the generic caveat would contradict findings shown on the same screen.
    func testMetadataStillScannedDoesNotClaimNothingWasChecked() throws {
        let f = file(notExamined: [NotExaminedInfo(cause: "no body text (metadata still scanned)",
                                                   detail: "no document body part was found")])
        XCTAssertEqual(f.coverageHeadline, "Only this file's details were checked — not its contents.")
        let explanation = try XCTUnwrap(f.coverageExplanation)
        XCTAssertTrue(explanation.contains("file details were checked"),
                      "must say the details WERE checked, got: \(explanation)")
        XCTAssertFalse(f.coverageHeadline.contains("did not fully complete"),
                       "the generic caveat contradicts the findings this file may have produced")
    }

    /// Every other cause keeps the honest generic headline.
    func testOtherCausesKeepTheGenericHeadline() {
        for cause in ["cannot read", "cannot parse", "coverage cut short",
                      "symlink not followed", "file too large to scan"] {
            let f = file(notExamined: [NotExaminedInfo(cause: cause, detail: "d")])
            XCTAssertEqual(f.coverageHeadline, "Scan did not fully complete — results may be partial.",
                           "cause \(cause.debugDescription) should keep the generic headline")
        }
    }

    // MARK: - Each documented cause gets real wording

    /// A blank or engine-flavoured sentence is the failure mode here: the row renders, so
    /// an unmapped cause would show an empty caption or leak internals.
    func testEveryDocumentedCauseMapsToAUsableSentence() {
        for cause in ["cannot read", "cannot parse", "no body text (metadata still scanned)",
                      "coverage cut short", "symlink not followed", "file too large to scan"] {
            let sentence = NotExaminedInfo(cause: cause, detail: "d").sentence
            XCTAssertFalse(sentence.isEmpty, "\(cause) produced no sentence")
            XCTAssertTrue(sentence.hasSuffix("."), "\(cause) should read as a sentence")
            XCTAssertFalse(sentence.contains(cause),
                           "\(cause) leaked the raw cause string into user-facing copy")
        }
    }

    /// A future engine cause, or an empty one (which the engine documents as "unknown"),
    /// must degrade to something honest rather than blank.
    func testUnknownCauseStillSaysSomethingTrue() {
        for cause in ["", "some-cause-added-in-2.5.0"] {
            let sentence = NotExaminedInfo(cause: cause, detail: "d").sentence
            XCTAssertEqual(sentence, "This file was not fully examined.")
        }
    }

    // MARK: - The engine's internals must not reach the user

    /// Measured real output for the deflated-.docx fixture is
    /// "Text Extractor: no text extracted from .docx: …". "Text Extractor" is our
    /// internals; the mapped sentence must not carry it.
    func testTheRawDetailIsNeverTheUserFacingText() {
        let info = NotExaminedInfo(
            cause: "cannot parse",
            detail: "Text Extractor: no text extracted from .docx: no document body part was found")
        XCTAssertFalse(info.sentence.contains("Text Extractor"),
                       "internal component names must not be shown to users")
        XCTAssertFalse(info.sentence.contains(".docx:"),
                       "the engine's raw phrasing must not be shown to users")
    }

    // MARK: - Fallback for engines/scans that state no cause

    /// The engine does not promise a cause for every partial scan, so the old whole-run
    /// prose line is still the fallback rather than showing nothing.
    func testFallsBackToTheProseReasonWhenNoCauseWasStated() {
        let f = file(notExamined: [], reason: "no document text extracted from 2 of 3 files")
        XCTAssertEqual(f.coverageExplanation, "no document text extracted from 2 of 3 files")
    }

    /// Neither available → nil, so the view renders no caption instead of an empty one.
    func testNoExplanationAtAllIsNilNotEmpty() {
        XCTAssertNil(file(notExamined: [], reason: "").coverageExplanation)
    }

    // MARK: - The link my other tests skipped

    /// `relabelled()` must carry the coverage fields through.
    ///
    /// THE bug these tests missed: the scan and reveal paths re-labelled each result by
    /// rebuilding it field-by-field, and both omitted `incompleteReason` and
    /// `notExamined`. Everything either side was correct — the facade forwarded them, the
    /// decode read them, the view rendered them when present — so every test passed while
    /// the feature was dead in the app, because nothing covered the copy in between.
    func testRelabellingCarriesTheCoverageFieldsThrough() throws {
        let original = FileFindings(
            path: "/scratch/tmp-copy.docx", name: "tmp-copy.docx", findingCount: 0,
            high: 0, medium: 0, low: 0, incomplete: true,
            incompleteReason: "cannot parse: /x.docx: no document body part",
            notExamined: [NotExaminedInfo(cause: "cannot parse", detail: "no body part")],
            error: "", findings: [])

        let relabelled = original.relabelled(path: "/real/payroll.docx", name: "payroll.docx")

        XCTAssertEqual(relabelled.path, "/real/payroll.docx", "the new identity must apply")
        XCTAssertEqual(relabelled.name, "payroll.docx")
        XCTAssertEqual(relabelled.notExamined.count, 1,
                       "notExamined was dropped — the file detail loses its cause")
        XCTAssertEqual(relabelled.notExamined.first?.cause, "cannot parse")
        XCTAssertEqual(relabelled.incompleteReason, original.incompleteReason,
                       "incompleteReason was dropped — the fallback caveat is lost too")
        XCTAssertTrue(relabelled.incomplete)
        XCTAssertNotNil(relabelled.coverageExplanation,
                        "after relabelling the file must still be able to explain itself")
    }

    /// The sensitivity filter is the other copy on that path, and must not strip them
    /// either — a user reporting only high-risk findings would otherwise lose the caveat.
    func testSensitivityFilterKeepsTheCoverageFields() {
        let f = FileFindings(path: "/x.docx", name: "x.docx", findingCount: 0,
                             high: 0, medium: 0, low: 0, incomplete: true,
                             incompleteReason: "cut short",
                             notExamined: [NotExaminedInfo(cause: "coverage cut short", detail: "d")],
                             error: "", findings: [])
        let filtered = f.filtering(sensitivity: .highOnly)
        XCTAssertEqual(filtered.notExamined.count, 1, "the filter dropped notExamined")
        XCTAssertEqual(filtered.incompleteReason, "cut short")
    }
}
