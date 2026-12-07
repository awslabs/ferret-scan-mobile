// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// "Clean" must mean the same thing on every surface, and it must never mean
/// "findingCount == 0".
///
/// A failed extraction returns `findingCount: 0` with an **empty** error, so nothing
/// but `incomplete` separates it from a genuinely clean file. The measured fixture is
/// a deflated `.docx` with no `word/document.xml`: it demonstrably contains an SSN and
/// comes back `findingCount: 0, error: "", incomplete: true`
/// (`mobile-shared/incomplete_reason_test.go` pins that at the facade).
///
/// Nine surfaces open-coded `findingCount == 0` and only the file-detail screen
/// checked all three conditions, so these tests assert the shared predicate AND the
/// surfaces that consume it — a predicate nobody uses fixes nothing.
@MainActor
final class CleanDefinitionTests: XCTestCase {

    // MARK: - Fixtures

    private func file(_ name: String, findings: Int = 0, high: Int = 0,
                      incomplete: Bool = false, error: String = "") -> FileFindings {
        FileFindings(path: "/f/\(name)", name: name, incomplete: incomplete, error: error,
                     findings: (0..<findings).map {
                         Finding(type: "SSN", validator: "ssn",
                                 confidence: high > 0 ? .high : .low,
                                 confidenceScore: 50, line: 1, masked: "•••-••-••••",
                                 matchText: "", rationale: "", verdict: "match", ordinal: $0)
                     })
    }

    private func doc(_ name: String) -> FoundDocument {
        FoundDocument(path: "/f/\(name)", name: name, ext: ".docx", size: 1, sizeHuman: "1 B")
    }

    // MARK: - The predicate itself

    func testVerifiedCleanRequiresAllThreeConditions() {
        XCTAssertTrue(file("ok").isVerifiedClean, "no findings, no error, fully read → clean")

        XCTAssertFalse(file("partial", incomplete: true).isVerifiedClean,
                       "a file the engine did not finish reading is NOT clean — this is the "
                       + "case with an empty error, where nothing else in the payload says so")
        XCTAssertFalse(file("broken", error: "could not parse").isVerifiedClean,
                       "a file that errored is NOT clean")
        XCTAssertFalse(file("hits", findings: 1).isVerifiedClean,
                       "a file with findings is obviously not clean")
    }

    func testNotFullyExaminedCoversErrorAndIncompleteIncludingWithFindings() {
        XCTAssertTrue(file("partial", incomplete: true).notFullyExamined)
        XCTAssertTrue(file("broken", error: "x").notFullyExamined)
        XCTAssertFalse(file("ok").notFullyExamined)
        // A partial scan can still surface real matches; the caveat applies to both.
        XCTAssertTrue(file("both", findings: 2, incomplete: true).notFullyExamined)
    }

    // MARK: - The surfaces

    /// The results list is the surface users scan for reassurance, so a green seal
    /// there is the product's core claim.
    func testResultsListDoesNotBucketAnUnreadFileAsClean() {
        let f = file("payroll.docx", incomplete: true)
        let sections = DocumentOrganizer.organize(
            [doc("payroll.docx")], findings: [f.path: f],
            group: .findings, sort: .name, search: "")
        let titles = sections.map(\.title)
        XCTAssertTrue(titles.contains { $0.hasPrefix("Not fully examined") },
                      "expected a Not-fully-examined section; got \(titles)")
        XCTAssertFalse(titles.contains { $0.hasPrefix("Clean") },
                       "an unread file must not appear under Clean; got \(titles)")
    }

    func testResultsListStillBucketsAGenuinelyCleanFileAsClean() {
        let f = file("notes.txt")
        let titles = DocumentOrganizer.organize(
            [doc("notes.txt")], findings: [f.path: f],
            group: .findings, sort: .name, search: "").map(\.title)
        XCTAssertTrue(titles.contains { $0.hasPrefix("Clean") },
                      "the clean case must not regress; got \(titles)")
    }

    /// Filtering to "Clean only" is an explicit request for the files that are fine.
    func testCleanOnlyFilterExcludesUnreadFiles() {
        let clean = file("ok.txt")
        let unread = file("payroll.docx", incomplete: true)
        let rows = ResultsFilterer.fileRows(
            documents: [doc("ok.txt"), doc("payroll.docx")],
            findingsByPath: [clean.path: clean, unread.path: unread],
            health: .cleanOnly, search: "")
        XCTAssertEqual(rows.map(\.doc.name), ["ok.txt"],
                       "Clean only must not include a file the engine could not read")
    }

