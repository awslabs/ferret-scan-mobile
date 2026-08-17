// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Neutralization of untrusted text before it is displayed, exported, or copied.
///
/// Two kinds of attacker-controlled text reach this app's UI, and neither is
/// authored by the person looking at it:
///
///   • file NAMES, which come from whoever wrote the file — the whole point of a
///     scanner is pointing it at documents you received;
///   • finding VALUES (`masked`, `matchText`, `rationale`), which the engine
///     extracts verbatim from file CONTENTS.
///
/// Unicode bidirectional overrides (U+202A–202E) and isolates (U+2066–2069)
/// reorder every character after them at render time. A file whose real name is
/// `invoice<U+202E>gnp.exe` therefore DISPLAYS as `invoiceexe.png`: the trailing
/// run renders right-to-left, so an executable presents itself as an image. That
/// is the Trojan-Source trick, CWE-451. Zero-width and other default-ignorable
/// code points
/// (U+200B–200D, U+FEFF, soft hyphen, variation selectors) are the same class of
/// problem without the reordering: they let two different strings render
/// identically, so a value can disguise itself as a benign one.
///
/// Every rendering path this app has honours those characters: SwiftUI `Text`,
/// `NSString.draw` (the PDF report), a CSV cell opened in a spreadsheet, and the
/// share sheet. In a tool whose entire product is telling an analyst what was
/// found, a value that lies about itself defeats the product — so neutralization
/// happens at the boundary where this text enters the app (`Scanner.decodeStrict`,
/// `DocumentFinder.decode`, `ScanViewModel.folderName`), not at each of the ~10
/// render sites, which is the version of this that rots the first time someone
/// adds a view.
extension String {
    /// This string with display-deceiving characters neutralized: safe to render,
    /// draw into a PDF, write into a CSV cell, or put on the clipboard.
    ///
    /// Apply at the boundary where engine- or filesystem-derived text enters the
    /// app. Applying it twice is harmless (the operation is idempotent).
    var displaySafe: String {
        // Default-ignorable code points are DELETED. That category is precisely
        // the right predicate here — a single property covers the bidi
        // overrides/isolates/marks (all Cf), zero-width joiners, BOM, soft hyphen
        // and variation selectors, with no hand-maintained range list to fall
        // behind a future Unicode revision. Deleting them loses nothing visible,
        // because by definition they render as nothing; all they can do is change
        // how the characters AROUND them appear.
        //
        // The one accepted cost: emoji sequences that depend on ZWJ or a
        // variation selector degrade to their components (👨‍👩‍👧 renders as three
        // people, ❤️ as ❤). That is a cosmetic loss in a file name, and it is the
        // right trade against leaving a documented spoofing primitive in place.
        //
        // Control characters and newlines are REPLACED WITH A SPACE, not deleted.
        // Deleting them glues adjacent lines into run-on tokens — "…standard\n
        // cards…" becomes "standardcards" — which is the exact bug
        // FindingVerifier.sanitize was fixed for; a space keeps the word boundary.
        // It also stops a value containing CR/LF from forging an extra row in the
        // CSV export, which quoting alone does not prevent for every consumer.
        let space = Unicode.Scalar(32)!  // ASCII space, always valid
        var out = String.UnicodeScalarView()
        for scalar in unicodeScalars {
            if scalar.properties.isDefaultIgnorableCodePoint { continue }
            if CharacterSet.controlCharacters.contains(scalar)
                || CharacterSet.newlines.contains(scalar) {
                out.append(space)
            } else {
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// The last path component of this file path, neutralized for display.
    ///
    /// Several screens derive a display name from a raw path when no decoded
    /// `FileFindings`/`FoundDocument` is available yet. Those all went through
    /// `(path as NSString).lastPathComponent`, which is exactly the point where an
    /// untrusted name would otherwise slip past the decode-boundary sanitizing.
    var displaySafeFileName: String {
        (self as NSString).lastPathComponent.displaySafe
    }
}
