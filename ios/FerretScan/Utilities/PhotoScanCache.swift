// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Session cache for photo OCR text, keyed by a hash of the image bytes —
/// Vision OCR is the slow step (seconds per image), so re-scanning the same
/// photos skips straight to the engine. An empty cached string records "no
/// text found" so textless photos also skip re-OCR. Content-keyed: an edited
/// photo has different bytes → different hash → fresh OCR.
///
/// SECURITY: OCR text is scan content, so the cache is **in-memory only, never
/// persisted**, wiped when the app leaves the foreground (matching the
/// revealed-value posture) and on memory pressure, and size-capped.
///
/// SCOPE OF THAT WIPE — read this before relying on it: `wipe()` empties THIS
/// dictionary. It does not reach the same text held per-photo in
/// `PhotoResult.ocrText`, which is deliberately retained across backgrounding so
/// Rescan and Reveal stay deterministic (see `PhotoOCRScanner.maskAll`). So
/// "OCR text is gone when the app backgrounds" is NOT true of the app as a whole,
/// only of this cache.
/// (AI verdicts are cached separately and surface-agnostically — see
/// `AIVerdictCache` / `CachingVerifier`.)
@MainActor
final class PhotoScanCache {
    static let shared = PhotoScanCache()

    private var ocrText: [String: String] = [:]      // image-bytes hash → OCR text
    private var ocrOrder: [String] = []              // insertion order for eviction
    private let maxOCREntries = 100

    /// Held for the singleton's lifetime (never cancelled — the cache lives as
    /// long as the process).
    private var lifecycleObservers: [LifecycleToken] = []

    init() {
        // Wipe when the app leaves the foreground — same lifetime class as
        // revealed values — and under memory pressure. Triggers come from the
        // AppLifecycle platform seam (iOS: didEnterBackground + memory warning,
        // unchanged; macOS: app hide, screen lock, sleep, memory pressure).
        lifecycleObservers = AppLifecycle.observeCacheWipeTriggers {
            PhotoScanCache.shared.wipe()
        }
    }

    func ocrText(forImageHash hash: String) -> String? { ocrText[hash] }

    func storeOCRText(_ text: String, forImageHash hash: String) {
        if ocrText[hash] == nil {
            ocrOrder.append(hash)
            // Evict oldest entries past the cap.
            while ocrOrder.count > maxOCREntries {
                ocrText[ocrOrder.removeFirst()] = nil
            }
        }
        ocrText[hash] = text
    }

    /// Drop everything (background, memory pressure, tests).
    func wipe() {
        ocrText = [:]
        ocrOrder = []
    }

    /// Deterministic FNV-1a 64 content hash for image bytes (fast; ~ms for a
    /// multi-MB photo, vs seconds for the Vision OCR pass it lets us skip).
    nonisolated static func imageHash(_ data: Data) -> String {
        var h: UInt64 = 14695981039346656037
        for b in data { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }
}

/// Session cache for AI second-opinion verdicts, keyed by
/// `FindingInput.contentKey` — a hash of everything the model would see — so it
/// is SURFACE-AGNOSTIC: folder scans, photo scans, and any future scan type
/// (clipboard, contacts, photo library) share it transparently via
/// `CachingVerifier`, and a hit can never be stale (changed content ⇒ changed
/// key). An actor (not @MainActor) because verifiers run off the main actor.
///
/// SECURITY: verdicts describe revealed values, so the cache is **in-memory
/// only, never persisted**, wiped when the app leaves the foreground and on
/// memory pressure, and size-capped.
actor AIVerdictCache {
    static let shared = AIVerdictCache()

    private var verdicts: [String: AIVerdict] = [:]
    private let maxEntries = 2000

    /// Retains the singleton's lifecycle observers for the process lifetime
    /// (the macOS memory-pressure trigger is a DispatchSource that must stay
    /// referenced to keep firing). Main-actor because registration is.
    @MainActor private static var lifecycleObservers: [LifecycleToken] = []

    init() {
        // Register wipe-on-background/memory-pressure via the AppLifecycle
        // platform seam. Observers hop from the main actor into this actor.
        Task { @MainActor in
            Self.lifecycleObservers = AppLifecycle.observeCacheWipeTriggers {
                Task { await AIVerdictCache.shared.wipe() }
            }
        }
    }

    func verdict(forKey key: String) -> AIVerdict? { verdicts[key] }

    func store(_ verdict: AIVerdict, forKey key: String) {
        // Simple hard cap — verdicts are tiny; on overflow drop everything
        // (cheap, and the model can always be re-run).
        if verdicts.count >= maxEntries { verdicts = [:] }
        verdicts[key] = verdict
    }

    /// Drop everything (background, memory pressure, tests).
    func wipe() {
        verdicts = [:]
    }
}
