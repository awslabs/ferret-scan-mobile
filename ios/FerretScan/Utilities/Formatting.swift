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
