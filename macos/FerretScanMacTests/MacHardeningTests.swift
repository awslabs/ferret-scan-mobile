// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Pins the two macOS hardening seams: scratch-file POSIX permissions (the
/// enforceable at-rest primitive on macOS — docs/macos-design.md §5.4) and the
/// EngineStdoutGuard fd-1 redirect (ship gate for threat-model I-9 — §5.5).
final class MacHardeningTests: XCTestCase {

    // MARK: - FileProtection (POSIX fork)

    func testHardenSetsOwnerOnlyPermissions() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("harden-test-\(UUID().uuidString)",
                                                               isDirectory: true)
        let file = dir.appendingPathComponent("scratch.txt")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try "plaintext".write(to: file, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: dir) }

        FileProtection.harden(directory: dir, file: file)

        let dirPerms = try XCTUnwrap(
            (try fm.attributesOfItem(atPath: dir.path)[.posixPermissions]) as? Int)
        let filePerms = try XCTUnwrap(
            (try fm.attributesOfItem(atPath: file.path)[.posixPermissions]) as? Int)
        XCTAssertEqual(dirPerms, 0o700, "scratch dirs must be owner-only (0700)")
        XCTAssertEqual(filePerms, 0o600, "scratch files must be owner-only (0600)")
    }

    func testHardenPersistentSetsOwnerOnlyFilePermissions() throws {
        let fm = FileManager.default
        let file = fm.temporaryDirectory.appendingPathComponent("persist-\(UUID().uuidString).json")
        try "{}".write(to: file, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: file) }

        FileProtection.hardenPersistent(file: file)

        let perms = try XCTUnwrap(
            (try fm.attributesOfItem(atPath: file.path)[.posixPermissions]) as? Int)
        XCTAssertEqual(perms, 0o600, "persistent stores (scan history) must be owner-only")
    }

    // MARK: - Sandbox scratch-dir fix (embedded-media metadata)

    /// The sandboxed-macOS embedded-media fix (docs/backlog.md, macos-design §5.4):
    /// the engine extracts embedded images to `os.CreateTemp("")`, and under the
    /// App Sandbox the gomobile Go runtime had snapshotted a pre-sandbox $TMPDIR
    /// the sandbox denied — silently dropping those findings. `configureScratchDir`
    /// redirects the engine (via os.Setenv) to the app's temp, which MUST be
    /// writable in whatever sandbox mode this build runs. CI-safe invariant;
    /// RealDocScanTests is the end-to-end guard on the real embedded-image docx.
    func testConfiguredScratchDirIsWritableInThisSandboxMode() throws {
        Scanner.configureScratchDir()
        let tmp = FileManager.default.temporaryDirectory
        let probe = tmp.appendingPathComponent("scratch-probe-\(UUID().uuidString).txt")
        XCTAssertNoThrow(
            try "x".write(to: probe, atomically: true, encoding: .utf8),
            "the temp dir handed to the engine must be writable — sandboxed (container tmp) "
            + "or not (per-user temp); this is the path os.CreateTemp resolves to after the fix")
        try? FileManager.default.removeItem(at: probe)
    }

    // MARK: - EngineStdoutGuard (I-9 ship gate)

    /// The acceptance test from the design (§5.5): scan a corrupt-EXIF image —
    /// the exact input class that trips the upstream engine's bare
    /// `fmt.Printf(fullPath)` — while capturing fd 1, and assert nothing
    /// (in particular the marker filename) reached stdout. Remove the redirect
    /// only when the engine pin carries the upstream LogWriter fix — and keep
    /// this test either way.
    func testCorruptImageScanLeaksNothingToStdout() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("stdout-canary-\(UUID().uuidString)",
                                                               isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        // A JPEG whose EXIF (APP1) segment is deliberately garbage — media
        // extraction fails, which is the leak's trigger. The filename carries
        // the marker an actual leak would print (the message embeds the path).
        let marker = "stdout-canary-SSN-449-87-4100"
        let jpg = dir.appendingPathComponent("\(marker).jpg")
        // The trigger, established by probing the engine directly (see
        // mobile-shared/leak_surface_test.go): an image EXTENSION over non-image
        // CONTENT. A merely corrupt EXIF/APP1 segment — what this fixture used to
        // be — stopped producing the message, which had quietly turned BOTH I-9
        // canaries into tests that could never fail.
        try Data("not a jpeg at all, just text".utf8).write(to: jpg)

        let captured = captureStdout {
            _ = Scanner.scan(paths: [jpg.path])
        }

        XCTAssertFalse(captured.contains(marker),
                       "the engine's failed-extraction message must never reach fd 1 — "
                       + "it embeds the FULL FILE PATH (threat-model I-9). Captured: \(captured.prefix(300))")
        XCTAssertTrue(captured.isEmpty,
                      "no engine call should write anything to stdout; got: \(captured.prefix(300))")
    }

    /// The SAME acceptance test for fd 2. The engine moved this write from stdout
    /// (`fmt.Printf`) to stderr (`fmt.Fprintf(os.Stderr, ...)`) in v2.3.2 so that
    /// `--format json` stdout stays valid JSON — a good upstream fix that
    /// relocated the leak straight out from under a stdout-only redirect, silently
    /// un-mitigating I-9 on the engine bump. One canary per fd, so neither
    /// direction of a future move goes unnoticed.
    func testCorruptImageScanLeaksNothingToStderr() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("stderr-canary-\(UUID().uuidString)",
                                                               isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let marker = "stderr-canary-SSN-449-87-4100"
        let jpg = dir.appendingPathComponent("\(marker).jpg")
        // The trigger, established by probing the engine directly (see
        // mobile-shared/leak_surface_test.go): an image EXTENSION over non-image
        // CONTENT. A merely corrupt EXIF/APP1 segment — what this fixture used to
        // be — stopped producing the message, which had quietly turned BOTH I-9
        // canaries into tests that could never fail.
        try Data("not a jpeg at all, just text".utf8).write(to: jpg)

        let captured = captureStderr {
            _ = Scanner.scan(paths: [jpg.path])
        }

        XCTAssertFalse(captured.contains(marker),
                       "the engine's failed-extraction message must never reach fd 2 either — "
                       + "it embeds the FULL FILE PATH, and a filename can itself be PII "
                       + "(threat-model I-9). Captured: \(captured.prefix(300))")
    }

    /// Redirect fd 2 into a pipe for the duration of `body`. Mirrors captureStdout.
    private func captureStderr(_ body: () -> Void) -> String {
        fflush(stderr)
        let pipe = Pipe()
        let saved = dup(STDERR_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
        body()
        fflush(stderr)
        dup2(saved, STDERR_FILENO)
        close(saved)
        pipe.fileHandleForWriting.closeFile()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Redirect fd 1 into a pipe for the duration of `body` and return whatever
    /// was written. The EngineStdoutGuard's own devnull redirect happens INSIDE
    /// this capture, so a working guard yields an empty capture and a broken
    /// one yields the leak.
    private func captureStdout(_ body: () -> Void) -> String {
        fflush(stdout)
        let pipe = Pipe()
        let saved = dup(STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        body()
        fflush(stdout)
        dup2(saved, STDOUT_FILENO)
        close(saved)
        pipe.fileHandleForWriting.closeFile()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