    // MARK: - The dashboard counts

    func testCountsSeparateCleanFromNotExamined() {
        let vm = ScanViewModel()
        let clean = file("a.txt"), unread = file("b.docx", incomplete: true)
        let broken = file("c.pdf", error: "boom"), hits = file("d.txt", findings: 1)
        vm.documents = [doc("a.txt"), doc("b.docx"), doc("c.pdf"), doc("d.txt")]
        vm.findingsByPath = [clean.path: clean, unread.path: unread,
                             broken.path: broken, hits.path: hits]

        XCTAssertEqual(vm.filesVerifiedClean, 1, "only a.txt is clean")
        XCTAssertEqual(vm.filesNotFullyExamined, 2, "b.docx and c.pdf")
        XCTAssertEqual(vm.filesNotExaminedWithoutFindings, 2)
        XCTAssertEqual(vm.filesWithHits, 1)
        // The old math: 4 documents - 1 with hits = 3 "clean". Two of those three
        // were files the engine never read.
        XCTAssertNotEqual(vm.documents.count - vm.filesWithHits, vm.filesVerifiedClean,
                          "this asserts the OLD subtraction disagrees — if it ever matches, "
                          + "the fixture stopped covering the case")
    }

    /// A file that produced no result at all is in `documents` but not in
    /// `findingsByPath`. The subtraction swept it into green.
    func testFileWithNoResultIsNotCountedClean() {
        let vm = ScanViewModel()
        let clean = file("a.txt")
        vm.documents = [doc("a.txt"), doc("unreadable.bin")]
        vm.findingsByPath = [clean.path: clean]
        XCTAssertEqual(vm.filesVerifiedClean, 1)
        XCTAssertEqual(vm.filesWithNoResult, 1, "the file with no result must be visible as such")
    }

    /// The dashboard's stacked bar divides its width by `documents.count + skipped`.
    /// If the tiers do not sum to exactly that, the bar silently overflows or
    /// under-fills — which is how a display bug hides a counting bug.
    func testDashboardTiersSumToTheBarTotal() {
        let vm = ScanViewModel()
        let files = [file("a.txt"), file("b.docx", incomplete: true),
                     file("c.pdf", error: "boom"), file("d.txt", findings: 1, high: 1),
                     file("e.txt", findings: 1), file("f.txt", findings: 2, incomplete: true)]
        vm.documents = files.map { doc($0.name) } + [doc("noresult.bin")]
        vm.findingsByPath = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
        vm.skipped = 3

        let tiers = vm.filesWithHigh
            + vm.filesWithFindingsNoHigh
            + vm.filesNotExaminedWithoutFindings
            + vm.filesVerifiedClean
            + (vm.skipped + vm.filesWithNoResult)
        XCTAssertEqual(tiers, vm.documents.count + vm.skipped,
                       "the bar's tiers must partition the total exactly — "
                       + "high=\(vm.filesWithHigh) other=\(vm.filesWithFindingsNoHigh) "
                       + "notExamined=\(vm.filesNotExaminedWithoutFindings) "
                       + "clean=\(vm.filesVerifiedClean) "
                       + "unscanned=\(vm.skipped + vm.filesWithNoResult)")
    }

    /// f.txt has findings AND is incomplete. It must be counted once, in the findings
    /// tier — double-counting it is what overflows the bar.
    func testAFileWithBothFindingsAndPartialCoverageIsCountedOnce() {
        let vm = ScanViewModel()
        let both = file("f.txt", findings: 2, incomplete: true)
        vm.documents = [doc("f.txt")]
        vm.findingsByPath = [both.path: both]
        XCTAssertEqual(vm.filesWithHits, 1)
        XCTAssertEqual(vm.filesNotExaminedWithoutFindings, 0, "already counted in the findings tier")
        XCTAssertEqual(vm.filesVerifiedClean, 0)
        XCTAssertEqual(vm.filesNotFullyExamined, 1, "but messaging still knows it was partial")
    }
}

// MARK: - Friendly type names (acronyms, and the map's coverage)

extension CleanDefinitionTests {

