// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

// What a finished device scan covered, what it could not check, and the settings it ran
// with: the facts behind Home's "Scan details" row and the screen that row opens.
//
// Home used to say all of this under the Review button, in up to five lines of small
// centred text: the photo counts, the files not fully examined, the photos that could
// not be read, the photos that store a location, and "Settings changed". Three of the
// lines were buttons that looked like text, and none had room to explain itself (asked
// from a real iPhone: "does it make sense to move all that info ... into a new screen
// where we can expand more on the information rather than piling up all that info?").
//
// Home keeps one row. It still says in amber how much the scan could not check, because
// a partial scan must never read as a complete one, and the explanation is one tap away.
// Where a sentence already existed it is reused here, so Home, the results and this
// screen cannot say different things about the same scan.
//
// Pure and free of SwiftUI, so the unit suite pins it in the iOS bundle and in the Mac
// bundle alike. The screen itself is iOS only, like the device scan it describes.

/// One line on the details screen.
struct ScanDetailRow: Identifiable, Equatable {
    /// What tapping a row opens. A row with none is only read.
    enum Opens: Hashable, Identifiable {
        /// The files that were not fully examined, each with its reason.
        case filesNotFullyExamined
        /// The files the scan left out or could not read, grouped by reason.
        case filesLeftOut
        /// The places screen, where Photos can be allowed.
        case places
        /// The photos that store a location, as pictures.
        case photosWithLocation

        /// Each one is a sheet, and the screen shows one sheet at a time.
        var id: Self { self }
    }

    let id: String
    let title: String
    /// The short answer beside the title ("163 of 200 checked").
    let value: String?
    /// A second line under the title.
    let detail: String?
    let opens: Opens?

    init(id: String, title: String, value: String? = nil, detail: String? = nil,
         opens: Opens? = nil) {
        self.id = id
        self.title = title
        self.value = value
        self.detail = detail
        self.opens = opens
    }
}

/// One finished device scan, as the facts Home's row and the details screen are built
/// from. Every field has a value that means "nothing to say", so a caller names only
/// what it knows.
struct ScanDetails: Equatable {
    /// A place the scan could not read, and what to do about it.
    struct PlaceGap: Equatable {
        let name: String
        let reason: String
    }

    // MARK: What was scanned

    /// The files the folders held that can be scanned: the file rows in the results.
    var files = 0
    /// The folder places this scan read, each by the name the user knows it by.
    var places: [String] = []
    /// Files the listing left out: a type with no text to scan, or too large.
    var filesLeftOut = 0
    /// What the photo pass did; nil when the scan had none.
    var photos: DeviceScanCoordinator.PhotoOutcome?
    /// When the scan finished.
    var finished: Date?

    // MARK: What was not checked

    /// Files that were opened and could not be checked completely.
    var filesNotFullyExamined = 0
    /// Files that could not be opened at all.
    var filesNotRead = 0
    /// Files a folder held beyond what one listing returns, so they were never scanned.
    var filesNotListed = 0
    /// The listing was cut short and there is no count of what it missed.
    var listingCutShort = false
    /// Places the scan could not read.
    var placesNotScanned: [PlaceGap] = []
    /// The user stopped the scan before it finished.
    var stopped = false

    // MARK: The settings

    /// The settings the scan ran with; nil before any scan finished.
    var scannedWith: DeviceScanOptions?
    /// The settings as they are now.
    var settingsNow: DeviceScanOptions?
    /// How many detectors the engine has, for "9 of 12 on".
    var detectorCount = 0
    /// The photo limit that means every photo (`PhotoLibraryAccess.scanAllLimit`, which
    /// only the iPhone app has).
    var allPhotosLimit = -1
}

// MARK: - Home's row

extension ScanDetails {
    /// Files the scan cannot vouch for: opened and not checked completely, not opened
    /// at all, or never listed. The three do not overlap.
    var filesNotChecked: Int { filesNotFullyExamined + filesNotRead + filesNotListed }

    /// Photos the scan could not open.
    var photosNotChecked: Int {
        guard let photos, photos.attempted else { return 0 }
        return photos.unreadable
    }

    /// Photos were left out because the app is not allowed to read them.
    var photosNotAllowed: Bool {
        guard let photos else { return false }
        return !photos.attempted
    }

    /// Photos were allowed and the library handed over none.
    var noPhotosFound: Bool {
        guard let photos else { return false }
        return photos.attempted && photos.requested == 0
    }

    /// The settings are no longer the ones this scan ran with.
    var settingsChanged: Bool {
        guard let settingsNow else { return false }
        return SettingsRefresh.changedSinceScan(scannedWith: scannedWith, now: settingsNow)
    }

