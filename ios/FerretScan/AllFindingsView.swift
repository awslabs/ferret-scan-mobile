// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Browse every finding from the whole scan in one place, grouped and sorted
/// multiple ways (by confidence, data type, file type, file, or verdict).
///
/// This is the app's single ACTIONABLE findings surface: each row expands in place
/// to reveal its value and show the on-device AI second opinion — no drill-in to a
/// look-alike per-file screen just to act. Reveal and AI are per-file operations
/// under the hood (materialize one file / judge one file's findings), so each row
/// routes its actions to the view model keyed by that finding's `filePath`.
struct AllFindingsView: View {
    @ObservedObject var vm: ScanViewModel
    /// Pre-select a finding type, so the dashboard's "Findings by Type" rows land HERE
    /// rather than on a look-alike list of their own.
    ///
    /// That drill-down could only show masked values — reveal lived one screen deeper — so
    /// the type breakdown could not answer "what is this value?". Reusing this view instead
    /// of adding a Reveal All to that list keeps ONE reveal implementation: reveal carries
    /// privacy invariants (re-mask on background, on disappear, on sceneActive flipping,
    /// and reveal-before-AI), and a third copy of those is where a leak would come from.
    var initialType: String? = nil
    /// Pushed into a host's NavigationStack rather than presented modally.
    var embedded: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var group: FindingGroup = .confidence
    @State private var sort: FindingSort = .confidenceDesc
    @State private var search = ""
    /// Results mode: .findings (individual findings) or .files (per-file view with
    /// health filter). Mirrors Android's ResultsMode segmented control.
    @State private var resultsMode: ResultsMode = .findings
    /// Active narrowing within the Findings mode (confidence band / type / verdict).
    @State private var filterConfidence: Confidence?
    @State private var filterType: String?
    @State private var filterVerdict: String?
    /// File health filter for the Files mode (parity with Android FileHealthFilter).
    @State private var fileHealthFilter: FileHealthFilter = .all
    /// The specific FINDINGS (by qualifiedID) the user has revealed. Reveal
    /// materializes a whole file (vm.revealValues), but we only DISPLAY raw for the
    /// findings the user actually tapped — so revealing one row never uncovers its
    /// siblings from the same file.
    @State private var revealedIDs: Set<String> = []
    /// Guard so `initialType` seeds the chip once and a manual clear is not undone.
    @State private var didSeedInitialType = false
    /// Rows the user has expanded, owned HERE (not inside FindingRow) so expansion
    /// survives the List restructuring when the AI section appears/disappears.
    @State private var expandedIDs: Set<String> = []
    /// Files this view has materialized (raw values in the store), so onDisappear
    /// re-masks exactly those.
    @State private var materializedPaths: Set<String> = []

    /// AI availability: offered only when the device supports it AND the user left
    /// it enabled (defaults on where available) — same gate as the per-file view.
    private var aiEnabled: Bool {
        guard AIVerifier.isAvailable else { return false }
        return UserDefaults.standard.object(forKey: ScanSettings.Keys.aiSecondOpinion) as? Bool ?? true
    }

    private var flat: [FlatFinding] {
        FindingsOrganizer.flatten(vm.documents, findings: vm.findingsByPath)
    }
    private var sections: [FindingSection] {
        FindingsOrganizer.organize(flat, group: group, sort: sort, search: search)
    }

    /// Real-file findings currently shown in the (filtered) list — the universe
    /// Reveal All / Hide All acts on. Photo findings are INCLUDED when a reveal provider is
    /// installed — the provider holds the OCR text a photo reveal re-scans — and excluded
    /// otherwise, so the control never offers an eye that would do nothing.
    private var revealableItems: [FlatFinding] {
        sections.flatMap(\.findings).filter {
            // Photos are revealable ONLY with a provider installed — it holds the OCR text
            // reveal re-scans. Gating on `canRevealPhotos` rather than excluding photos
            // outright: with a provider they unmask like any file, and without one the
            // control must stay hidden rather than offer an eye that does nothing.
            !$0.filePath.hasPrefix("photo:") || vm.canRevealPhotos
        }
    }
    private var allRevealed: Bool {
        let ids = revealableItems.map(\.id)
        return !ids.isEmpty && ids.allSatisfy { revealedIDs.contains($0) }
    }

