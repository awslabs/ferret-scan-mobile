// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A cancellable subscription handed out by `AppLifecycle`. Wraps whatever the
/// platform trigger actually is (a NotificationCenter observer, a distributed
/// notification, a DispatchSource) behind one thread-safe `cancel()`, so owners
/// can release their observers from a nonisolated `deinit` exactly as they did
/// with raw `NSObjectProtocol` tokens.
final class LifecycleToken {
    private let onCancel: () -> Void
    init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    func cancel() { onCancel() }
}

/// The platform seam for the app's privacy lifecycle (SPEC §7.2). The INVARIANTS
/// are identical on both OSes — revealed values never survive the app leaving
/// the foreground; scan-content caches are wiped when the app stops being used —
/// but the OS events that mean "now" differ, so every consumer (ScanViewModel,
/// PhotoOCRScanner, PhotoScanCache, AIVerdictCache) subscribes through here
/// instead of naming UIApplication notifications directly.
///
/// iOS: the triggers are byte-identical to the previous direct registrations
/// (`SceneActiveMemoryWarningTests` pins them — the tests post the same
/// UIApplication notifications this seam subscribes to).
///
/// macOS: there is no app-switcher snapshot or scenePhase backgrounding, so the
/// re-derived trigger set (docs/macos-design.md §5.1) is: app deactivate
/// (another app came forward — losing key between our own windows does NOT
/// re-mask), screen lock, screensaver start, system sleep, and memory pressure.
/// `com.apple.screenIsLocked` is an undocumented distributed notification, so
/// screensaver + sleep are deliberately also observed as fallbacks.
enum AppLifecycle {

    /// Subscribe to "re-mask revealed values NOW" triggers. The handler runs on
    /// the main actor. Callers keep the tokens and `cancel()` them in deinit.
    ///
    /// This is the BROAD privacy set — everything that means "revealed values
    /// should not be on screen right now". It is deliberately SEPARATE from
    /// `observeSceneInactive` below: masking is safe to over-trigger (worst case
    /// the user re-reveals), but clearing the reveal-persist FLAG is not, because
    /// the flag needs a paired restorer or Reveal wedges off for the session.
    static func observeMaskTriggers(_ handler: @escaping @MainActor () -> Void) -> [LifecycleToken] {
        var tokens: [LifecycleToken] = []
        #if canImport(UIKit)
        for name in [UIApplication.willResignActiveNotification,
                     UIApplication.didReceiveMemoryWarningNotification] {
            tokens.append(observe(center: .default, name: name, handler))
        }
        #elseif canImport(AppKit)
        // Another app became active. Fires BEFORE the user can interact
        // elsewhere, the closest analog of iOS's pre-snapshot willResignActive.
        tokens.append(observe(center: .default,
                              name: NSApplication.didResignActiveNotification, handler))
        // Screen lock (undocumented but long-stable) + screensaver as fallback.
        tokens.append(observeDistributed(name: "com.apple.screenIsLocked", handler))
        tokens.append(observeDistributed(name: "com.apple.screensaver.didstart", handler))
        // System sleep (lid close / idle sleep).
        tokens.append(observe(center: NSWorkspace.shared.notificationCenter,
                              name: NSWorkspace.willSleepNotification, handler))
        tokens.append(memoryPressure(handler))
        #endif
        return tokens
    }