    /// "Aws Access Key" reached the dashboard: `.capitalized` lowercases an acronym's tail,
    /// and the map had no AWS entries at all. Both halves are fixed, and the FALLBACK
    /// matters more — the engine gains types faster than the map is updated.
    func testAcronymsSurviveTheUnmappedFallback() {
        XCTAssertEqual(FindingTypeNames.title("AWS_ACCESS_KEY"), "AWS Access Key")
        XCTAssertEqual(FindingTypeNames.title("AWS_SECRET_ACCESS_KEY"), "AWS Secret Key")
        XCTAssertEqual(FindingTypeNames.title("AWS_ARN"), "AWS Resource (ARN)")
        // An UNMAPPED acronym type must still render correctly — this is the regression
        // guard for the next detector the engine adds.
        XCTAssertEqual(FindingTypeNames.title("AWS_SESSION_TOKEN"), "AWS Session Token")
        XCTAssertEqual(FindingTypeNames.title("SSH_HOST_KEY"), "SSH Host Key")
        XCTAssertEqual(FindingTypeNames.title("GPS_ALTITUDE"), "GPS Altitude")
        XCTAssertFalse(FindingTypeNames.title("AWS_SESSION_TOKEN").contains("Aws"),
                       "the capitalized-acronym bug is back")
    }

    /// Ordinary words must still be title-cased, not shouted.
    func testNonAcronymTypesAreStillTitleCased() {
        XCTAssertEqual(FindingTypeNames.title("PERSON_NAME"), "Person Name")
        XCTAssertEqual(FindingTypeNames.title("SOME_NEW_THING"), "Some New Thing")
    }

    /// The card brands the CREDIT_CARD validator emits were all unmapped, so the dashboard
    /// showed a bare "Visa" row with no indication it was a card number.
    func testCardBrandsAreNamed() {
        XCTAssertEqual(FindingTypeNames.title("VISA"), "Visa Card")
        XCTAssertEqual(FindingTypeNames.title("MASTERCARD"), "Mastercard")
        XCTAssertEqual(FindingTypeNames.title("AMERICAN_EXPRESS"), "American Express")
        XCTAssertEqual(FindingTypeNames.title("JCB"), "JCB Card")
    }
}

// MARK: - One displayed definition of "how many files"

@MainActor
final class FileCountConsistencyTests: XCTestCase {

    /// The dashboard tile, the search prompt and the results header must agree. They read
    /// `documents.count`; the header's fallback read `totalFiles`, which is the engine's
    /// found count and INCLUDES skipped files — so one scan could report two numbers.
    func testHeaderCountMatchesTheDashboardTileCount() {
        let vm = ScanViewModel()
        vm.documents = (1...7).map {
            FoundDocument(path: "/tmp/f/\($0).txt", name: "\($0).txt", ext: ".txt",
                          size: 1, sizeHuman: "1 B")
        }
        vm.totalFiles = 10          // engine found 10, listed 7, skipped 3
        vm.skipped = 3
        XCTAssertTrue(vm.resultsSourceDetail.contains("7 files"),
                      "header must report the same 7 files the dashboard tile shows, got "
                      + "“\(vm.resultsSourceDetail)”")
    }

    /// The FALLBACK branch specifically.
    ///
    /// The test above cannot reach it: with documents loaded, the per-source parts are
    /// non-empty so the fallback never runs — it passed whether the fallback read
    /// `documents.count` or `totalFiles`, which a mutation run exposed. The divergence is
    /// only observable when nothing is listed but the engine still found files.
    func testEmptyResultsReportZeroRatherThanTheEnginesFoundCount() {
        let vm = ScanViewModel()
        vm.documents = []
        vm.totalFiles = 10          // found, but every one skipped/unlisted
        vm.skipped = 10
        XCTAssertTrue(vm.resultsSourceDetail.contains("0 file"),
                      "with nothing listed the header must say 0, got “\(vm.resultsSourceDetail)”")
        XCTAssertFalse(vm.resultsSourceDetail.contains("10"),
                       "the engine's found count must not appear as the displayed file total "
                       + "— the dashboard tile shows 0, got “\(vm.resultsSourceDetail)”")
    }
}

// MARK: - Recent-scan identity across reinstalls

final class ScanLocationKeyTests: XCTestCase {

    /// The container UUID changes on reinstall, so the same folder was recorded under two
    /// identities — nothing was "known", and every pre-existing finding was reported as
    /// newly discovered.
    func testSameFolderAcrossReinstallsSharesOneKey() {
        let before = "/private/var/mobile/Containers/Data/Application/"
            + "11111111-2222-3333-4444-555555555555/Documents/Notes"
        let after = "/private/var/mobile/Containers/Data/Application/"
            + "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE/Documents/Notes"
        XCTAssertEqual(InsightsStore.locationKey(forPath: before),
                       InsightsStore.locationKey(forPath: after),
                       "a reinstall must not make a known folder look brand new")
    }

