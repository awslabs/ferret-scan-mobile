// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Merging photo results into a folder scan, so one device scan gives one answer.
///
/// Written while chasing "Scan My Device shows only clean photos". The photo pipeline
/// itself is proven fine by `PhotoPipelineDiagnosticTests`, so the remaining suspects are
/// the ingest and this merge — and the merge had no tests at all.
@MainActor
final class DeviceScanMergeTests: XCTestCase {

    /// A fresh on-disk directory per store, so history tests never see each other's records.
    /// InsightsStore persists to a JSON file, not UserDefaults.
    private func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory
            .appendingPathComponent("insights-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private func photoFindings(hash: String, type: String = "SSN") -> FileFindings {
        let f = Finding(type: type, validator: type.lowercased(), confidence: .high,
                        confidenceScore: 95, line: 1, masked: "•••-••-••••",
                        matchText: "", rationale: "", verdict: "match", ordinal: 0)
        return FileFindings(path: "photo:\(hash)", name: "Photo",
                            findingCount: 1, high: 1, medium: 0, low: 0,
                            incomplete: false, error: "", findings: [f])
    }

    private func folderLoaded() -> ScanViewModel {
        let vm = ScanViewModel()
        vm.selectFolder(URL(fileURLWithPath: "/tmp/folder"))
        let file = FileFindings(path: "/tmp/folder/a.txt", name: "a.txt", findingCount: 1,
                               high: 1, medium: 0, low: 0, incomplete: false, error: "",
                               findings: [Finding(type: "EMAIL", validator: "email",
                                                  confidence: .high, confidenceScore: 90,
                                                  line: 1, masked: "a@b", matchText: "",
                                                  rationale: "", verdict: "match", ordinal: 0)])
        vm.documents = [FoundDocument(path: file.path, name: file.name, ext: ".txt",
                                     size: 1, sizeHuman: "1 B")]
        vm.findingsByPath = [file.path: file]
        return vm
    }

    // MARK: - The reported symptom

    /// THE test for the bug report: photos WITH findings must survive the merge and be
    /// visible, not be replaced by "clean" placeholder rows.
    func testPhotoFindingsSurviveTheMergeAlongsideFolderFindings() {
        let vm = folderLoaded()
        vm.appendExternalResults(sourceName: "Photos",
                                 results: [photoFindings(hash: "aaa"), photoFindings(hash: "bbb")],
                                 totalScanned: 4)

        XCTAssertNotNil(vm.findingsByPath["photo:aaa"], "photo finding was dropped by the merge")
        XCTAssertNotNil(vm.findingsByPath["photo:bbb"], "photo finding was dropped by the merge")
        XCTAssertNotNil(vm.findingsByPath["/tmp/folder/a.txt"], "the folder result was lost")
        XCTAssertEqual(vm.totalFindings, 3, "1 folder + 2 photo findings")
    }

    /// The padding must not outnumber or obscure the real findings. 4 scanned with 2
    /// findings means exactly 2 clean placeholders — not 4.
    func testCleanPaddingCountsOnlyTheSCANNEDPhotosThatHadNoFindings() {
        let vm = folderLoaded()
        vm.appendExternalResults(sourceName: "Photos",
                                 results: [photoFindings(hash: "aaa"), photoFindings(hash: "bbb")],
                                 totalScanned: 4)
        let padded = vm.findingsByPath.keys.filter { $0.contains(":clean:") }
        XCTAssertEqual(padded.count, 2,
                       "4 scanned - 2 with findings = 2 clean; got \(padded.count) — "
                       + "too many padding rows makes a scan look clean when it is not")
        XCTAssertEqual(vm.filesWithHits, 3, "the findings-bearing files must still count as hits")
    }

