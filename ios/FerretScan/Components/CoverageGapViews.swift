// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// The files a scan could not check completely, each with its reason. What they say is
// decided in CoverageGaps.swift, where it is unit-tested; these only lay it out.

/// Why one file was not fully examined, as the line under its name in a list. Draws
/// nothing for a file that was fully examined, so any file list can include it.
struct CoverageGapReasonLine: View {
    let file: FileFindings

    var body: some View {
        if let reason = file.coverageGapReason {
            Label {
                Text(reason)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "clock.badge.exclamationmark")
            }
            .font(.caption)
            .foregroundStyle(.orange)
            .accessibilityIdentifier("CoverageGapReason")
        }
    }
}

/// The list the scan details screen opens from "N files not fully examined": every such
/// file by name, with its reason. Read-only on purpose. The findings in these files, and the files
/// themselves, are one tap away under Review; this answers "which files, and why".
struct CoverageGapsSheet: View {
    @ObservedObject var vm: ScanViewModel
    @Environment(\.dismiss) private var dismiss

    private var files: [FileFindings] { CoverageGapText.files(in: vm.findingsByPath) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(files) { file in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.name)
                                .font(.subheadline)
                            CoverageGapReasonLine(file: file)
                            if file.findingCount > 0 {
                                Text("\(pluralized(file.findingCount, "finding")) in the part that was checked")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } footer: {
                    Text(CoverageGapText.listFooter)
                }
            }
            .ferretListStyle()
            .navigationTitle(CoverageGapText.title)
            .ferretInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