    /// And DIFFERENT folders must stay different. Collapsing them would suppress a
    /// new-finding alert, which is worse than the bug being fixed.
    func testDifferentFoldersKeepDistinctKeys() {
        let a = "/private/var/mobile/Containers/Data/Application/"
            + "11111111-2222-3333-4444-555555555555/Documents/Notes"
        let b = "/private/var/mobile/Containers/Data/Application/"
            + "11111111-2222-3333-4444-555555555555/Documents/Taxes"
        XCTAssertNotEqual(InsightsStore.locationKey(forPath: a),
                          InsightsStore.locationKey(forPath: b),
                          "two folders must not share a key — that hides new findings")
    }

    /// Photo scans keep their own stable identity.
    func testPhotoScansGroupUnderPhotos() {
        XCTAssertEqual(InsightsStore.locationKey(forPath: "photos://scan"), "Photos")
    }

    /// Two DIFFERENT folders that merely contain UUID-shaped segments must NOT collapse.
    /// Sharing a key makes one folder's findings count as already-known for the other, which
    /// suppresses a new-finding alert — the one direction of error that must not happen.
    func testUnrelatedUUIDPathsDoNotCollapse() {
        let a = "/private/var/mobile/Library/Mobile Documents/"
            + "11111111-2222-3333-4444-555555555555/Notes"
        let b = "/private/var/mobile/Library/Mobile Documents/"
            + "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE/Notes"
        XCTAssertNotEqual(InsightsStore.locationKey(forPath: a),
                          InsightsStore.locationKey(forPath: b),
                          "a UUID outside an app-container prefix must not be normalised — "
                          + "collapsing these would hide new findings in one of them")
    }

    /// A path with no container UUID (e.g. iCloud Drive) must pass through untouched.
    func testStablePathsAreUnchanged() {
        let icloud = "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Bills"
        XCTAssertEqual(InsightsStore.locationKey(forPath: icloud), icloud)
    }
}

// MARK: - Sensitivity: the default, the filter, and the migration

@MainActor
final class FindingSensitivityTests: XCTestCase {

    private func file(high: Int, medium: Int, low: Int) -> FileFindings {
        func f(_ c: Confidence, _ i: Int) -> Finding {
            Finding(type: "EMAIL", validator: "email", confidence: c,
                    confidenceScore: c == .high ? 95 : c == .medium ? 60 : 20,
                    line: i, masked: "•••", matchText: "", rationale: "",
                    verdict: "match", ordinal: i)
        }
        var all: [Finding] = []
        for i in 0..<high { all.append(f(.high, i)) }
        for i in 0..<medium { all.append(f(.medium, 100 + i)) }
        for i in 0..<low { all.append(f(.low, 200 + i)) }
        return FileFindings(path: "/tmp/a.txt", name: "a.txt", incomplete: false, error: "", findings: all)
    }

    func testHighOnlyKeepsOnlyHigh() {
        let out = FindingPolicy(sensitivity: .highOnly).apply(to: file(high: 2, medium: 3, low: 4))
        XCTAssertEqual(out.findings.count, 2)
        XCTAssertEqual(out.high, 2)
        XCTAssertEqual(out.medium, 0)
        XCTAssertEqual(out.low, 0)
    }

    func testBalancedDropsOnlyLow() {
        let out = FindingPolicy(sensitivity: .balanced).apply(to: file(high: 2, medium: 3, low: 4))
        XCTAssertEqual(out.findings.count, 5)
        XCTAssertEqual(out.medium, 3)
        XCTAssertEqual(out.low, 0)
    }

    /// `.everything` must actually REPORT the low band. The old filter hardcoded `low: 0`
    /// because it could only ever be called to drop lows — so a level that keeps them
    /// would have counted zero.
    func testEverythingKeepsAndCountsLow() {
        let out = FindingPolicy(sensitivity: .everything).apply(to: file(high: 2, medium: 3, low: 4))
        XCTAssertEqual(out.findings.count, 9)
        XCTAssertEqual(out.low, 4, "low findings kept but counted as zero")
    }

    // MARK: Migration

    private func settings(_ seed: (UserDefaults) -> Void) -> ScanSettings {
        let suite = "sensitivity-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        seed(d)
        return ScanSettings(defaults: d)
    }

    /// A FRESH install gets the quiet default — the whole point of the change.
    func testFreshInstallDefaultsToHighOnly() {
        XCTAssertEqual(settings { _ in }.sensitivity, .highOnly)
    }

