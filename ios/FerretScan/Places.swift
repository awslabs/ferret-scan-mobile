// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation
#if canImport(UIKit)
import UIKit
#endif

// Places: the folders Ferret Scan may look at, each allowed once by the user, kept,
// and re-asked only when the access goes away (issue #78).
//
// WHAT A PLACE IS NOT: something the app found by itself. Apple gives an app no way to
// read Downloads, iCloud Drive, Desktop or Documents without the user confirming that
// folder once: on iOS in the document picker, which returns a security-scoped URL
// (developer.apple.com/documentation/uikit/providing-access-to-directories); on a
// sandboxed Mac in the open panel, except Downloads, for which the App Sandbox has an
// entitlement and macOS asks its own Files and Folders question on first access
// (developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.app-sandbox,
// developer.apple.com/documentation/bundleresources/information-property-list/nsdownloadsfolderusagedescription).
// A place therefore records the grant the user gave and reports its state honestly:
// allowed, never set up, access lost (revoked in Settings / System Settings) or folder
// missing (deleted, moved, iCloud signed out). Apple's own words: the app "must be
// ready to handle failures when accessing a directory's content", because the user can
// revoke the grant in Settings > Privacy > Files and Folders at any time.
//
// This file is compiled into the iOS app and the Mac app (not the widget). Storage and
// the ScanSettings API live in ScanSettings.swift; the types and the status engine are
// here so they can be unit-tested without a view.

/// The places offered on this platform, plus "another folder" the user chose.
enum PlaceKind: String, Codable, CaseIterable {
    /// iOS only. Not a folder: its status comes from PhotoLibraryAccess, and the iOS
    /// UI composes its row. Listed here so the setup list has one ordered source.
    case photos
    case downloads
    case iCloudDrive
    /// iOS: the Files app's "On My iPhone" / "On My iPad" (the local file provider).
    case onMyDevice
    /// macOS only.
    case desktop
    /// macOS only.
    case documents
    /// A folder the user picked that is none of the above.
    case custom

    /// The places offered on this platform, in the order the setup list shows them.
    static var offered: [PlaceKind] {
        #if os(macOS)
        return [.downloads, .desktop, .documents, .iCloudDrive]
        #else
        return [.photos, .downloads, .iCloudDrive, .onMyDevice]
        #endif
    }

    /// Everything except Photos is a folder grant.
    var isFolder: Bool { self != .photos }

    /// The name a person knows the place by.
    var title: String {
        switch self {
        case .photos: return "Photos"
        case .downloads: return "Downloads"
        case .iCloudDrive: return "iCloud Drive"
        case .onMyDevice: return "On My \(Self.deviceWord)"
        case .desktop: return "Desktop"
        case .documents: return "Documents"
        case .custom: return "Another folder"
        }
    }

    /// One plain-language line under the title.
    var detail: String {
        switch self {
        case .photos: return "Screenshots and photos of documents"
        case .downloads:
            #if os(macOS)
            return "Files saved from Safari and Mail. macOS asks you once."
            #else
            return "Files saved from Safari and Mail"
            #endif
        case .iCloudDrive: return "Your files and folders in iCloud"
        case .onMyDevice: return "Files stored only on this \(Self.deviceWord.lowercased())"
        case .desktop: return "Screenshots land here"
        case .documents: return "Your documents folder"
        case .custom: return "Pick any folder yourself"
        }
    }

    /// SF Symbol for the row.
    var icon: String {
        switch self {
        case .photos: return "photo.on.rectangle"
        case .downloads: return "arrow.down.circle"
        case .iCloudDrive: return "icloud"
        case .onMyDevice: return Self.deviceWord == "iPad" ? "ipad" : "iphone"
        case .desktop: return "desktopcomputer"
        case .documents: return "doc.text"
        case .custom: return "folder"
        }
    }

    /// Where the picker (iOS) or the open panel (macOS) should open for this place.
    /// A HINT, never a grant: Apple documents `directoryURL` as the picker "tries to
    /// start at the specified directory". nil when the place has no addressable path
    /// (the iOS local provider) or is not a folder.
    var startingURL: URL? {
        switch self {
        case .photos, .custom, .onMyDevice:
            return nil
        case .downloads:
            #if os(macOS)
            return Self.realHomeDirectory.appendingPathComponent("Downloads", isDirectory: true)
            #else
            return Self.cloudDocs.appendingPathComponent("Downloads", isDirectory: true)
            #endif
        case .iCloudDrive:
            return Self.cloudDocs
        case .desktop:
            #if os(macOS)
            return Self.realHomeDirectory.appendingPathComponent("Desktop", isDirectory: true)
            #else
            return nil
            #endif
        case .documents:
            #if os(macOS)
            return Self.realHomeDirectory.appendingPathComponent("Documents", isDirectory: true)
            #else
            return nil
            #endif
        }
    }