    /// The distinct files that currently have at least one revealed value — the
    /// scope of the "Double-check revealed with AI" action (reveal-first invariant).
    private var revealedFilesInList: [String] {
        var seen = Set<String>(), order: [String] = []
        for item in flat where revealedIDs.contains(item.id) && !item.finding.matchText.isEmpty {
            if seen.insert(item.filePath).inserted { order.append(item.filePath) }
        }
        return order
    }

    /// Findings after narrowing.
    private var narrowedFindings: [FlatFinding] {
        ResultsFilterer.filterFindings(flat, confidence: filterConfidence,
                                       type: filterType, verdict: filterVerdict)
    }
    /// Narrowed + organized sections.
    private var narrowedSections: [FindingSection] {
        FindingsOrganizer.organize(narrowedFindings, group: group, sort: sort, search: search)
    }
    /// File rows for the files mode.
    private var fileRows: [(doc: FoundDocument, findings: FileFindings?)] {
        ResultsFilterer.fileRows(documents: vm.documents, findingsByPath: vm.findingsByPath,
                                 health: fileHealthFilter, search: search)
    }
    /// Whether any narrowing is active (drives the filter-chips filled icon).
    private var isFiltered: Bool {
        filterConfidence != nil || filterType != nil || filterVerdict != nil
            || fileHealthFilter != .all
    }

    var body: some View {
        // Embedded = pushed into a host's existing NavigationStack, so it must NOT bring
        // its own. Presenting this as a nested sheet from the Dashboard (itself a sheet)
        // silently failed to appear — this app already has a documented case of a sheet
        // competing for the same presentation slot and never showing. Pushing also matches
        // every other dashboard drill-down.
        if embedded {
            findingsContent
        } else {
            NavigationStack { findingsContent }
        }
    }