    /// An EXISTING user must keep seeing what they saw. Silently dropping the medium band
    /// from someone's scans would hide findings already shown to them, which is the one
    /// thing a scanner must not do quietly.
    func testExistingUserWithLowsShownKeepsSeeingEverything() {
        let s = settings { $0.set(false, forKey: ScanSettings.Keys.hideLow) }
        XCTAssertEqual(s.sensitivity, .everything,
                       "a user who had low-confidence findings VISIBLE must not silently "
                       + "lose the medium band too")
    }

    func testExistingUserWithLowsHiddenMigratesToBalanced() {
        let s = settings { $0.set(true, forKey: ScanSettings.Keys.hideLow) }
        XCTAssertEqual(s.sensitivity, .balanced)
    }

    /// An explicitly stored level always wins over the legacy toggle.
    func testStoredLevelWinsOverLegacyToggle() {
        let s = settings {
            $0.set(true, forKey: ScanSettings.Keys.hideLow)
            $0.set(FindingSensitivity.everything.rawValue, forKey: ScanSettings.Keys.sensitivity)
        }
        XCTAssertEqual(s.sensitivity, .everything)
    }

    /// Someone who scanned before the levels existed and never opened Settings has no
    /// stored level and no old toggle, only the date of a scan. They keep Everything.
    func testSomeoneWhoScannedBeforeTheLevelsKeepsEverything() {
        let s = settings { $0.set(Date(), forKey: ScanSettings.Keys.lastScanDate) }
        XCTAssertEqual(s.sensitivity, .everything)
    }

    /// The level a fresh install starts with is still its level after a scan.
    ///
    /// It used to be worked out again on every launch and stored only when the Report
    /// picker was used. A fresh install has the date of a scan from its first finished
    /// scan on, which is the mark of someone who was here before the levels existed, so
    /// the next launch moved it from High risk only to Everything by itself.
    func testAFreshInstallKeepsItsLevelAfterItsFirstScan() throws {
        let defaults = try XCTUnwrap(
            UserDefaults(suiteName: "sensitivity-test-\(UUID().uuidString)"))
        let firstLaunch = ScanSettings(defaults: defaults)
        XCTAssertEqual(firstLaunch.sensitivity, .highOnly)

        // What a finished scan does (ScanCompletion).
        firstLaunch.lastScanDate = Date()

        let nextLaunch = ScanSettings(defaults: defaults)
        XCTAssertEqual(nextLaunch.sensitivity, .highOnly,
                       "the Report level changed by itself after the first scan")
    }

    /// Whatever the first launch works out is stored then, so a later launch reads it
    /// instead of working it out again from marks that change.
    func testTheLevelIsStoredTheFirstTimeItIsWorkedOut() throws {
        func storedLevel(after seed: (UserDefaults) -> Void) throws -> String? {
            let defaults = try XCTUnwrap(
                UserDefaults(suiteName: "sensitivity-test-\(UUID().uuidString)"))
            seed(defaults)
            _ = ScanSettings(defaults: defaults)
            return defaults.string(forKey: ScanSettings.Keys.sensitivity)
        }
        XCTAssertEqual(try storedLevel(after: { _ in }),
                       FindingSensitivity.highOnly.rawValue)
        XCTAssertEqual(try storedLevel(after: { $0.set(true, forKey: ScanSettings.Keys.hideLow) }),
                       FindingSensitivity.balanced.rawValue)
        XCTAssertEqual(try storedLevel(after: { $0.set(false, forKey: ScanSettings.Keys.hideLow) }),
                       FindingSensitivity.everything.rawValue)
        XCTAssertEqual(try storedLevel(after: { $0.set(Date(), forKey: ScanSettings.Keys.lastScanDate) }),
                       FindingSensitivity.everything.rawValue)
    }

    /// The exported report must name what it withheld.
    func testCaveatNamesTheWithheldBands() {
        let high = settings { $0.set(FindingSensitivity.highOnly.rawValue,
                                     forKey: ScanSettings.Keys.sensitivity) }
        XCTAssertEqual(high.coverageCaveat, "high-risk findings only",
                       "a report withholding the medium band must say so")
        let all = settings { $0.set(FindingSensitivity.everything.rawValue,
                                    forKey: ScanSettings.Keys.sensitivity) }
        XCTAssertNil(all.coverageCaveat, "nothing withheld, so no caveat")
    }
}

// MARK: - A clean result must not overclaim

final class CleanClaimHonestyTests: XCTestCase {

