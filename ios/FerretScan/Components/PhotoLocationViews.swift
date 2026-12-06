// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// The photos that store where they were taken. What counts, and the words, are decided
// in PhotoLocation.swift, where they are unit-tested; this only lays the list out.

/// The list Home opens from "N of M photos store where they were taken": each photo by
/// the label the results use for it, which carries its date, the handle a person has
/// for finding it again in Photos.
///
/// Labels only. There is no picture (the scan keeps one only for a photo with
/// findings, and holding thousands would not fit in memory) and no coordinate (the
/// scan does not keep them).
struct PhotoLocationsSheet: View {
    let labels: [String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(labels.indices, id: \.self) { index in
                        Label(labels[index], systemImage: "mappin.and.ellipse")
                            .font(.subheadline)
                    }
                } footer: {
                    Text(PhotoLocationText.listFooter)
                }
            }
            .ferretListStyle()
            .navigationTitle(PhotoLocationText.title)
            .ferretInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