    /// The amber line of Home's row: everything this scan could not check, counted or
    /// named, and whether the settings changed since. nil when there is nothing to say.
    ///
    /// Short on purpose. Each part has a row on the details screen that explains it.
    var homeGapLine: String? {
        var parts: [String] = []
        if let counts = ScanDetailsText.notChecked(files: filesNotChecked, photos: photosNotChecked) {
            parts.append(counts)
        }
        let unscanned = (photosNotAllowed ? ["Photos"] : []) + placesNotScanned.map(\.name)
        if !unscanned.isEmpty { parts.append("\(PlacesFlow.joined(unscanned)) not scanned") }
        if noPhotosFound { parts.append("no photos found") }
        if listingCutShort && filesNotListed == 0 { parts.append("folder listing cut short") }
        if settingsChanged { parts.append("settings changed") }
        guard !parts.isEmpty else { return nil }
        // A line can open with a part that starts lower case ("settings changed").
        let line = parts.joined(separator: " · ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    /// The grey line the row shows instead when nothing was missed: what was checked.
    /// nil when there is nothing to count.
    var homeCoveredLine: String? {
        var parts: [String] = []
        if files > 0 { parts.append(pluralized(files, "file")) }
        if let photos, photos.checked > 0 { parts.append(pluralized(photos.checked, "photo")) }
        guard !parts.isEmpty else { return nil }
        return "\(PlacesFlow.joined(parts)) checked"
    }

    /// The row's line about photos that store where they were taken; nil when none do.
    var homeLocationLine: String? {
        guard let photos, photos.withLocation > 0 else { return nil }
        return photos.withLocation == 1 ? "1 photo stores a location"
                                        : "\(photos.withLocation) photos store a location"
    }
}

// MARK: - The details screen

extension ScanDetails {
    /// "What was scanned": the files and where they were, the photos, the files the
    /// listing left out, and when the scan finished.
    func scannedRows(formatter: DateFormatter = ScanDetailsText.finishedFormatter) -> [ScanDetailRow] {
        var rows: [ScanDetailRow] = []
        if !places.isEmpty {
            let count = files == 0 ? ScanDetailsText.noneFound
                                   : "\(files) in \(pluralized(places.count, "place"))"
            rows.append(ScanDetailRow(id: "files", title: "Files", value: count,
                                      detail: PlacesFlow.joined(places)))
        }
        if let photos {
            rows.append(ScanDetailRow(id: "photos", title: "Photos",
                                      value: ScanDetailsText.photosValue(photos),
                                      detail: ScanDetailsText.photosDetail(photos)))
        }
        if filesLeftOut > 0 {
            rows.append(ScanDetailRow(id: "leftOut", title: "Left out",
                                      value: pluralized(filesLeftOut, "file"),
                                      detail: ScanDetailsText.leftOutDetail,
                                      opens: .filesLeftOut))
        }
        if let finished {
            rows.append(ScanDetailRow(id: "finished", title: "Finished",
                                      value: formatter.string(from: finished)))
        }
        return rows
    }

    /// "Not checked": one row for each thing the scan could not vouch for. Empty when
    /// it missed nothing, and then the screen has no such section.
    ///
    /// A row that had a sentence on Home or in the results keeps that sentence.
    var notCheckedRows: [ScanDetailRow] {
        var rows: [ScanDetailRow] = []
        if stopped {
            rows.append(ScanDetailRow(id: "stopped", title: ScanDetailsText.stopped))
        }
        if filesNotFullyExamined > 0 {
            rows.append(ScanDetailRow(id: "notFullyExamined",
                                      title: CoverageGapText.homeLine(count: filesNotFullyExamined),
                                      opens: .filesNotFullyExamined))
        }
        if filesNotRead > 0 {
            rows.append(ScanDetailRow(id: "notRead", title: ScanDetailsText.notRead(filesNotRead),
                                      opens: .filesLeftOut))
        }
        if filesNotListed > 0 {
            rows.append(ScanDetailRow(id: "notListed",
                                      title: ScanDetailsText.notListed(filesNotListed)))
        } else if listingCutShort {
            rows.append(ScanDetailRow(id: "listingCutShort", title: ScanDetailsText.listingCutShort))
        }
        for (index, place) in placesNotScanned.enumerated() {
            rows.append(ScanDetailRow(id: "place-\(index)",
                                      title: ScanDetailsText.placeNotScanned(place.name),
                                      detail: place.reason))
        }
        if let photos, let caveat = photos.caveat {
            // The one caveat with something to tap: Photos was never allowed.
            rows.append(ScanDetailRow(id: "photosNotChecked", title: caveat,
                                      opens: photos.attempted ? nil : .places))
        }
        return rows
    }

    /// "Photo locations": the line Home used to carry, which opens the pictures; what
    /// the camera is probably doing; and what to do about it. Empty when no photo that
    /// was checked stores a location, and then there is no section: none of this is
    /// worth saying about photos that carry no location.
    ///
    /// `locationServicesOn` is the device-wide switch as the screen last read it, nil
    /// until then. The steps for the camera show only while it is probably still adding
    /// a location. The steps for a photo that already has one show whenever this
    /// section does, because they are about those photos.
    func locationRows(locationServicesOn: Bool? = nil,
                      device: String = PlaceKind.deviceWord) -> [ScanDetailRow] {
        guard let photos, let line = photos.locationLine else { return [] }
        var rows = [ScanDetailRow(id: "locations", title: line, opens: .photosWithLocation)]
        let status = cameraStatus(locationServicesOn: locationServicesOn)
        if let says = CameraLocationText.status(status, device: device) {
            rows.append(ScanDetailRow(id: "cameraStatus", title: says,
                                      detail: CameraLocationText.evidence(status)))
        }
        if status.offersTurnOffSteps {
            rows.append(ScanDetailRow(id: "cameraTurnOff", title: CameraLocationText.turnOffTitle,
                                      detail: CameraLocationText.turnOffSteps))
        }
        rows.append(ScanDetailRow(id: "shareWithoutLocation", title: CameraLocationText.shareTitle,
                                  detail: CameraLocationText.shareSteps))
        rows.append(ScanDetailRow(id: "removeLocation", title: CameraLocationText.removeTitle,
                                  detail: CameraLocationText.removeSteps))
        return rows
    }

    /// What can be said about the camera's location setting after this scan.
    func cameraStatus(locationServicesOn: Bool?) -> CameraLocationStatus {
        CameraLocationStatus.current(newest: photos?.newestCameraPhotos,
                                     locationServicesOn: locationServicesOn)
    }

    /// Under "Photo locations": why the line about the camera says "probably". nil when
    /// that line is not drawn from the photos (no section, nothing known, or Location
    /// Services off, which is certain).
    func locationFootnote(locationServicesOn: Bool?) -> String? {
        guard photos?.locationLine != nil else { return nil }
        switch cameraStatus(locationServicesOn: locationServicesOn) {
        case .stillAdding, .stopped: return CameraLocationText.howItIsKnown
        case .locationServicesOff, .unknown: return nil
        }
    }

    /// "Scanned with": the settings this scan ran with, by the names Settings gives
    /// them. Empty before any scan finished.
    var settingsRows: [ScanDetailRow] {
        guard let scannedWith else { return [] }
        return ScanSettingsText.lines(for: scannedWith, detectorCount: detectorCount,
                                      allPhotosLimit: allPhotosLimit)
            .map { ScanDetailRow(id: $0.id, title: $0.name, value: $0.value) }
    }

    /// Under those settings: what was changed since the scan, and that scanning again
    /// applies it. nil while the settings are the ones the scan ran with.
    var settingsChangeNote: String? {
        guard let scannedWith, let settingsNow else { return nil }
        return ScanSettingsText.changeNote(scannedWith: scannedWith, now: settingsNow,
                                           detectorCount: detectorCount,
                                           allPhotosLimit: allPhotosLimit)
    }
}

// MARK: - The words

/// The words for Home's row and the details screen, in one place so the unit suite pins
/// them.
enum ScanDetailsText {
    /// The title of the screen, and of the row on Home that opens it.
    static let title = "Scan Details"
    static let homeRow = "Scan details"

    static let scannedHeader = "What was scanned"
    static let notCheckedHeader = "Not checked"
    static let locationsHeader = "Photo locations"
    static let settingsHeader = "Scanned with"

    /// The button under a changed setting. The same words as the button on Home.
    static let scanAgain = "Scan again"

    static let noneFound = "None found"
    static let notScanned = "Not scanned"

    /// Home's grey line under Review: what needs a look, and what was cleared. The
    /// photo counts that used to open this line are on the details screen.
    static func homeCounts(highRiskFiles: Int, clean: Int) -> String? {
        var parts: [String] = []
        if highRiskFiles > 0 { parts.append(pluralized(highRiskFiles, "high-risk file")) }
        if clean > 0 { parts.append("\(clean) clean") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "2 files and 37 photos not checked", or either half alone; nil for none.
    static func notChecked(files: Int, photos: Int) -> String? {
        var parts: [String] = []
        if files > 0 { parts.append(pluralized(files, "file")) }
        if photos > 0 { parts.append(pluralized(photos, "photo")) }
        guard !parts.isEmpty else { return nil }
        return "\(parts.joined(separator: " and ")) not checked"
    }

    /// Beside "Photos": how many were looked at, of how many.
    static func photosValue(_ photos: DeviceScanCoordinator.PhotoOutcome) -> String {
        if !photos.attempted { return notScanned }
        if photos.requested == 0 { return noneFound }
        return photos.checked == photos.requested
            ? "\(photos.requested) checked"
            : "\(photos.checked) of \(photos.requested) checked"
    }

    /// Under "Photos": how many of the ones looked at held text ("12 had text, 151 had
    /// no text"). nil when none was looked at.
    static func photosDetail(_ photos: DeviceScanCoordinator.PhotoOutcome) -> String? {
        let parts = photos.summary.dropFirst()
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Under "Left out". The list it opens says the same in full.
    static let leftOutDetail = "Most are file types with no text to scan, or files that are too large."

    static let stopped = "You stopped this scan before it finished, so not everything was checked."

    static func notRead(_ count: Int) -> String {
        "\(pluralized(count, "file")) could not be read. Tap to see which."
    }

    static func notListed(_ count: Int) -> String {
        "\(pluralized(count, "file")) not scanned, because a folder is too large to list in full."
    }

    static let listingCutShort = "The folder listing was cut short, so these results are partial."

    static func placeNotScanned(_ name: String) -> String { "\(name) was not scanned" }

    /// When the scan finished, in the user's own format: "Today at 8:14 AM".
    static let finishedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}

/// The scan settings by the names Settings gives them, and what changed between the
/// settings a scan ran with and the settings now.
enum ScanSettingsText {
    struct Line: Equatable {
        let id: String
        let name: String
        let value: String
    }

    /// One line per scan setting, in the order Settings lists them.
    static func lines(for options: DeviceScanOptions, detectorCount: Int,
                      allPhotosLimit: Int) -> [Line] {
        [Line(id: "report", name: "Report", value: options.scan.sensitivity.title),
         Line(id: "detectors", name: "Detectors",
              value: detectors(options.scan, of: detectorCount)),
         Line(id: "subfolders", name: "Include subfolders", value: onOff(options.scan.recursive)),
         Line(id: "hiddenFiles", name: "Include hidden files",
              value: onOff(options.scan.includeHidden)),
         Line(id: "photoLimit", name: "Photos to scan",
              value: photoLimit(options.photoScanLimit, allPhotosLimit: allPhotosLimit))]
    }

    /// What was changed since the scan, in one sentence that ends with what to do about
    /// it. nil when nothing was.
    ///
    /// One changed setting is named with both values, so the line says what the results
    /// on screen were scanned with and what a new scan would use. Whether a setting
    /// changed is judged on the setting, not on its words: two different sets of
    /// detectors can both read "9 of 12 on".
    static func changeNote(scannedWith: DeviceScanOptions, now: DeviceScanOptions,
                           detectorCount: Int, allPhotosLimit: Int) -> String? {
        let before = lines(for: scannedWith, detectorCount: detectorCount,
                           allPhotosLimit: allPhotosLimit)
        let after = lines(for: now, detectorCount: detectorCount, allPhotosLimit: allPhotosLimit)
        let differs = [
            scannedWith.scan.sensitivity != now.scan.sensitivity,
            scannedWith.scan.checks != now.scan.checks
                || scannedWith.scan.allDetectorsDisabled != now.scan.allDetectorsDisabled,
            scannedWith.scan.recursive != now.scan.recursive,
            scannedWith.scan.includeHidden != now.scan.includeHidden,
            scannedWith.photoScanLimit != now.photoScanLimit,
        ]
        let changed = before.indices.filter { differs[$0] }
        switch changed.count {
        case 0:
            return nil
        case 1:
            let was = before[changed[0]]
            let isNow = after[changed[0]]
            if was.value == isNow.value {
                return "You changed \(was.name) after this scan. Scan again to apply it."
            }
            return "You changed \(was.name) from \(was.value) to \(isNow.value) after this scan. "
                + "Scan again to apply it."
        default:
            let names = PlacesFlow.joined(changed.map { before[$0].name })
            return "You changed \(names) after this scan. Scan again to apply them."
        }
    }

    /// How many detectors were on. An empty list is the engine's "all of them", and
    /// "all off" needs its own flag for the same reason (`ScanOptions`).
    static func detectors(_ scan: ScanOptions, of total: Int) -> String {
        if scan.allDetectorsDisabled { return "All off" }
        if scan.checks.isEmpty { return "All on" }
        return total > 0 ? "\(scan.checks.count) of \(total) on" : "\(scan.checks.count) on"
    }

    static func onOff(_ on: Bool) -> String { on ? "On" : "Off" }

    /// The choice as Settings writes it: "200 most recent", "1,000 most recent",
    /// "All photos".
    static func photoLimit(_ limit: Int, allPhotosLimit: Int) -> String {
        limit == allPhotosLimit ? "All photos" : "\(grouped(limit)) most recent"
    }

    /// A count with a comma between its thousands, the way Settings writes its choices.
    private static func grouped(_ number: Int) -> String {
        var digits = String(number)
        var position = digits.count - 3
        while position > 0 {
            digits.insert(",", at: digits.index(digits.startIndex, offsetBy: position))
            position -= 3
        }
        return digits
    }
}