    /// THE claim. "No sensitive data found" asserts something a narrowed scan never
    /// checked. With high-risk-only as the new default, a folder full of medium-confidence
    /// PII reported exactly that — the app said there was nothing there because it had
    /// declined to look. Caught by a UI test whose seeded fixtures are medium confidence.
    func testOnlyAFullScanMayClaimNoSensitiveData() {
        XCTAssertEqual(FindingSensitivity.everything.cleanHeadline, "No sensitive data found")
        XCTAssertNotEqual(FindingSensitivity.highOnly.cleanHeadline, "No sensitive data found",
                          "a high-risk-only scan must not claim it found no sensitive data")
        XCTAssertNotEqual(FindingSensitivity.balanced.cleanHeadline, "No sensitive data found",
                          "a scan that skipped the low band must not claim it found nothing")
    }

    /// The narrowed levels must name what they skipped, and the full level must not invent
    /// a caveat it does not need.
    func testNarrowedLevelsDiscloseWhatTheySkipped() {
        XCTAssertNil(FindingSensitivity.everything.cleanCaveat)
        guard let high = FindingSensitivity.highOnly.cleanCaveat else {
            return XCTFail("high-risk-only must disclose the bands it skipped")
        }
        XCTAssertTrue(high.localizedCaseInsensitiveContains("medium")
                      && high.localizedCaseInsensitiveContains("low"),
                      "must name BOTH withheld bands, got “\(high)”")
        guard let balanced = FindingSensitivity.balanced.cleanCaveat else {
            return XCTFail("balanced must disclose the low band")
        }
        XCTAssertTrue(balanced.localizedCaseInsensitiveContains("low"), "got “\(balanced)”")
        XCTAssertFalse(balanced.localizedCaseInsensitiveContains("medium"),
                       "balanced INCLUDES medium — it must not claim to have skipped it")
    }

    // REMOVED: testReportDefaultsToTheUnnarrowedLevel.
    //
    // It asserted that ReportGenerator's level defaulted to `.everything` and called that
    // "the safe wording". It was exactly backwards — `.everything` is the ONE level whose
    // headline is the unqualified "No sensitive data found" and whose caveat is nil — so the
    // test pinned the hazard in place instead of guarding against it. It also passed while
    // the macOS export never stamped the level at all, which is the bug it claimed to
    // prevent.
    //
    // Not replaced with a better assertion: `ReportGenerator.items` now takes `sensitivity`
    // as a REQUIRED parameter, so a caller cannot omit it and there is no default to get
    // wrong. The compiler enforces what this test failed to.
}

// MARK: - The exported PDF's clean claim, read back from the rendered file

import PDFKit

/// Renders a real PDF and reads its TEXT, rather than trusting the string the code passes in.
///
/// The wording source was unit-tested from the start, but nothing proved the value actually
/// reached the page — and the bug this guards against was exactly a plumbing failure: the
/// level used to arrive via a mutable global that the macOS export never set, so the PDF
/// printed an unqualified all-clear while every wording test passed.
@MainActor
final class ReportPDFClaimTests: XCTestCase {

    private func renderPDFText(sensitivity: FindingSensitivity,
                               listingNotice: String? = nil) throws -> String {
        // Zero findings — the only state that makes a clean CLAIM.
        let items = try ReportGenerator.items(format: .pdf, folderName: "TestFolder",
                                              documents: [], findingsByPath: [:],
                                              sensitivity: sensitivity,
                                              listingNotice: listingNotice)
        let url = try XCTUnwrap(items.compactMap { $0 as? URL }.first,
                               "items(format: .pdf) returned no file URL")
        let doc = try XCTUnwrap(PDFDocument(url: url), "rendered file is not a readable PDF")
        var text = ""
        for i in 0..<doc.pageCount {
            text += doc.page(at: i)?.string ?? ""
        }
        return text
    }

    /// A high-risk-only scan must NOT tell the reader nothing sensitive was found.
    func testNarrowedScanPDFDoesNotClaimNoSensitiveData() throws {
        let text = try renderPDFText(sensitivity: .highOnly)
        XCTAssertFalse(text.contains("No sensitive data found"),
                       "the exported PDF claims a full-coverage all-clear for a scan that "
                       + "only examined the high band. PDF text was: \(text.prefix(400))")
        XCTAssertTrue(text.contains("No high-risk findings"),
                      "expected the qualified headline; PDF text was: \(text.prefix(400))")
        // And it must name what it skipped, not merely soften the headline.
        XCTAssertTrue(text.localizedCaseInsensitiveContains("medium")
                      && text.localizedCaseInsensitiveContains("low"),
                      "the PDF does not name the withheld bands; text was: \(text.prefix(400))")
    }