    /// Subscribe to "the app genuinely left the foreground" — the ONLY events
    /// that should clear the reveal-persist guard (`sceneActive = false`), so an
    /// async reveal landing while suspended is dropped. Each is paired 1:1 with a
    /// restorer in `observeSceneActive`, so the flag can never wedge `false`:
    ///
    ///   iOS: willResignActive + memoryWarning ↔ didBecomeActive. (Preserves the
    ///   exact shipped behavior — a memory warning clears, and the app posts
    ///   didBecomeActive on its next activation cycle; pinned by
    ///   SceneActiveMemoryWarningTests.)
    ///
    ///   macOS: didResignActive ↔ didBecomeActive, and willSleep ↔ didWake — the
    ///   two genuine-suspension events that HAVE documented, reliably-paired
    ///   restorers. Screen lock / screensaver / memory pressure deliberately do
    ///   NOT clear the flag (they still MASK via observeMaskTriggers): they have
    ///   no clean restorer, and a locked-but-frontmost app is the macOS analog of
    ///   iOS foreground, not background — so clearing here is what stuck Reveal
    ///   off for the session (the bug this split fixes).
    static func observeSceneInactive(_ handler: @escaping @MainActor () -> Void) -> [LifecycleToken] {
        #if canImport(UIKit)
        return [UIApplication.willResignActiveNotification,
                UIApplication.didReceiveMemoryWarningNotification]
            .map { observe(center: .default, name: $0, handler) }
        #else
        return [
            observe(center: .default, name: NSApplication.didResignActiveNotification, handler),
            observe(center: NSWorkspace.shared.notificationCenter,
                    name: NSWorkspace.willSleepNotification, handler),
        ]
        #endif
    }

    /// Subscribe to "the app is active again". Restores the reveal-persist flag
    /// ONLY — a handler here must never un-mask anything (the privacy contract:
    /// values stay masked until the user explicitly re-reveals). Covers every
    /// clearer in `observeSceneInactive`: iOS didBecomeActive; macOS
    /// didBecomeActive (deactivate) + didWake (sleep).
    static func observeSceneActive(_ handler: @escaping @MainActor () -> Void) -> [LifecycleToken] {
        #if canImport(UIKit)
        return [observe(center: .default, name: UIApplication.didBecomeActiveNotification, handler)]
        #else
        return [
            observe(center: .default, name: NSApplication.didBecomeActiveNotification, handler),
            observe(center: NSWorkspace.shared.notificationCenter,
                    name: NSWorkspace.didWakeNotification, handler),
        ]
        #endif
    }

    /// Subscribe to cache-wipe triggers for scan-derived content caches (OCR
    /// text, AI verdicts). Slightly laxer than the mask triggers — a cache is
    /// useful across brief app switches — but still wiped whenever the app
    /// stops being used or memory is tight.
    static func observeCacheWipeTriggers(_ handler: @escaping @MainActor () -> Void) -> [LifecycleToken] {
        var tokens: [LifecycleToken] = []
        #if canImport(UIKit)
        for name in [UIApplication.didEnterBackgroundNotification,
                     UIApplication.didReceiveMemoryWarningNotification] {
            tokens.append(observe(center: .default, name: name, handler))
        }
        #elseif canImport(AppKit)
        tokens.append(observe(center: .default, name: NSApplication.didHideNotification, handler))
        tokens.append(observeDistributed(name: "com.apple.screenIsLocked", handler))
        tokens.append(observeDistributed(name: "com.apple.screensaver.didstart", handler))
        tokens.append(observe(center: NSWorkspace.shared.notificationCenter,
                              name: NSWorkspace.willSleepNotification, handler))
        tokens.append(memoryPressure(handler))
        #endif
        return tokens
    }

    // MARK: - Plumbing

    private static func observe(center: NotificationCenter, name: Notification.Name,
                                _ handler: @escaping @MainActor () -> Void) -> LifecycleToken {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
        return LifecycleToken { center.removeObserver(token) }
    }

    #if canImport(AppKit)
    private static func observeDistributed(name: String,
                                           _ handler: @escaping @MainActor () -> Void) -> LifecycleToken {
        let center = DistributedNotificationCenter.default()
        let token = center.addObserver(forName: Notification.Name(name), object: nil,
                                       queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
        return LifecycleToken { center.removeObserver(token) }
    }

    /// AppKit has no `didReceiveMemoryWarning`; a DispatchSource memory-pressure
    /// monitor is the macOS analog for the cache/mask wipe triggers.
    private static func memoryPressure(_ handler: @escaping @MainActor () -> Void) -> LifecycleToken {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical],
                                                             queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { handler() } }
        source.resume()
        return LifecycleToken { source.cancel() }
    }
    #endif
}
