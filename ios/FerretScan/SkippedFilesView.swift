// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Lists the files in the current folder that Ferret Scan cannot scan, grouped
/// by the reason they were skipped (unsupported type, too large, …).
struct SkippedFilesView: View {
    let skipped: [SkippedFile]
    @Environment(\.dismiss) private var dismiss

    /// Group by reason so the user understands *why* each was left out.
    private var groups: [(reason: String, files: [SkippedFile])] {
        Dictionary(grouping: skipped, by: \.reason)
            .map { (reason: $0.key, files: $0.value.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) }
            .sorted { $0.reason < $1.reason }
    }

    var body: some View {
        NavigationStack {
            Group {
                if skipped.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 48))
                            .foregroundStyle(.green)
                        Text("Nothing was skipped")
                            .font(.headline)
                        Text("Every file in this folder is a type Ferret Scan can scan.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        Section {
                            Text("These files were left out of the scan. Most are file types that don’t contain scannable text, or files that are too large.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(groups, id: \.reason) { group in
                            Section {
                                ForEach(group.files) { file in
                                    HStack(spacing: 12) {
                                        Image(systemName: file.iconName)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 24)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(file.name).lineLimit(1)
                                            Text(file.sizeHuman)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            } header: {
                                Text("\(group.reason) · \(group.files.count)")
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Skipped Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