    /// A full scan MAY make the plain claim — otherwise this suite would just be asserting
    /// that the phrase never appears, which would pass on an empty PDF.
    func testFullCoverageScanPDFMayClaimNoSensitiveData() throws {
        let text = try renderPDFText(sensitivity: .everything)
        XCTAssertTrue(text.contains("No sensitive data found"),
                      "a full-coverage scan should still say so plainly; text was: "
                      + "\(text.prefix(400))")
    }

    /// The balanced level withholds only the low band, so it must not claim to have skipped
    /// medium as well.
    func testBalancedScanPDFNamesOnlyTheLowBand() throws {
        let text = try renderPDFText(sensitivity: .balanced)
        XCTAssertFalse(text.contains("No sensitive data found"))
        XCTAssertTrue(text.localizedCaseInsensitiveContains("low"),
                      "text was: \(text.prefix(400))")
    }

    /// A truncated folder listing must not print the all-clear, even at full coverage,
    /// and the report must say what was missed.
    func testTruncatedListingPDFIsPartialNotClean() throws {
        let notice = "Folder too large — 7 files not scanned, results are partial"
        let text = try renderPDFText(sensitivity: .everything, listingNotice: notice)
        XCTAssertFalse(text.contains("No sensitive data found"),
                       "a truncated scan printed the all-clear; text was: \(text.prefix(400))")
        XCTAssertTrue(text.contains("results are partial"), "text was: \(text.prefix(400))")
        XCTAssertTrue(text.contains("7 files not scanned"), "text was: \(text.prefix(400))")
    }
}

// MARK: - Counts can no longer disagree with the findings array

@MainActor
final class DerivedCountTests: XCTestCase {

    private func f(_ c: Confidence, _ line: Int) -> Finding {
        Finding(type: "SSN", validator: "ssn", confidence: c,
                confidenceScore: c == .high ? 95 : c == .medium ? 60 : 20,
                line: line, masked: "•••", matchText: "", rationale: "",
                verdict: "match", ordinal: line)
    }

    /// The invariant. Five bugs in this codebase were a count that outlived the array it
    /// described; the counts are now derived in the single initializer, so the two cannot
    /// diverge — there is no parameter to get wrong.
    func testCountsAlwaysMatchTheArray() {
        let file = FileFindings(path: "/a.txt", name: "a.txt", incomplete: false, error: "",
                                findings: [f(.high, 1), f(.high, 2), f(.medium, 3), f(.low, 4)])
        XCTAssertEqual(file.findingCount, 4)
        XCTAssertEqual(file.high, 2)
        XCTAssertEqual(file.medium, 1)
        XCTAssertEqual(file.low, 1)
        XCTAssertEqual(file.high + file.medium + file.low, file.findingCount,
                       "bands must sum to the total")
    }

    /// Every transform that produces a new row must recount. These are the exact operations
    /// that dropped fields before: the filter hardcoded `low: 0`, and re-mask/relabel/reveal
    /// each carried a stale count or lost a coverage field.
    func testEveryTransformRecounts() {
        let all = FileFindings(path: "/a.txt", name: "a.txt", incomplete: false, error: "",
                              findings: [f(.high, 1), f(.medium, 2), f(.low, 3)])

        let highOnly = FindingPolicy(sensitivity: .highOnly).apply(to: all)
        XCTAssertEqual(highOnly.findingCount, 1)
        XCTAssertEqual(highOnly.medium, 0)
        XCTAssertEqual(highOnly.low, 0)

        // `.everything` must COUNT the low band. The old hand-rolled filter hardcoded
        // `low: 0`, so a level that keeps lows reported none of them.
        let everything = FindingPolicy(sensitivity: .everything).apply(to: all)
        XCTAssertEqual(everything.low, 1, "the low band is kept, so it must be counted")
        XCTAssertEqual(everything.findingCount, 3)

        // withFindings and relabelled both recount, so neither can carry a stale total.
        XCTAssertEqual(all.withFindings([f(.high, 9)]).findingCount, 1)
        XCTAssertEqual(all.withFindings([]).findingCount, 0)
        XCTAssertEqual(all.relabelled(path: "/b", name: "b").findingCount, 3,
                       "relabelling changes identity, not contents")
    }

    /// A row with no findings reports zeros — which is what the clean-photo padding rows rely
    /// on, and what `isVerifiedClean` reads.
    func testEmptyRowReportsZeroAndCanBeClean() {
        let empty = FileFindings(path: "photo:clean:0", name: "Clean", incomplete: false,
                                 error: "", findings: [])
        XCTAssertEqual(empty.findingCount, 0)
        XCTAssertEqual(empty.high + empty.medium + empty.low, 0)
        XCTAssertTrue(empty.isVerifiedClean,
                      "no findings, no error, not incomplete — the padding rows depend on this")
    }
}

