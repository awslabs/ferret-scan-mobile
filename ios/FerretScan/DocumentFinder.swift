// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Mobile // the gomobile-generated framework (MobileFindDocuments)

/// One scannable document returned by the Go finder.
struct FoundDocument: Identifiable, Hashable {
    let path: String
    let name: String
    let ext: String
    let size: Int64
    let sizeHuman: String
    /// Last-modified time, seconds since the Unix epoch; 0 when the source did not report
    /// one (photo rows have no filesystem mtime).
    ///
    /// Carried for a consumer that wants "has this changed since I last looked" without
    /// reading the file. Unused by the current UI — see the facade's `modTimeUnix` for why
    /// it is produced now rather than added later.
    var modTimeUnix: Int64 = 0

    var id: String { path }

    /// SF Symbol chosen from the file extension, for a friendly list.
    ///
    /// Photo-library rows come from the device scan with a synthetic `photo:<hash>` path
    /// and NO extension, so this fell through to "doc" and a camera-roll screenshot was
    /// drawn with a document icon. Checked on the PATH first, because the extension is the
    /// one thing those rows do not have.
    var iconName: String {
        if path.hasPrefix("photo:") { return "photo" }
        switch ext.lowercased() {
        case ".pdf": return "doc.richtext"
        // The ODF TEMPLATE extensions (.ott/.ots/.otp) sit beside their document
        // counterparts because engine v2.4.3 started accepting them, and the finder
        // takes its scannable set from the engine gate rather than a list here — so
        // they began appearing in file lists on their own, drawn with the generic
        // "doc" icon. A template is where a form with real data in it tends to be
        // saved, so it is worth naming rather than leaving as an unknown.
        case ".doc", ".docx", ".odt", ".ott", ".rtf": return "doc.text"
        case ".xls", ".xlsx", ".ods", ".ots", ".csv", ".tsv": return "tablecells"
        case ".ppt", ".pptx", ".odp", ".otp": return "rectangle.on.rectangle"
        // .svg joined the scannable set when engine v2.5.0 learned to extract an
        // SVG's prose (upstream #573) — same silent arrival as the ODF templates.
        // .heic, .heif and .avif joined it with engine v2.8.0, which reads the Exif and
        // XMP in them (upstream #1158). The first two were already listed here; .avif
        // was not.
        case ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".tif", ".tiff",
             ".heic", ".heif", ".avif", ".webp", ".cr2", ".nef", ".arw", ".raw", ".svg":
            return "photo"
        case ".mp3", ".wav", ".flac", ".aac", ".m4a", ".ogg", ".opus", ".wma":
            return "waveform"
        case ".json", ".jsonl", ".ndjson", ".yaml", ".yml", ".toml",
             ".xml", ".ini", ".conf", ".config", ".env":
            return "curlybraces"
        case ".go", ".py", ".js", ".ts", ".java", ".c", ".cpp", ".h",
             ".rb", ".rs", ".cs", ".php", ".sh", ".sql":
            return "chevron.left.forwardslash.chevron.right"
        default: return "doc"
        }
    }
}

/// One regular file the engine cannot scan, and the reason why.
struct SkippedFile: Identifiable, Hashable {
    let path: String
    let name: String
    let ext: String
    let size: Int64
    let sizeHuman: String
    let reason: String

    var id: String { path }

    var iconName: String {
        switch ext.lowercased() {
        case ".zip", ".tar", ".gz", ".7z", ".rar", ".dmg", ".iso": return "archivebox"
        case ".mp4", ".mov", ".avi", ".mkv", ".flv", ".webm", ".wmv": return "film"
        case ".app", ".exe", ".bin", ".dll", ".so": return "gearshape.2"
        default: return "doc.badge.ellipsis"
        }
    }
}

/// Result of a finder run: the documents plus scan summary counts.
struct FindResult {
    var documents: [FoundDocument] = []
    var skippedFiles: [SkippedFile] = []
    var totalFiles: Int = 0
    var skipped: Int = 0
    var fatalError: String? = nil
    /// The facade capped a list (documents, skipped files or errors), so `documents`
    /// does NOT hold every scannable file in the folder. `totalFiles` and `skipped`
    /// stay exact. A truncated listing must never be presented as a full scan.
    var truncated: Bool = false

    /// Scannable files the facade counted but did not list, so they will not be
    /// scanned. Zero when not truncated, or when only the skipped/error lists were cut.
    var unlistedFiles: Int {
        guard truncated else { return 0 }
        return max(0, totalFiles - skipped - documents.count)
    }
}