    /// Where to find it, said the way the Files app or the Finder says it. Shown with
    /// the Allow button, so a hint the picker cannot honor still leaves the user one
    /// navigation away rather than stuck.
    var hint: String {
        switch self {
        case .photos: return "Ferret Scan asks iOS for permission; you can change it in Settings."
        case .downloads:
            #if os(macOS)
            return "macOS asks whether Ferret Scan may read your Downloads folder. You can turn it off in System Settings > Privacy & Security > Files and Folders."
            #else
            return "Safari saves downloads to iCloud Drive > Downloads, or On My \(Self.deviceWord) > Downloads. Open the folder, then tap Open."
            #endif
        case .iCloudDrive:
            #if os(macOS)
            return "Click Allow with the iCloud Drive folder shown."
            #else
            return "Browse > iCloud Drive, then tap Open."
            #endif
        case .onMyDevice: return "Browse > On My \(Self.deviceWord), open the folder to scan, then tap Open."
        case .desktop, .documents: return "Click Allow with the folder shown. Nothing else is granted."
        case .custom:
            #if os(macOS)
            return "Choose the folder, then click Allow."
            #else
            return "Open the folder to scan, then tap Open."
            #endif
        }
    }

    /// The kind to record for a folder the user just granted. An exact match with a
    /// known location wins; otherwise the kind of the row the user tapped is trusted
    /// only when the picked folder is plausibly that place (its name says so, or the
    /// place has no knowable path at all); anything else is "another folder", so a
    /// row never claims a folder it does not stand for.
    static func infer(from url: URL, intended: PlaceKind? = nil) -> PlaceKind {
        if let known = knownKind(forPath: url.standardizedFileURL.path) { return known }
        guard let intended, intended.isFolder, intended != .custom else { return .custom }
        let name = url.lastPathComponent
        switch intended {
        case .onMyDevice: return .onMyDevice
        case .downloads where name == "Downloads": return .downloads
        case .desktop where name == "Desktop": return .desktop
        case .documents where name == "Documents": return .documents
        default: return .custom
        }
    }

    /// The offered kind whose known location is exactly `path`, if any.
    static func knownKind(forPath path: String) -> PlaceKind? {
        for kind in offered where kind.isFolder {
            if let expected = kind.startingURL?.standardizedFileURL.path, expected == path {
                return kind
            }
        }
        return nil
    }

    /// iCloud Drive's root as the Files app and the Finder show it. Not documented by
    /// Apple; used only as a starting hint and for recognising a picked folder.
    static var cloudDocs: URL {
        #if os(macOS)
        return realHomeDirectory
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        #else
        return URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs",
                   isDirectory: true)
        #endif
    }

    #if os(macOS)
    /// The user's real home folder. Inside the App Sandbox, `NSHomeDirectory()` and
    /// `FileManager.homeDirectoryForCurrentUser` name the app's container, so the
    /// Desktop, Documents and Downloads the user means come from the passwd entry.
    static var realHomeDirectory: URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
    #endif

    /// "iPhone" or "iPad", matching the Files app's "On My iPhone" / "On My iPad".
    static var deviceWord: String {
        #if canImport(UIKit)
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        return "Mac"
        #endif
    }
}

/// How a place was granted.
enum PlaceGrant: Codable, Equatable {
    /// A security-scoped bookmark from the document picker or the open panel.
    case bookmark(Data)
    /// A path the app may read through an App Sandbox entitlement (macOS Downloads).
    /// The grant itself lives in macOS's Files and Folders permission, not in the app.
    case entitledPath(String)
}

/// One stored grant.
struct PlaceRecord: Codable, Equatable {
    var kind: PlaceKind
    var grant: PlaceGrant
    /// The folder's name when it was granted, so a grant whose bookmark no longer
    /// resolves can still be named in the list.
    var name: String
    var addedAt: Date
}

/// What a place's grant is worth right now.
enum PlaceStatus: Equatable {
    /// The grant resolves and the folder can be read.
    case allowed
    /// Never granted.
    case notSetUp
    /// The grant resolves but reading is refused: revoked in Settings > Privacy &
    /// Security > Files and Folders (iOS), or turned off in System Settings (macOS
    /// Downloads). Allow again re-asks.
    case accessLost
    /// The grant no longer resolves: the folder was deleted or moved, or iCloud was
    /// signed out. Allow again re-asks.
    case folderMissing

    var needsAttention: Bool { self == .accessLost || self == .folderMissing }

    /// The short chip text.
    var label: String {
        switch self {
        case .allowed: return "Allowed"
        case .notSetUp: return "Not set up"
        case .accessLost: return "Access lost"
        case .folderMissing: return "Folder missing"
        }
    }
}

