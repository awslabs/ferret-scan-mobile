// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Proves the ENGINE THAT IS ACTUALLY LINKED can read ODF metadata.
///
/// This exists because the golden docx canary cannot detect a failed rebind. The frameworks are
/// two separate checked-in artifacts and both EngineVersion.swift files are generated from
/// go.mod — so if scripts/bind.sh silently did not take, the canary still reports its usual
/// 75/64/10/1 and the version constant still says the new number, while the binary links the old
/// engine. Every signal looks right.
///
/// An ODF fixture discriminates, because the behaviour differs between versions. Measured
/// natively against both engines on this exact document:
///
///   engine v2.4.1 -> CanProcessFile = true ("Binary document"), findings = 0
///   engine v2.4.2 -> CanProcessFile = true ("Binary document"), findings = 4
///
/// That gap is the bug the bump closes, not a curiosity: the app ALREADY advertises
/// .odt/.ods/.odp as scannable, so before v2.4.2 a user opened one, the engine never read
/// meta.xml, and the app showed a green seal over a creator name and an email address.
///
/// DEMONSTRATED, not assumed: with the frameworks reverted to v2.4.1 while go.mod still claimed
/// v2.4.2, RealDocScanTests passed and `testLinkedEngineReadsODFMetadata` failed with "got []".
///
/// Compiled into BOTH test targets (the macOS target includes ios/FerretScanTests), so a
/// half-rebind that updates only one platform fails here.
final class EngineODFMetadataTests: XCTestCase {

    // MARK: - Fixture

    /// The document's metadata, as PLAIN TEXT.
    ///
    /// An earlier version inlined the whole .odt as base64. That tripped detect-secrets 22
    /// times — a 2 KB high-entropy string is exactly what it hunts for — and allowlisting those
    /// lines would have labelled a document fixture as 22 "secrets", which is worse than the
    /// noise. Building the container here instead keeps the interesting part readable and
    /// reviewable: a reviewer can see the values are synthetic without decoding anything.
    ///
    /// Deliberately no SSN or key-shaped string. Creator metadata alone proves the ODF path
    /// runs, and it cannot be mistaken for a real credential.
    private static let metaXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <office:document-meta xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"\
     xmlns:dc="http://purl.org/dc/elements/1.1/"\
     xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0">
     <office:meta>
      <meta:initial-creator>Jane Testcase</meta:initial-creator>
      <dc:creator>Jane Testcase</dc:creator>
      <meta:user-defined meta:name="Contact">jane.testcase@example.com</meta:user-defined>
      <meta:generator>FerretScanFixture/1.0</meta:generator>
     </office:meta>
    </office:document-meta>
    """

    private static let contentXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"\
     xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">
     <office:body><office:text><text:p>Nothing sensitive in the body.</text:p></office:text></office:body>
    </office:document-content>
    """

    private static let manifestXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0">
     <manifest:file-entry manifest:full-path="/" manifest:media-type="application/vnd.oasis.opendocument.text"/>
     <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>
     <manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>
    </manifest:manifest>
    """

    /// Writes a minimal, valid .odt to a temp directory and returns its URL.
    ///
    /// An .odt is a ZIP. Foundation has no archive writer, so this emits one directly — every
    /// entry STORED (uncompressed), which the ODF spec requires for `mimetype` anyway and which
    /// removes the need for a deflate implementation.
    ///
    /// If the container were malformed the engine would report nothing, and the assertion below
    /// fails — so a passing test also proves these bytes are a readable ZIP.
    private func writeFixture() throws -> URL {
        let entries: [(name: String, body: Data)] = [
            ("mimetype", Data("application/vnd.oasis.opendocument.text".utf8)),
            ("META-INF/manifest.xml", Data(Self.manifestXML.utf8)),
            ("content.xml", Data(Self.contentXML.utf8)),
            ("meta.xml", Data(Self.metaXML.utf8)),
        ]
        var archive = Data()
        var central = Data()
        for e in entries {
            let crc = Self.crc32(e.body)
            let offset = UInt32(archive.count)
            let name = Data(e.name.utf8)
            // Local file header.
            archive.append(contentsOf: [0x50, 0x4b, 0x03, 0x04])
            archive.append(le16(20)); archive.append(le16(0))
            archive.append(le16(0))                                  // method 0 = stored
            archive.append(le16(0)); archive.append(le16(0))          // time, date
            archive.append(le32(crc))
            archive.append(le32(UInt32(e.body.count)))
            archive.append(le32(UInt32(e.body.count)))
            archive.append(le16(UInt16(name.count))); archive.append(le16(0))
            archive.append(name)
            archive.append(e.body)
            // Central directory entry.
            central.append(contentsOf: [0x50, 0x4b, 0x01, 0x02])
            central.append(le16(20)); central.append(le16(20)); central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0)); central.append(le16(0))
            central.append(le32(crc))
            central.append(le32(UInt32(e.body.count)))
            central.append(le32(UInt32(e.body.count)))
            central.append(le16(UInt16(name.count)))
            central.append(le16(0)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0))
            central.append(le32(0))
            central.append(le32(offset))
            central.append(name)
        }
        let cdOffset = UInt32(archive.count)
        archive.append(central)
        archive.append(contentsOf: [0x50, 0x4b, 0x05, 0x06])         // end of central directory
        archive.append(le16(0)); archive.append(le16(0))
        archive.append(le16(UInt16(entries.count))); archive.append(le16(UInt16(entries.count)))
        archive.append(le32(UInt32(central.count)))
        archive.append(le32(cdOffset))
        archive.append(le16(0))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("odf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("odf-metadata-fixture.odt")
        try archive.write(to: url)
        return url
    }

    private func le16(_ v: UInt16) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }

    /// CRC-32 (IEEE), computed per call. A ZIP entry header requires it and Foundation exposes
    /// no implementation; four small entries make a table unnecessary.
    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    // MARK: - Tests

    /// THE assertion: the linked engine reports findings for ODF metadata.
    ///
    /// Asserts "nonzero, and this type is present" rather than "exactly 4". Pinning the count
    /// would break on any future engine tweak while proving nothing extra — what matters is that
    /// the ODF metadata path runs at all.
    func testLinkedEngineReadsODFMetadata() throws {
        let url = try writeFixture()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let result = try XCTUnwrap(Scanner.scanStrict(path: url.path, checks: []),
                                   "the engine returned nothing for a valid .odt")
        let types = Set(result.findings.map(\.type))
        XCTAssertGreaterThan(result.findingCount, 0,
                             "the linked engine found nothing in ODF metadata — it is almost "
                             + "certainly still v2.4.1. A failed rebind looks exactly like this, "
                             + "and the golden canary cannot see it. Types: \(types)")
        XCTAssertTrue(types.contains("AUTHOR_INFO"),
                      "expected AUTHOR_INFO from the document creator; got \(types)")
    }

    /// The file must also be OFFERED for scanning. If this fails, the app stops listing ODF
    /// files at all — which would hide the fix rather than expose a regression.
    func testODFIsClassifiedAsScannable() throws {
        let url = try writeFixture()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let found = DocumentFinder.find(in: url.deletingLastPathComponent(),
                                        recursive: false, includeHidden: false)
        XCTAssertTrue(found.documents.contains { $0.path == url.path },
                      "an .odt was not offered as a scannable document; skipped: "
                      + "\(found.skippedFiles.map(\.reason))")
    }
}
