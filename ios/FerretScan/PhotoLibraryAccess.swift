// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import Photos
import UIKit

/// Whole-library photo access, for the one-button device scan.
///
/// A DELIBERATE escalation, so it is worth stating what changed. Every other photo path
/// in this app uses `PhotosPicker`, which runs out of process and needs **no permission
/// at all** — the user hands over specific images and the app never sees the library.
/// That is strictly better, and it stays the mechanism for "Scan Photos".
///
/// It cannot serve a scan-my-device button, though: the whole point is that the user
/// should not have to decide what to scan. Enumerating the library requires
/// `PHPhotoLibrary` authorization, which is a real, revocable, OS-mediated grant the
/// user sees and can withdraw in Settings. Nothing about it changes the app's other
/// invariants: OCR is on-device, no network, and the recognized text is never persisted.
///
/// Screenshots are the reason this is worth the escalation — a screenshotted login, an
/// ID photo, or a card in the camera roll is the most common way a secret sits
/// unnoticed on a phone, and it is exactly what a user cannot be expected to go
/// hunting for by hand.
enum PhotoLibraryAccess {

    /// What the app is allowed to do right now, in the app's own vocabulary rather
    /// than PhotoKit's five-case enum, so callers do not re-interpret it per site.
    enum Access {
        /// Full library read. `.limited` maps here too — see `current`.
        case granted
        /// Never asked. The only state where prompting is appropriate.
        case notAsked
        /// Asked and refused, or restricted by policy. Prompting again does nothing;
        /// only Settings can change it, so the UI must say so instead of re-asking.
        case denied

        var canScan: Bool { self == .granted }
    }

    static var current: Access {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: return .granted
        // `.limited` means the user granted a hand-picked subset. Treated as granted
        // because the scan then covers exactly that subset, which is a coherent
        // outcome — and NOT re-prompted, because iOS will not re-ask. What it must
        // never do is silently read as "everything was scanned"; the caller reports
        // the count it actually examined, so a 12-photo limited grant says 12.
        case .limited: return .granted
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }

    /// Ask once. Returns the resulting access so the caller can proceed or explain.
    ///
    /// `.readWrite` is the level required to READ; PhotoKit offers no read-only level
    /// (the alternative, `.addOnly`, grants writing and not reading — the opposite of
    /// what a scanner wants). The app never writes to the library.
    static func request() async -> Access {
        guard current == .notAsked else { return current }
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return current
    }

    /// The most recent `limit` images, newest first.
    ///
    /// Bounded on purpose. A full-library OCR pass on a real phone means Vision over
    /// thousands of images — minutes of wall clock and noticeable battery — and the
    /// value is heavily front-loaded, because the screenshot of a login someone took
    /// last week is the realistic risk, not a beach photo from 2015. The caller can
    /// raise the bound; `scanAllLimit` expresses "everything".
    ///
    /// Images only: `.image` excludes video, which this pipeline cannot OCR anyway, so
    /// including it would inflate the count and report videos as "no text found".
    static func recentImages(limit: Int) -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        // `fetchAssets(with: .image, options:)` rather than an `NSPredicate` on mediaType.
        //
        // The predicate form was the prime SUSPECT for a fetch that came back empty on a
        // library with 32 images and authorization granted — not proven, because
        // PHFetchOptions accepts only a documented subset of keys and fails QUIETLY rather
        // than throwing, so there is nothing to observe. That unobservability is the
        // argument: the typed API cannot be got wrong in that way, so it removes the
        // suspect rather than diagnosing it. If the fetch is still empty, the cause is
        // elsewhere and the outcome reporting in DeviceScanCoordinator now says so out
        // loud instead of leaving it silent.
        if limit != scanAllLimit { options.fetchLimit = limit }
        let fetched = PHAsset.fetchAssets(with: .image, options: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(fetched.count)
        fetched.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    /// Sentinel for "no bound". Not `Int.max` at the call site, so the intent reads.
    static let scanAllLimit = -1

    /// How many images the library holds, for honest copy before a scan starts
    /// ("scan all 4,812 photos") rather than a vague promise.
    static var imageCount: Int {
        // Typed fetch for the same reason as recentImages — a predicate that matches
        // nothing looks exactly like an empty library.
        PHAsset.fetchAssets(with: .image, options: nil).count
    }

    /// The asset's original image bytes.
    ///
    /// `requestImageDataAndOrientation`, not `requestImage(targetSize:)`: OCR accuracy
    /// depends on resolution, and a downscaled render loses exactly the small text —
    /// a key in a screenshot, digits on a card — that this app exists to find.
    ///
    /// `isNetworkAccessAllowed = false` is a hard requirement, not a tuning choice. An
    /// asset that lives only in iCloud Photos would otherwise be DOWNLOADED here, which
    /// would turn "nothing leaves your device" into surprise network traffic and
    /// potentially gigabytes of cellular data. Cloud-only assets therefore yield nil
    /// and are counted as not examined, which is the honest outcome.
    static func imageData(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isSynchronous = false
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .highQualityFormat
            options.version = .current
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }

    // MARK: - Pictures for a list

    /// A small square picture of a library photo, for a grid. `side` is in pixels.
    ///
    /// The app keeps no copy of a photo: a list that shows one asks the library for it
    /// by the identifier the scan recorded (`PHAsset.localIdentifier`), each time it
    /// draws it. nil when the library no longer hands it over: the photo was deleted
    /// since the scan, access was taken away, or its picture is not on this device.
    static func thumbnail(forAssetWithIdentifier identifier: String, side: CGFloat) async -> UIImage? {
        await picture(forAssetWithIdentifier: identifier,
                      targetSize: CGSize(width: side, height: side), contentMode: .aspectFill)
    }

    /// The photo itself, no larger than `maxSide` pixels on its longer side, for
    /// looking at one photo. nil in the same cases as `thumbnail`.
    static func picture(forAssetWithIdentifier identifier: String, maxSide: CGFloat) async -> UIImage? {
        await picture(forAssetWithIdentifier: identifier,
                      targetSize: CGSize(width: maxSide, height: maxSide), contentMode: .aspectFit)
    }

    /// `isNetworkAccessAllowed = false` for the reason `imageData` gives: nothing is
    /// downloaded. A photo in a list was read from this device during the scan, so its
    /// picture is normally here; if it has since been moved to iCloud only, the answer
    /// is nil and the list says the photo is not available.
    ///
    /// `.highQualityFormat` asks for one answer. The default mode can call back twice
    /// (a rough picture, then the real one), and a continuation may be resumed once
    /// only, so the answer is also passed through `ResumeOnce`.
    private static func picture(forAssetWithIdentifier identifier: String, targetSize: CGSize,
                                contentMode: PHImageContentMode) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
            .firstObject else { return nil }
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isSynchronous = false
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            let once = ResumeOnce()
            PHImageManager.default().requestImage(for: asset, targetSize: targetSize,
                                                  contentMode: contentMode,
                                                  options: options) { image, _ in
                if once.claim() { continuation.resume(returning: image) }
            }
        }
    }

    /// Lets one caller through, for a callback that could arrive more than once.
    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if claimed { return false }
            claimed = true
            return true
        }
    }
}
#endif