/// A place as the UI shows it: the kind, the folder it stands for when known, and its status.
struct ScanPlace: Identifiable, Equatable {
    let kind: PlaceKind
    /// The resolved folder, when the grant resolves (allowed or access lost); nil when
    /// never set up or the folder is missing.
    let url: URL?
    /// The place's title, or the chosen folder's name for another folder.
    let name: String
    let status: PlaceStatus
    /// When the grant was made; part of the identity of "another folder".
    let addedAt: Date?

    /// One row per offered kind; another folder is identified by its grant.
    var id: String {
        if kind == .custom {
            let stamp = addedAt.map { String(Int($0.timeIntervalSince1970)) } ?? "-"
            return "custom:\(name):\(stamp)"
        }
        return kind.rawValue
    }

    /// Where Allow again should open the picker or panel: the folder itself when it
    /// still resolves (access lost), else the place's usual location.
    var reaskURL: URL? { url ?? kind.startingURL }
}

/// Bookmark creation and resolution, platform-correct in one place.
enum PlaceGrantResolver {
    /// PLATFORM FORK: iOS bookmarks are implicitly security-scoped, so
    /// `.minimalBookmark` suffices; the macOS App Sandbox requires the bookmark to be
    /// CREATED with `.withSecurityScope` and RESOLVED with it, or the remembered folder
    /// grants no access across launches (docs/macos-design.md §2.2).
    static func bookmarkData(for url: URL) -> Data? {
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkCreationOptions = [.minimalBookmark]
        #endif
        return try? url.bookmarkData(options: options,
                                     includingResourceValuesForKeys: nil,
                                     relativeTo: nil)
    }

    static func resolve(_ data: Data, isStale: inout Bool) -> URL? {
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkResolutionOptions = []
        #endif
        return try? URL(resolvingBookmarkData: data, options: options,
                        relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    /// Two URLs name the same folder when their standardized paths match. Bookmark
    /// `Data` cannot be compared: two bookmarks for one folder differ byte for byte.
    static func sameFolder(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.path == b.standardizedFileURL.path
    }

    /// The folder a record stands for, without checking that it can be read.
    static func resolvedURL(of record: PlaceRecord) -> URL? {
        switch record.grant {
        case .bookmark(let data):
            var isStale = false
            return resolve(data, isStale: &isStale)
        case .entitledPath(let path):
            return URL(fileURLWithPath: path, isDirectory: true)
        }
    }
}

/// Turns a stored grant into a place with a status. Pure apart from the file reads.
enum PlaceStatusEngine {
    /// `probe` reads the folder's top level once to tell "allowed" from "access lost";
    /// without it a grant that resolves counts as allowed, which is what the cheap
    /// launch-time listing wants.
    static func place(for record: PlaceRecord, probe: Bool) -> ScanPlace {
        switch record.grant {
        case .bookmark(let data):
            var isStale = false
            guard let url = PlaceGrantResolver.resolve(data, isStale: &isStale) else {
                return ScanPlace(kind: record.kind, url: nil, name: record.name,
                                 status: .folderMissing, addedAt: record.addedAt)
            }
            let status: PlaceStatus = probe ? probeStatus(of: url, securityScoped: true) : .allowed
            return ScanPlace(kind: record.kind, url: url, name: record.name,
                             status: status, addedAt: record.addedAt)
        case .entitledPath(let path):
            let url = URL(fileURLWithPath: path, isDirectory: true)
            let status: PlaceStatus = probe ? probeStatus(of: url, securityScoped: false) : .allowed
            return ScanPlace(kind: record.kind, url: url, name: record.name,
                             status: status, addedAt: record.addedAt)
        }
    }

    /// Reads the folder's top level once. "No such file" means the folder is gone;
    /// any other refusal (no permission: revoked in Settings, turned off in System
    /// Settings, a denied macOS prompt) is lost access. The listing is shallow, so a
    /// large Downloads folder costs one directory read, not a walk.
    static func probeStatus(of url: URL, securityScoped: Bool) -> PlaceStatus {
        let started = securityScoped && url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        do {
            _ = try FileManager.default.contentsOfDirectory(at: url,
                                                            includingPropertiesForKeys: nil,
                                                            options: [.skipsHiddenFiles])
            return .allowed
        } catch {
            return isNoSuchFile(error) ? .folderMissing : .accessLost
        }
    }

    /// True for the "no such file or directory" family, through Cocoa's wrapping.
    static func isNoSuchFile(_ error: Error) -> Bool {
        if let cocoa = error as? CocoaError {
            if cocoa.code == .fileReadNoSuchFile || cocoa.code == .fileNoSuchFile { return true }
            if let underlying = cocoa.userInfo[NSUnderlyingErrorKey] as? Error {
                return isNoSuchFile(underlying)
            }
            return false
        }
        if let posix = error as? POSIXError { return posix.code == .ENOENT }
        return false
    }
}