// MARK: - One filter, one predicate

@MainActor
final class FindingPolicyTests: XCTestCase {

    private func f(_ c: Confidence, _ line: Int) -> Finding {
        Finding(type: "SSN", validator: "ssn", confidence: c,
                confidenceScore: c == .high ? 95 : c == .medium ? 60 : 20,
                line: line, masked: "•••", matchText: "", rationale: "",
                verdict: "match", ordinal: line)
    }

    private var mixed: [Finding] {
        [f(.high, 1), f(.medium, 2), f(.low, 3), f(.high, 4)]
    }

    /// THE invariant. `PhotoOCRScanner.shownFinding` refuses to unmask anything unless
    /// `revealed.count == photo.findings.findings.count`, so the array adapter (reveal path) and
    /// the struct adapter (display path) must agree exactly. If they diverge, every photo index
    /// becomes unresolvable and reveal stops working with NO error, log or crash.
    ///
    /// This is why the struct adapter is defined in terms of the array one; the test proves the
    /// definition holds rather than trusting it.
    func testBothAdaptersAgreeForEveryLevel() {
        let file = FileFindings(path: "/a.txt", name: "a.txt", incomplete: false, error: "",
                               findings: mixed)
        for level in FindingSensitivity.allCases {
            let policy = FindingPolicy(sensitivity: level)
            let viaArray = policy.apply(to: file.findings)
            let viaStruct = policy.apply(to: file)
            XCTAssertEqual(viaArray.count, viaStruct.findings.count,
                           "\(level): the reveal path and the display path disagree — this is "
                           + "the shape that silently kills photo reveal")
            XCTAssertEqual(viaArray.map(\.line), viaStruct.findings.map(\.line),
                           "\(level): same count but different findings")
            XCTAssertEqual(viaStruct.findingCount, viaArray.count,
                           "\(level): the struct's derived count disagrees with its own array")
        }
    }

    /// Order must be preserved, because the reveal path addresses findings BY INDEX. A filter
    /// that reordered would hand the user the wrong value for a row.
    func testFilteringPreservesOrder() {
        let policy = FindingPolicy(sensitivity: .everything)
        XCTAssertEqual(policy.apply(to: mixed).map(\.line), [1, 2, 3, 4])
        XCTAssertEqual(FindingPolicy(sensitivity: .highOnly).apply(to: mixed).map(\.line), [1, 4],
                       "the surviving findings must stay in their original relative order")
    }

    /// The predicate itself, per level — so a level change is caught here rather than as a
    /// mysterious count difference three screens away.
    func testPredicateMatchesTheLevel() {
        XCTAssertEqual(FindingPolicy(sensitivity: .highOnly).apply(to: mixed).count, 2)
        XCTAssertEqual(FindingPolicy(sensitivity: .balanced).apply(to: mixed).count, 3)
        XCTAssertEqual(FindingPolicy(sensitivity: .everything).apply(to: mixed).count, 4)
    }

    /// Filtering is idempotent: applying the same policy twice must not remove more. A
    /// double-filtered row would otherwise under-report, and both view models re-apply the
    /// policy on reveal after having applied it during the scan.
    func testApplyingTwiceChangesNothing() {
        let file = FileFindings(path: "/a.txt", name: "a.txt", incomplete: false, error: "",
                               findings: mixed)
        let policy = FindingPolicy(sensitivity: .balanced)
        let once = policy.apply(to: file)
        let twice = policy.apply(to: once)
        XCTAssertEqual(once.findingCount, twice.findingCount)
        XCTAssertEqual(once.findings.map(\.line), twice.findings.map(\.line))
    }

    /// Coverage disclosure must survive the filter. Three of the five historical field-drop bugs
    /// were exactly this: a filter rebuilt the struct and lost the reason a scan was partial.
    func testFilteringKeepsCoverageFields() {
        let file = FileFindings(path: "/a.docx", name: "a.docx", incomplete: true,
                               incompleteReason: "cut short",
                               notExamined: [NotExaminedInfo(cause: "no body text (metadata still scanned)",
                                                             detail: "d")],
                               error: "", findings: mixed)
        let out = FindingPolicy(sensitivity: .highOnly).apply(to: file)
        XCTAssertTrue(out.incomplete)
        XCTAssertEqual(out.incompleteReason, "cut short")
        XCTAssertEqual(out.notExamined.count, 1, "the filter dropped the coverage disclosure")
    }
}
