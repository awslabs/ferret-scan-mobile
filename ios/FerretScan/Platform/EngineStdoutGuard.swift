// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Ship gate for threat-model I-9 (docs/macos-design.md §5.5, docs/threat-model.md).
///
/// The engine logs a failed media/EXIF extraction with a message that embeds the
/// FULL FILE PATH — and a filename can itself carry PII (a real corpus file is
/// named `c1-SSN-449-87-4100.jpg`). It bypasses the
/// `ScanConfig.LogWriter = io.Discard` the facade sets precisely to keep payloads
/// out of logs. Measured inert on iOS — a gomobile framework's stdout/stderr are
/// not wired into the unified log — but REAL on macOS, where those fds can be a
/// terminal, a CI log, or a parent process. Any folder containing one corrupt
/// image hits it.
///
/// BOTH fds must be redirected, because the write MOVED. Up to
/// v2.3.1-0.20260812030445 it was `fmt.Printf` — stdout, which is all this guard
/// used to cover. v2.3.2 changed it to `fmt.Fprintf(os.Stderr, ...)`
/// (`internal/preprocessors/error_handling.go:321`) so that `--format json`
/// stdout stayed valid JSON. That is a good upstream fix for CLI consumers, but
/// it relocated the leak straight out from under a stdout-only redirect: the
/// engine bump silently un-mitigated I-9. Guarding one fd is therefore not
/// enough — a future release could move it back, and either way the message is
/// still emitted.
///
/// Mitigation: every call into the Mobile framework is funneled through
/// `run(_:)`. On macOS it acquires a serial queue (the fd redirect is
/// PROCESS-GLOBAL, so engine calls must not interleave with each other or the
/// redirect), points fd 1 AND fd 2 at /dev/null for the duration, and restores
/// both after. Swift `os_log`/unified-log output does not ride either fd and is
/// unaffected; a `print(...)`/`FileHandle.standardError` write that races an
/// engine call is swallowed — acceptable for a GUI app. On iOS this is a direct
/// passthrough (no queue, no redirect), preserving the shipped behavior exactly.
///
/// Remove a redirect only when the engine honors `LogWriter` on this path — and
/// keep the corrupt-EXIF regression tests (one per fd) either way.
enum EngineStdoutGuard {
    #if os(macOS)
    private static let queue = DispatchQueue(label: "com.awslabs.ferretscan.engine-stdout-guard")

    static func run<T>(_ body: () -> T) -> T {
        queue.sync {
            // Flush buffered stdio so pre-call output isn't dragged into the
            // redirect window (Go writes the fds directly; Swift print is buffered).
            fflush(stdout)
            fflush(stderr)
            // Fail SAFE: only redirect an fd if we captured a copy to restore
            // afterward. If dup() fails (fd exhaustion), skipping the redirect
            // leaves that fd working (a possible one-time leak) rather than
            // pointing it at /dev/null with no way back (silencing it for the
            // whole process). The redirect is defense-in-depth over the real fix
            // (upstream honoring LogWriter), so degrading to "no redirect" is
            // correct. Each fd is handled independently, so exhaustion part-way
            // through still restores whatever was captured.
            let savedOut = dup(STDOUT_FILENO)
            let savedErr = dup(STDERR_FILENO)
            let devnull = open("/dev/null", O_WRONLY)
            guard devnull >= 0 else {
                if savedOut >= 0 { close(savedOut) }
                if savedErr >= 0 { close(savedErr) }
                return body()
            }
            if savedOut >= 0 { dup2(devnull, STDOUT_FILENO) }
            if savedErr >= 0 { dup2(devnull, STDERR_FILENO) }
            close(devnull)
            defer {
                fflush(stdout)
                fflush(stderr)
                if savedOut >= 0 { dup2(savedOut, STDOUT_FILENO); close(savedOut) }
                if savedErr >= 0 { dup2(savedErr, STDERR_FILENO); close(savedErr) }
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