    /// Re-running a scan must not double-count. Photo paths are content-derived, so the
    /// same image merges onto the same key.
    func testMergingTheSameSourceTwiceDoesNotDoubleCount() {
        let vm = folderLoaded()
        let results = [photoFindings(hash: "aaa")]
        vm.appendExternalResults(sourceName: "Photos", results: results, totalScanned: 2)
        let afterFirst = vm.totalFindings
        let docsAfterFirst = vm.documents.count
        let cleanAfterFirst = vm.documents.filter { $0.path.hasPrefix("photo:clean:") }.count

        vm.appendExternalResults(sourceName: "Photos", results: results, totalScanned: 2)

        XCTAssertEqual(vm.totalFindings, afterFirst, "merging twice inflated the findings count")
        // findingsByPath is keyed by content hash, so the findings dedupe for free and
        // asserting only on them proves almost nothing. The CLEAN PADDING rows are keyed by
        // index (`photo:clean:<n>`) and are what actually accumulated on a re-merge, showing
        // up as a growing "files scanned" count.
        XCTAssertEqual(vm.documents.count, docsAfterFirst,
                       "the row list grew on a second merge of the same source")
        XCTAssertEqual(vm.documents.filter { $0.path.hasPrefix("photo:clean:") }.count,
                       cleanAfterFirst,
                       "clean padding rows duplicated — 'files scanned' inflates on re-merge")
    }

    // MARK: - The photos-only case

    /// With no folder grant there is nothing to merge WITH, so it falls back to a plain
    /// load. The findings must still be present — this path is what a user who allowed
    /// Photos and skipped folders gets, and it must not be the one that reports clean.
    func testPhotosOnlyStillShowsTheFindings() {
        let vm = ScanViewModel()
        XCTAssertFalse(vm.hasFolder, "precondition: no folder grant")
        vm.appendExternalResults(sourceName: "Photos",
                                 results: [photoFindings(hash: "aaa")],
                                 totalScanned: 3)
        XCTAssertNotNil(vm.findingsByPath["photo:aaa"], "the photo finding was lost")
        XCTAssertEqual(vm.totalFindings, 1)
        XCTAssertEqual(vm.filesWithHits, 1)
    }

    // MARK: - Reveal availability

    // MARK: - Are photo rows identifiable as photos?

    /// The row icon comes from `FoundDocument.iconName`, which switches on EXTENSION —
    /// and photo rows have none, so they rendered with a document icon. Fixing
    /// `FileCategory` was not enough: that only feeds the section grouping, which is why
    /// the list looked unchanged.
    func testPhotoRowsGetAPhotoIcon() {
        let photo = FoundDocument(path: "photo:abc123", name: "Photo 2 · Aug 26", ext: "",
                                  size: 0, sizeHuman: "")
        XCTAssertEqual(photo.iconName, "photo",
                       "a camera-roll row must not be drawn as a document")
        let cleanPhoto = FoundDocument(path: "photo:clean:0", name: "Photo 1 · Aug 26", ext: "",
                                       size: 0, sizeHuman: "")
        XCTAssertEqual(cleanPhoto.iconName, "photo", "clean photo rows are photos too")
        // And files keep theirs.
        XCTAssertEqual(FoundDocument(path: "/a/notes.txt", name: "notes.txt", ext: ".txt",
                                     size: 0, sizeHuman: "").iconName, "doc")
        XCTAssertEqual(FoundDocument(path: "/a/x.csv", name: "x.csv", ext: ".csv",
                                     size: 0, sizeHuman: "").iconName, "tablecells")
    }

