// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// `"\(count) finding\(count == 1 ? "" : "s")"` was hand-written ~20 times across
/// the UI and had already started to drift. `pluralized` centralizes the "N thing(s)"
/// idiom: it returns the count and the correctly-pluralized noun ("1 finding",
/// "3 findings"). Pass `plural` for irregular nouns.
func pluralized(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
    let word = count == 1 ? singular : (plural ?? singular + "s")
    return "\(count) \(word)"
}

/// How a count is written where the room for it is fixed: Home's risk cards, which
/// sit two to a row on a phone.
///
/// The cards wrote every count in full, and three four-digit counts are wider than a
/// card: "H 1,183" broke across two lines, the letter above the number. The card now
/// tries the full number first and falls back to the short form only when even a
/// tidier layout cannot hold it, so a count is never broken and is abbreviated last.
enum RiskCountText {
    /// The count in full, grouped the way the device's region groups thousands:
    /// "1,183". `locale` is a parameter so the tests do not depend on the host's region.
    static func exact(_ count: Int, locale: Locale = .current) -> String {
        count.formatted(.number.locale(locale))
    }

    /// The short form, for a count too wide to show in full: "1.2K", "123K", "1.2M".
    /// A count below a thousand is unchanged.
    static func compact(_ count: Int, locale: Locale = .current) -> String {
        count.formatted(.number.notation(.compactName).locale(locale))
    }
}