    /// Everything inside the navigation container, so it can be hosted either way.
    @ViewBuilder
    private var findingsContent: some View {
        Group {
                if flat.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: 0) {
                        // Mode toggle (Findings / Files)
                        Picker("Mode", selection: $resultsMode) {
                            ForEach(ResultsMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                        .padding(.vertical, 8)

                        // Filter chips
                        filterChipsView

                        // Content
                        switch resultsMode {
                        case .findings:
                            findingsListView
                        case .files:
                            filesListView
                        }
                    }
                    .searchable(text: $search, prompt: "Search findings or files")
                }
            }
            .navigationTitle("All Findings")
            .ferretInlineTitle()
            .toolbar {
                ToolbarItem(placement: .ferretLeading) {
                    if !flat.isEmpty {
                        Text(resultsMode == .findings
                             ? pluralized(narrowedFindings.count, "finding")
                             : pluralized(fileRows.count, "file"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .ferretTrailing) {
                    if resultsMode == .findings && !revealableItems.isEmpty {
                        Button {
                            if allRevealed { hideAll() } else { revealAll() }
                        } label: {
                            Label(allRevealed ? "Hide All" : "Reveal All",
                                  systemImage: allRevealed ? "eye.slash" : "eye")
                        }
                        .accessibilityIdentifier("RevealAll")
                    }
                }
                ToolbarItem(placement: .ferretTrailing) {
                    if resultsMode == .findings {
                        Menu {
                            Picker("Group by", selection: $group) {
                                ForEach(FindingGroup.allCases) { g in
                                    Label(g.rawValue, systemImage: g.icon).tag(g)
                                }
                            }
                            Picker("Sort by", selection: $sort) {
                                ForEach(FindingSort.allCases) { s in
                                    Text(s.rawValue).tag(s)
                                }
                            }
                        } label: {
                            Label("Organize", systemImage: "line.3.horizontal.decrease.circle")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        // Hosted above ContentView's blur; can now reveal raw values inline.
        .privacyObscure(icon: "magnifyingglass")
        // Reveal materializes files' raw values into the shared store; drop them all
        // when this view leaves. Use maskAllRevealed() (sweeps EVERY findingsByPath
        // key), not just our materializedPaths ledger: an async reveal can land AFTER
        // we leave — repopulating a file we already "cleaned" — so sweeping all keys
        // catches that late write too (a per-ledger mask would no-op and orphan it).
        .onDisappear {
            vm.maskAllRevealed()
            materializedPaths.removeAll()
            revealedIDs.removeAll()
        }
        .onAppear {
            // Seed once: a later manual clear of the chip must stick, so this must not
            // re-apply on every appearance.
            if let t = initialType, filterType == nil, !didSeedInitialType {
                filterType = t
                didSeedInitialType = true
            }
        }
        // If the store drops raw values out from under us (e.g. the app backgrounded
        // and re-masked), forget our reveal tracking so rows re-mask in the UI too.
        .onChange(of: scenePhase) { phase in
            if phase != .active { revealedIDs.removeAll(); materializedPaths.removeAll() }
        }
        // Same cleanup keyed to the VM's authoritative flag: on macOS scenePhase
        // does not reliably fire on app deactivate, but AppLifecycle flips
        // sceneActive (and re-masks the store) — without this the rows would sit
        // on a "revealing…" spinner instead of returning to masked.
        .onChange(of: vm.sceneActive) { active in
            if !active { revealedIDs.removeAll(); materializedPaths.removeAll() }
        }
    }

    // MARK: - Filter Chips

    private var filterChipsView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                switch resultsMode {
                case .findings:
                    // Confidence quick-filters
                    ForEach([Confidence.high, .medium, .low], id: \.self) { c in
                        FilterChipView(
                            label: c.label,
                            isSelected: filterConfidence == c,
                            color: c.color
                        ) {
                            filterConfidence = (filterConfidence == c) ? nil : c
                        }
                    }
                    // Active type filter (clearable)
                    if let t = filterType {
                        FilterChipView(
                            label: Finding.title(forType: t),
                            isSelected: true,
                            showClose: true
                        ) { filterType = nil }
                    }
                    // Active verdict filter (clearable)
                    if let v = filterVerdict {
                        FilterChipView(
                            label: Finding.verdictLabel(forToken: v),
                            isSelected: true,
                            showClose: true
                        ) { filterVerdict = nil }
                    }
                case .files:
                    ForEach(FileHealthFilter.allCases) { h in
                        FilterChipView(
                            label: h.rawValue,
                            isSelected: fileHealthFilter == h
                        ) { fileHealthFilter = h }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 4)
        }
    }

    // MARK: - Findings List

    private var findingsListView: some View {
        List {
            if narrowedSections.isEmpty {
                noMatches
            }
            if aiEnabled && !revealedFilesInList.isEmpty {
                Section { aiCheckAllRow }
            }
            ForEach(narrowedSections) { section in
                Section {
                    ForEach(section.findings) { item in
                        findingRow(item)
                    }
                } header: {
                    sectionHeader(section)
                }
            }
        }
        .ferretListStyle()
    }

    // MARK: - Files List

    private var filesListView: some View {
        List {
            if fileRows.isEmpty {
                ContentUnavailableCompat(
                    title: "Nothing here",
                    message: fileHealthFilter == .all
                        ? "No files match your search."
                        : "No \(fileHealthFilter.rawValue.lowercased()) files.",
                    systemImage: "doc.text.magnifyingglass")
            }
            ForEach(fileRows, id: \.doc.path) { row in
                // EVERY row drills in, photos included.
                //
                // Photo rows used to be excluded on the grounds that a photo finding "has no
                // per-file detail screen (the photo flow has its own viewer)". That stopped
                // being true when photo results moved into the shared view model:
                // FileFindingsView reads `vm.findingsByPath[path]` and never touches the
                // filesystem, and it already handles `photo:` paths explicitly (its own
                // `canReveal` allows them once a provider is installed).
                //
                // Leaving the exclusion in place made a finding VISIBLE BUT UNREACHABLE — the
                // row showed "1 high" and a flame with no chevron and no response to a tap.
                // Worse, it was inconsistent: DashboardView's file lists navigate the same
                // photo row without any gate, so the same finding opened from one screen and
                // not the other.
                NavigationLink {
                    FileFindingsView(path: row.doc.path, vm: vm)
                } label: {
                    fileRow(row)
                }
            }
        }
        .ferretListStyle()
    }

    /// One file row's content (name + finding tally). Extracted so it can be used
    /// inside a NavigationLink. (It was also used standalone for photo rows, which is why
    /// this stayed a separate function; every row is navigable now.)
    @ViewBuilder
    private func fileRow(_ row: (doc: FoundDocument, findings: FileFindings?)) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.doc.name)
                    .font(.subheadline)
                    .lineLimit(1)
                if let f = row.findings, f.findingCount > 0 {
                    HStack(spacing: 6) {
                        if f.high > 0 { Text("\(f.high) high").foregroundStyle(.red) }
                        if f.medium > 0 { Text("\(f.medium) medium").foregroundStyle(.orange) }
                        if f.low > 0 { Text("\(f.low) low").foregroundStyle(.secondary) }
                    }
                    .font(.caption)
                } else {
                    Text("Clean")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            Spacer()
            if let f = row.findings, f.findingCount > 0 {
                Text("\(f.findingCount)")
                    .font(.subheadline.bold().monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(f.topConfidence.color.opacity(0.15), in: Capsule())
                    .foregroundStyle(f.topConfidence.color)
            }
            if (row.findings?.high ?? 0) > 0 {
                Image(systemName: "flame.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
        }
        .padding(.vertical, 2)
    }

    /// One expandable finding row. Reveal + AI are per-FINDING here (rows span many
    /// files): a row shows raw only if its own id is in `revealedIDs`, so revealing
    /// one finding never uncovers its siblings in the same file. Expansion is owned
    /// by this view (expandedIDs) so it survives the List restructuring when the AI
    /// section appears.
    @ViewBuilder
    private func findingRow(_ item: FlatFinding) -> some View {
        let path = item.filePath
        // Same gate as `revealableItems` and FileFindingsView: a photo IS revealable when a
        // provider is installed, because the provider holds the OCR text the reveal
        // re-scans. These two were widened inconsistently — Reveal All began including
        // photos while the per-row eye still refused them, so a user could unmask a photo
        // in bulk but not individually.
        let canReveal = !path.hasPrefix("photo:") || vm.canRevealPhotos
        let isShown = revealedIDs.contains(item.id)
        FindingRow(
            finding: item.finding,
            reveal: isShown,
            aiVerdict: vm.aiVerdict(for: item.finding, inFileAt: path),
            aiUnchecked: vm.aiIsUnchecked(item.finding, inFileAt: path),
            onUndoAI: vm.aiVerdict(for: item.finding, inFileAt: path) != nil
                ? { vm.clearAIVerdict(for: item.finding, inFileAt: path) } : nil,
            onRequestReveal: canReveal ? { revealOne(item) } : nil,
            onRequestHide: canReveal ? { hideOne(item) } : nil,
            // Reveal asked but the file's async materialize hasn't landed yet.
            isRevealing: canReveal && isShown && item.finding.matchText.isEmpty,
            // In the by-file grouping the section header already names the file, so
            // don't repeat it on every row; otherwise show the file and where in it
            // (a line, the file's details, or a picture stored inside it).
            fileContext: group == .file ? nil : item.fileCaption,
            externalExpanded: Binding(
                get: { expandedIDs.contains(item.id) },
                set: { if $0 { expandedIDs.insert(item.id) } else { expandedIDs.remove(item.id) } }))
            // Wire the (previously dormant) type/verdict filter chips from a row
            // context menu — the pointer-native way to say "show me only these"
            // (parity convergence with Android's Dashboard deep-link filters).
            .contextMenu {
                Button {
                    filterType = item.finding.type
                } label: {
                    Label("Filter by \(item.finding.typeTitle)",
                          systemImage: "line.3.horizontal.decrease.circle")
                }
                if !item.finding.verdictLabel.isEmpty {
                    Button {
                        filterVerdict = item.finding.verdict
                    } label: {
                        Label("Filter by “\(item.finding.verdictLabel)”",
                              systemImage: "checkmark.shield")
                    }
                }
            }
    }

    /// The top-of-list "Double-check revealed with AI" control — runs the on-device
    /// model over every file that currently has revealed values (reveal-first).
    @ViewBuilder
    private var aiCheckAllRow: some View {
        let files = revealedFilesInList
        // Scope AI per file to only the entries the user revealed (revealedIDs holds
        // qualifiedIDs across all files; each file gets its own subset).
        let scope = revealedIDs
        let coverage = files.reduce(into: (checked: 0, total: 0)) { acc, p in
            let c = vm.aiCoverage(for: p, onlyFindingIDs: scope); acc.checked += c.checked; acc.total += c.total
        }
        AIDoubleCheckRow(
            checkedCount: coverage.checked,
            totalCount: coverage.total,
            isVerifying: vm.isVerifyingAI,
            undoNoun: "list",
            onCheck: { Task { for p in files { await vm.verifyWithAI(for: p, onlyFindingIDs: scope) } } },
            onUndo: { for p in files { vm.clearAIVerdicts(for: p) } },
            progress: vm.aiProgress,
            onRetryUnchecked: { Task { for p in files { await vm.verifyWithAI(for: p, retryOnly: true, onlyFindingIDs: scope) } } })
    }

    /// Reveal ONE finding. Materializes its file's raw values (once per file) and
    /// marks THIS finding shown. Keeps the row expanded so revealing doesn't fold it
    /// shut. Revealing never uncovers siblings — display is gated by `revealedIDs`.
    private func revealOne(_ item: FlatFinding) {
        revealedIDs.insert(item.id)
        expandedIDs.insert(item.id)        // stay open after reveal
        if !materializedPaths.contains(item.filePath) {
            materializedPaths.insert(item.filePath)
            vm.revealValues(for: item.filePath)
        }
        failsafeUnstick(item)
    }

    /// If a reveal never produces a value (e.g. the file changed on disk so the
    /// rescan finds nothing), don't leave the row spinning forever: after a timeout,
    /// if the value still hasn't landed, drop the reveal flag so the row returns to a
    /// tappable masked state instead of a stuck "revealing…" spinner.
    private func failsafeUnstick(_ item: FlatFinding) {
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            let landed = vm.findingsByPath[item.filePath]?.findings
                .first { $0.qualifiedID(inFileAt: item.filePath) == item.id }?
                .matchText.isEmpty == false
            if !landed { revealedIDs.remove(item.id) }
        }
    }

    /// Hide ONE finding. Stops displaying its raw value; if it's the last shown
    /// finding for its file, re-mask that file so no raw value lingers in the store.
    private func hideOne(_ item: FlatFinding) {
        revealedIDs.remove(item.id)
        let stillShownInFile = flat.contains { $0.filePath == item.filePath && revealedIDs.contains($0.id) }
        if !stillShownInFile {
            materializedPaths.remove(item.filePath)
            vm.maskValues(for: item.filePath)
        }
    }

    /// Reveal every real-file finding in the current (filtered) list.
    private func revealAll() {
        for item in revealableItems {
            revealedIDs.insert(item.id)
            if !materializedPaths.contains(item.filePath) {
                materializedPaths.insert(item.filePath)
                vm.revealValues(for: item.filePath)
            }
            failsafeUnstick(item)
        }
    }

    /// Hide everything: stop displaying all raw values and re-mask. Sweeps ALL
    /// store keys (not just our ledger) so an in-flight reveal that lands after
    /// Hide All is still cleaned rather than orphaned.
    private func hideAll() {
        revealedIDs.removeAll()
        materializedPaths.removeAll()
        vm.maskAllRevealed()
    }

    @ViewBuilder
    private func sectionHeader(_ section: FindingSection) -> some View {
        HStack(spacing: 6) {
            if let c = section.colorKey {
                Circle().fill(c.color).frame(width: 9, height: 9)
            } else if let icon = section.icon {
                Image(systemName: icon).foregroundStyle(.secondary)
            }
            Text(section.title)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 52)).foregroundStyle(.green)
            Text("No findings").font(.headline)
            Text("The scan didn’t turn up any sensitive data in this folder.")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noMatches: some View {
        ContentUnavailableCompat(title: "No matches",
                                 message: "No findings match “\(search)”.",
                                 systemImage: "magnifyingglass")
    }
}