    /// Clean photos must be NAMED, not padded with identical anonymous rows. Six rows all
    /// reading "Clean photos" tell the user nothing about which photos were cleared, which
    /// is the only thing that makes a clean verdict worth anything.
    func testCleanPhotoRowsUseTheRealLabel() {
        let vm = folderLoaded()
        vm.appendExternalResults(sourceName: "Photos",
                                 results: [photoFindings(hash: "aaa")],
                                 totalScanned: 3,
                                 cleanNames: ["Photo 1 · Aug 26, 2026 at 10:11",
                                              "Photo 2 · Aug 26, 2026 at 10:12"])
        let cleanNames = vm.documents
            .filter { $0.path.hasPrefix("photo:clean:") }
            .map(\.name)
            .sorted()
        XCTAssertEqual(cleanNames, ["Photo 1 · Aug 26, 2026 at 10:11",
                                    "Photo 2 · Aug 26, 2026 at 10:12"],
                       "clean rows must carry the photo's own label, got \(cleanNames)")
        XCTAssertFalse(cleanNames.contains { $0 == "Clean photos" },
                       "the anonymous placeholder name must be gone")
    }

    /// The PICKER flow (Scan Photos) must name its clean rows too. It was left on the
    /// fallback when the device scan was wired, so the same six-anonymous-rows problem
    /// survived on the other entry point — the plumbing existed and simply wasn't used.
    func testLoadExternalResultsAlsoNamesCleanRows() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos",
                               results: [photoFindings(hash: "aaa")],
                               totalScanned: 3,
                               cleanNames: ["Photo 2", "Photo 3"])
        let names = vm.documents.filter { $0.path.hasPrefix("photo:clean:") }.map(\.name).sorted()
        XCTAssertEqual(names, ["Photo 2", "Photo 3"],
                       "the picker flow's clean rows must be named too, got \(names)")
    }

    /// Without names supplied the fallback must still produce something rather than blanks
    /// — a caller that has no labels (or a future third entry point) must not render empty
    /// rows.
    func testCleanPhotoRowsFallBackToAGenericNameWhenNoLabels() {
        let vm = folderLoaded()
        vm.appendExternalResults(sourceName: "Photos",
                                 results: [photoFindings(hash: "aaa")], totalScanned: 2)
        let names = vm.documents.filter { $0.path.hasPrefix("photo:clean:") }.map(\.name)
        XCTAssertEqual(names, ["Clean photos"], "the fallback must not be blank")
    }

    // MARK: - Does the header describe what was actually scanned?

    /// A scan covering BOTH a folder and the camera roll must say so. It described itself
    /// with the folder's name and a folder icon, so the photo half — frequently where the
    /// findings actually are — was absent from the description of the scan it was half of.
    func testMixedScanHeaderNamesBothSources() {
        let vm = folderLoaded()
        vm.appendExternalResults(sourceName: "Photos",
                                 results: [photoFindings(hash: "aaa"), photoFindings(hash: "bbb")],
                                 totalScanned: 4)
        XCTAssertEqual(vm.fileResultCount, 1)
        XCTAssertEqual(vm.photoResultCount, 4, "2 with findings + 2 clean")
        XCTAssertTrue(vm.resultsSourceTitle.contains("Photos"),
                      "a mixed scan must mention photos, got “\(vm.resultsSourceTitle)”")
        XCTAssertTrue(vm.resultsSourceTitle.contains("folder"),
                      "a mixed scan must still name the folder, got “\(vm.resultsSourceTitle)”")
        XCTAssertTrue(vm.resultsSourceDetail.contains("1 file")
                      && vm.resultsSourceDetail.contains("4 photos"),
                      "both counts must show, got “\(vm.resultsSourceDetail)”")
        XCTAssertNotEqual(vm.resultsSourceIcon, "folder.fill",
                          "a scan that covered photos must not be badged as a folder")
    }

    /// Photos-only must not borrow a folder identity. `folder` is set to a SYNTHETIC
    /// "/Photos" path on this route, so anything reading `folderName` reports a folder
    /// that does not exist.
    func testPhotosOnlyHeaderIsAboutPhotosNotAFolder() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos",
                               results: [photoFindings(hash: "aaa")],
                               totalScanned: 3,
                               cleanNames: ["Photo 2", "Photo 3"])
        XCTAssertEqual(vm.fileResultCount, 0, "nothing came off the filesystem")
        XCTAssertEqual(vm.resultsSourceTitle, "Photos")
        XCTAssertEqual(vm.resultsSourceIcon, "photo.fill")
        XCTAssertFalse(vm.resultsSourceDetail.contains("file"),
                       "a photos-only scan must not report files, got “\(vm.resultsSourceDetail)”")
    }

    /// The folder-only case must be unchanged — this fix must not rename ordinary scans.
    func testFolderOnlyHeaderStillNamesTheFolder() {
        let vm = folderLoaded()
        XCTAssertEqual(vm.photoResultCount, 0)
        XCTAssertEqual(vm.resultsSourceTitle, vm.folderName)
        XCTAssertEqual(vm.resultsSourceIcon, "folder.fill")
        XCTAssertTrue(vm.resultsSourceDetail.contains("1 file"),
                      "got “\(vm.resultsSourceDetail)”")
    }

    // MARK: - A remembered folder must not present itself as a chosen one

    /// THE fix: restoring a bookmark must not open the tab on that folder's file listing.
    /// It did, so the Scan tab showed a folder and its files with nothing selected in this
    /// session, above a primary button offering to scan files the user never asked about.
    func testRestoreMarksTheFolderAsRestored() {
        let vm = ScanViewModel()
        vm.selectFolder(URL(fileURLWithPath: "/tmp/remembered"), restored: true)
        XCTAssertTrue(vm.folderWasRestored, "the restore path must mark itself as restored")
        XCTAssertFalse(vm.hasScanned, "a restore enumerates; it does not scan for findings")
    }

    /// The launcher replaces the listing once the enumeration settles.
    ///
    /// Set directly rather than via `selectFolder`, which kicks off `scan()` — so for the
    /// first moment after a restore `isScanning` is true and the PROGRESS view is correct,
    /// not the launcher. Discovered by this test failing; the app was right and the
    /// original assertion was wrong about the timing.
    func testRestoredFolderIsOfferedNotImposed() {
        let vm = ScanViewModel()
        vm.folderWasRestored = true
        XCTAssertFalse(vm.isScanning, "precondition: enumeration has settled")
        XCTAssertTrue(vm.shouldOfferRestoredFolder,
                      "a remembered folder must be offered, not dumped as a listing")
    }

    /// A folder the user picked HERE must behave exactly as before — pick, review the
    /// files, then scan. Suppressing that listing would break the manual flow.
    func testExplicitlyPickedFolderStillShowsItsListing() {
        let vm = ScanViewModel()
        vm.selectFolder(URL(fileURLWithPath: "/tmp/chosen"))
        XCTAssertFalse(vm.folderWasRestored, "an explicit pick is not a restore")
        XCTAssertFalse(vm.shouldOfferRestoredFolder,
                       "the user just chose this folder — its files must be shown")
    }

    /// Picking a folder after a restore must clear the flag, or the launcher would keep
    /// covering a folder the user has since chosen deliberately.
    func testPickingAfterARestoreClearsTheRestoredFlag() {
        let vm = ScanViewModel()
        vm.selectFolder(URL(fileURLWithPath: "/tmp/remembered"), restored: true)
        vm.selectFolder(URL(fileURLWithPath: "/tmp/chosen"))
        XCTAssertFalse(vm.shouldOfferRestoredFolder,
                       "an explicit pick must replace the restored state")
    }

    /// Once results exist the listing is evidence, not an unrequested dump — so the
    /// launcher must get out of the way even though the folder was restored.
    func testResultsReplaceTheLauncher() {
        let vm = ScanViewModel()
        vm.selectFolder(URL(fileURLWithPath: "/tmp/remembered"), restored: true)
        vm.findingsByPath = ["/tmp/remembered/a.txt": photoFindings(hash: "x")]
        XCTAssertTrue(vm.hasScanned)
        XCTAssertFalse(vm.shouldOfferRestoredFolder,
                       "scan results must be shown, not hidden behind the launcher")
    }

    /// The manual "Scan Photos" route must install a reveal provider too.
    ///
    /// Only the device scan did, so the SAME photo finding was revealable or not depending
    /// on which route scanned it — and in the shared results list (where both now land)
    /// photo rows from the manual route could never unmask.
    func testManualPhotoRouteMakesPhotosRevealable() {
        let vm = ScanViewModel()
        XCTAssertFalse(vm.canRevealPhotos, "precondition: nothing installed yet")
        // What PhotoScanView's completion now does.
        vm.photoRevealProvider = { _ in nil }
        vm.loadExternalResults(sourceName: "Photos",
                               results: [photoFindings(hash: "aaa")], totalScanned: 1)
        XCTAssertTrue(vm.canRevealPhotos,
                      "loading photo results must not clear the reveal provider")
    }

    // MARK: - Photo rows must survive a re-scan

    /// THE blocker found in pre-commit review, and a regression from sharing the view model
    /// with the photo sheet: `photo:<hash>` is a content key, not a file, so feeding it to
    /// the engine produced a 0-finding error row and silently replaced real camera-roll
    /// findings. Reachable in one tap — dismissing Settings runs scanContents().
    func testScanContentsDoesNotDestroyPhotoFindings() {
        let vm = folderLoaded()
        vm.appendExternalResults(sourceName: "Photos",
                                 results: [photoFindings(hash: "aaa")], totalScanned: 1)
        XCTAssertNotNil(vm.findingsByPath["photo:aaa"], "precondition: photo finding loaded")
        let before = vm.findingsByPath["photo:aaa"]?.findings.count

        vm.scanContents()   // what Settings-dismiss / Rescan call

        XCTAssertNotNil(vm.findingsByPath["photo:aaa"],
                        "the photo finding was destroyed by a re-scan")
        XCTAssertEqual(vm.findingsByPath["photo:aaa"]?.findings.count, before,
                       "the photo row survived but its findings were replaced")
        XCTAssertEqual(vm.findingsByPath["photo:aaa"]?.error, "",
                       "the photo row came back carrying an engine read error")
    }

    /// A photos-only result set has no folder to re-enumerate — `folder` is the synthetic
    /// "/Photos". Re-finding it emptied `documents` and could raise "Couldn't read that
    /// folder", losing the results outright.
    func testFinderIsInertForPhotoOnlyResults() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos",
                               results: [photoFindings(hash: "aaa")], totalScanned: 2)
        XCTAssertTrue(vm.isPhotoOnlyResults)
        let docsBefore = vm.documents.count

        vm.scan()           // what Home's Settings-dismiss / "Refresh file list" call

        XCTAssertEqual(vm.documents.count, docsBefore,
                       "re-finding a synthetic folder emptied the photo results")
        XCTAssertNil(vm.errorMessage,
                     "a synthetic folder must not raise a folder-read error")
        XCTAssertNotNil(vm.findingsByPath["photo:aaa"])
    }

    /// A photos-only device scan must record under the same Insights location as the manual
    /// route, or the one library occupies two locations and the badge double-counts it.
    func testPhotoOnlyResultsRecordUnderThePhotosLocation() {
        let vm = ScanViewModel()
        vm.loadExternalResults(sourceName: "Photos",
                               results: [photoFindings(hash: "aaa")], totalScanned: 1)
        XCTAssertTrue(vm.isPhotoOnlyResults)
        // Both routes must land on the SAME key.
        XCTAssertEqual(InsightsStore.locationKey(forPath: PhotoOCRScanner.insightsFolderPath),
                       "Photos")
        XCTAssertNotEqual(InsightsStore.locationKey(forPath: "/Photos"), "Photos",
                          "if these ever agree this test no longer proves anything")
    }

    /// Re-masking must not destroy the coverage disclosure. Five memberwise rebuilds have
    /// dropped a later-added field; this covers the one on the most common exit path.
    func testMaskingKeepsCoverageFields() {
        let vm = ScanViewModel()
        let f = Finding(type: "SSN", validator: "ssn", confidence: .high, confidenceScore: 95,
                        line: 1, masked: "•••", matchText: "123-45-6789", rationale: "",
                        verdict: "match", ordinal: 0)
        vm.findingsByPath["/tmp/a.docx"] = FileFindings(
            path: "/tmp/a.docx", name: "a.docx", findingCount: 1, high: 1, medium: 0, low: 0,
            incomplete: true, incompleteReason: "cut short",
            notExamined: [NotExaminedInfo(cause: "no body text (metadata still scanned)",
                                          detail: "d")],
            error: "", findings: [f])

        vm.maskValues(for: "/tmp/a.docx")

        let after = vm.findingsByPath["/tmp/a.docx"]
        XCTAssertEqual(after?.findings.first?.matchText, "", "the value was not re-masked")
        XCTAssertEqual(after?.incompleteReason, "cut short",
                       "re-masking dropped incompleteReason")
        XCTAssertEqual(after?.notExamined.count, 1,
                       "re-masking dropped notExamined — the coverage cause is gone")
    }

    // MARK: - ScanCompletion.finish

    /// The step that was missing entirely: Home's dials read the store, not the view model,
    /// so a scan launched from Home appeared to do nothing. Untested until now.
    func testFinishRecordsTheScan() {
        let vm = folderLoaded()
        let store = InsightsStore(directory: tempDir())
        let settings = ScanSettings(defaults: UserDefaults(suiteName: "scs-\(UUID().uuidString)")!)
        settings.saveScanHistory = true
        XCTAssertTrue(store.records.isEmpty, "precondition: no history")

        ScanCompletion.finish(vm: vm, settings: settings, insightsStore: store,
                              startResetGeneration: store.resetGeneration)

        XCTAssertEqual(store.records.count, 1, "the scan was not recorded")
    }

    /// History cleared WHILE the scan ran must not be undone by the record that follows.
    /// The device-scan coordinator read the generation after scanning, comparing it to
    /// itself, so this guard could never fire.
    func testFinishRefusesToRecordAfterHistoryWasCleared() {
        let vm = folderLoaded()
        let store = InsightsStore(directory: tempDir())
        let settings = ScanSettings(defaults: UserDefaults(suiteName: "scs2-\(UUID().uuidString)")!)
        settings.saveScanHistory = true
        let generationAtStart = store.resetGeneration

        store.reset()               // the user clears mid-scan

        ScanCompletion.finish(vm: vm, settings: settings, insightsStore: store,
                              startResetGeneration: generationAtStart)

        XCTAssertTrue(store.records.isEmpty,
                      "a scan recorded over history the user had just cleared")
    }

    /// Opting out of history must WRITE NOTHING, not write-then-delete.
    func testFinishWritesNothingWhenHistoryIsOff() {
        let vm = folderLoaded()
        let store = InsightsStore(directory: tempDir())
        let settings = ScanSettings(defaults: UserDefaults(suiteName: "scs3-\(UUID().uuidString)")!)
        settings.saveScanHistory = false

        ScanCompletion.finish(vm: vm, settings: settings, insightsStore: store,
                              startResetGeneration: store.resetGeneration)

        XCTAssertTrue(store.records.isEmpty, "history was written despite the opt-out")
    }

    /// Photo rows are only revealable when a provider was installed. Without one the UI
    /// must keep them masked rather than offer an eye that does nothing.
    func testPhotoRevealIsOffUntilAProviderIsInstalled() {
        let vm = ScanViewModel()
        XCTAssertFalse(vm.canRevealPhotos, "the plain folder-scan tab must not offer photo reveal")
        vm.photoRevealProvider = { _ in nil }
        XCTAssertTrue(vm.canRevealPhotos, "installing a provider must enable it")
    }
}