/// Swift-side facade over the Go `MobileFindDocuments` function.
///
/// The Go side is pure logic: given a directory path it decides which files
/// ferret-scan can scan. WHICH folder to hand it (via the security-scoped URL
/// from the folder picker) and any file deletion are Swift/sandbox concerns and
/// live in the app, not in Go.
enum DocumentFinder {

    /// Walk `folder` and return the scannable documents ferret-scan recognizes.
    ///
    /// `folder` is expected to be a security-scoped URL obtained from the folder
    /// picker; the caller is responsible for start/stopAccessingSecurityScopedResource.
    ///
    /// `onProgress`, when given, hears the walk's running counts (every regular file
    /// looked at so far, and how many of those are scannable) while this call is still
    /// running, and the final counts once before it returns. It is called on the
    /// engine's thread, not the caller's (hence `@Sendable`), one call at a time, and
    /// the walk waits for it: do no more than store the numbers. The result is the
    /// same with or without it.
    static func find(in folder: URL, recursive: Bool, includeHidden: Bool = false,
                     onProgress: (@Sendable (_ filesSeen: Int, _ documents: Int) -> Void)? = nil) -> FindResult {
        let req: [String: Any] = [
            "root": folder.path,
            "recursive": recursive,
            "includeHidden": includeHidden,
        ]
        guard let reqData = try? JSONSerialization.data(withJSONObject: req),
              let reqJSON = String(data: reqData, encoding: .utf8) else {
            return FindResult(fatalError: "Could not encode request.")
        }

        // Cross the language boundary. The engine call never throws; errors
        // come back inside the JSON response. Routed through the stdout guard
        // like every engine call (threat-model I-9 — real on desktop).
        let respJSON: String
        if let onProgress {
            let listener = FindProgressRelay(onProgress)
            respJSON = EngineStdoutGuard.run { MobileFindDocumentsWithProgress(reqJSON, listener) }
        } else {
            respJSON = EngineStdoutGuard.run { MobileFindDocuments(reqJSON) }
        }
        return decode(respJSON)
    }

    /// Hands the engine's running counts to a Swift closure. gomobile binds the Go
    /// interface `FindProgressListener` as an Objective-C protocol, which Swift names
    /// with a `Protocol` suffix because the framework also has a class of that name.
    private final class FindProgressRelay: NSObject, MobileFindProgressListenerProtocol {
        private let report: @Sendable (Int, Int) -> Void

        init(_ report: @escaping @Sendable (Int, Int) -> Void) {
            self.report = report
            super.init()
        }

        func onFindProgress(_ filesSeen: Int, documents: Int) {
            report(filesSeen, documents)
        }
    }

    /// Internal rather than private only so DocumentFinderTests can feed it a
    /// truncated response without creating 50,000 files. Call `find`.
    static func decode(_ json: String) -> FindResult {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return FindResult(fatalError: "Could not decode finder response.")
        }

        var result = FindResult()
        result.totalFiles = obj["totalFiles"] as? Int ?? 0
        result.skipped = obj["skipped"] as? Int ?? 0
        if let e = obj["error"] as? String, !e.isEmpty { result.fatalError = e }
        result.truncated = obj["truncated"] as? Bool ?? false

        // `name` is the ONE untrusted string here — it comes from whoever wrote the
        // file, and every screen renders it. `.displaySafe` strips bidi/zero-width
        // spoofing at this boundary so no downstream view has to remember to.
        // `path` is deliberately left raw: it is a filesystem key (dictionary
        // lookups, scan targets), not display text.
        if let docs = obj["documents"] as? [[String: Any]] {
            result.documents = docs.map { d in
                FoundDocument(
                    path: d["path"] as? String ?? "",
                    name: (d["name"] as? String ?? "").displaySafe,
                    ext: d["ext"] as? String ?? "",
                    size: (d["size"] as? NSNumber)?.int64Value ?? 0,
                    sizeHuman: d["sizeHuman"] as? String ?? "",
                    modTimeUnix: (d["modTimeUnix"] as? NSNumber)?.int64Value ?? 0
                )
            }
        }
        if let skipped = obj["skippedFiles"] as? [[String: Any]] {
            result.skippedFiles = skipped.map { s in
                SkippedFile(
                    path: s["path"] as? String ?? "",
                    name: (s["name"] as? String ?? "").displaySafe,
                    ext: s["ext"] as? String ?? "",
                    size: (s["size"] as? NSNumber)?.int64Value ?? 0,
                    sizeHuman: s["sizeHuman"] as? String ?? "",
                    reason: s["reason"] as? String ?? "Unsupported"
                )
            }
        }
        return result
    }
}
