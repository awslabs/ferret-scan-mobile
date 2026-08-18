// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Ship gate for threat-model I-9 (docs/macos-design.md §5.5, docs/threat-model.md).
///
/// The pinned engine has an upstream defect: a failed media/EXIF extraction ends
/// in a bare `fmt.Printf` to stdout that embeds the FULL FILE PATH — bypassing
/// the `ScanConfig.LogWriter = io.Discard` the facade sets precisely to keep
/// payloads out of logs (`internal/preprocessors/error_handling.go:309`,
/// unfixed upstream; the pin is blocked at v2.3.0 so the one-line LogWriter fix
/// needs a requested backport). Measured inert on iOS — a gomobile framework's
/// stdout is not wired into the unified log — but REAL on macOS, where fd 1 can
/// be a terminal, a CI log, or a parent process. Any folder containing one
/// corrupt image hits it.
///
/// Mitigation: every call into the Mobile framework is funneled through
/// `run(_:)`. On macOS it acquires a serial queue (the fd redirect is
/// PROCESS-GLOBAL, so engine calls must not interleave with each other or the
/// redirect), points fd 1 at /dev/null for the duration, and restores it after.
/// Swift `os_log`/unified-log output does not ride fd 1 and is unaffected; a
/// `print(...)` that races an engine call is swallowed — acceptable for a GUI
/// app. On iOS this is a direct passthrough (no queue, no redirect), preserving
/// the shipped behavior exactly.
///
/// Remove the redirect only when the engine pin advances to a release whose
/// LogWriter is honored on this path — and keep the corrupt-EXIF regression
/// test either way.
enum EngineStdoutGuard {
    #if os(macOS)
    private static let queue = DispatchQueue(label: "com.awslabs.ferretscan.engine-stdout-guard")

    static func run<T>(_ body: () -> T) -> T {
        queue.sync {
            // Flush buffered stdio so pre-call output isn't dragged into the
            // redirect window (Go writes fd 1 directly; Swift print is buffered).
            fflush(stdout)
            // Fail SAFE: only redirect if we captured a copy of fd 1 to restore
            // afterward. If dup() fails (fd exhaustion), skipping the redirect
            // leaves stdout working (a possible one-time leak) rather than
            // pointing fd 1 at /dev/null with no way back (silencing stdout for
            // the whole process). The redirect is defense-in-depth over the real
            // fix (upstream LogWriter), so degrading to "no redirect" is correct.
            let saved = dup(STDOUT_FILENO)
            guard saved >= 0 else { return body() }
            let devnull = open("/dev/null", O_WRONLY)
            guard devnull >= 0 else { close(saved); return body() }
            dup2(devnull, STDOUT_FILENO)
            close(devnull)
            defer {
                fflush(stdout)
                dup2(saved, STDOUT_FILENO)
                close(saved)
            }
            return body()
        }
    }
    #else
    /// iOS: gomobile stdout goes nowhere (measured — see docs/backlog.md I-9
    /// re-ranking); keep the shipped call path untouched.
    @inline(__always)
    static func run<T>(_ body: () -> T) -> T { body() }
    #endif
}
