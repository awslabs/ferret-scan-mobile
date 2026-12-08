// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Detail screen: everything detected in one file, grouped by confidence.
///
/// The view observes the view model and looks its file up *live* by path, so a
/// reveal (which updates the shared findings store) refreshes this screen in
/// place instead of leaving it on a stale snapshot or churning navigation.
struct FileFindingsView: View {
    let path: String
    @ObservedObject var vm: ScanViewModel
    /// When set (e.g. arriving from All Findings by tapping a specific finding),
    /// that finding is scrolled into view and auto-expanded on appear, so the user
    /// lands on the exact finding they tapped rather than the top of the list.
    var focusFindingID: String? = nil
    /// Findings (by qualifiedID) the user has revealed — per ENTRY, not per file, so
    /// one file can show some values and hide others. The file is materialized once
    /// (vm.revealValues); each row displays raw only if its id is in this set.
    @State private var revealedIDs: Set<String> = []
    /// Row expansion owned HERE (not in FindingRow's @State) so it survives the List
    /// restructuring when the AI section appears/disappears — otherwise revealing
    /// would collapse an expanded row.
    @State private var expandedIDs: Set<String> = []
    /// True while the file is being materialized (async re-scan) after a reveal tap,
    /// so rows can show a "revealing…" placeholder instead of looking unchanged.
    @State private var isMaterializing = false
    @State private var didMaterialize = false

    /// On-device AI second opinion is offered only when the device supports it AND
    /// the user has left it enabled in Settings (defaults on where available).
    private var aiEnabled: Bool {
        guard AIVerifier.isAvailable else { return false }
        return aiEnabledInSettings
    }

    /// The Settings opt-in alone (device capability aside), so an unavailable
    /// device can explain itself instead of the control silently disappearing.
    private var aiEnabledInSettings: Bool {
        UserDefaults.standard.object(forKey: ScanSettings.Keys.aiSecondOpinion) as? Bool ?? true
    }

    /// The current findings for this file, looked up live from the store.
    private var file: FileFindings {
        vm.findingsByPath[path]
            ?? FileFindings(path: path, name: path.displaySafeFileName,
                            incomplete: false, error: "", findings: [])
    }

    /// Photo findings use a synthetic `photo:<hash>` identity, not a real file on
    /// disk — re-materializing it to reveal would spin forever and blank the row.
    /// Reveal is offered only for real file paths (photo reveal lives in the
    /// photo flow, which re-scans cached OCR text).
    /// Photo findings used to be permanently masked here, with a footer telling the
    /// user to open the photo "from the photo scan" — impossible after a device scan,
    /// which never goes through the picker. They are revealable whenever the view model
    /// was given a provider that can re-scan the retained OCR text.
    private var canReveal: Bool { !path.hasPrefix("photo:") || vm.canRevealPhotos }

    /// True once the file's raw values are present in the store (materialize done).
    private var hasRawValues: Bool { file.findings.contains { !$0.matchText.isEmpty } }
    /// Whether every finding in this file is currently revealed (drives Reveal All /
    /// Hide All).
    private var allRevealed: Bool {
        !file.findings.isEmpty && file.findings.allSatisfy { revealedIDs.contains($0.qualifiedID(inFileAt: path)) }
    }
    /// Any value currently shown → AI double-check is offered (reveal-first).
    private var anyRevealed: Bool { !revealedIDs.isEmpty }

    /// The photo this row is about, when it is a photo row whose scan still holds the
    /// picture. Empty for a file, and for a photo whose scanner is gone.
    private var photoPictures: [PlatformImage] { vm.photoPictures(for: path) }

    var body: some View {
        ScrollViewReader { proxy in
        List {
            // A photo row names its photo "Photo 9 · date", which does not say which
            // photo it is: a library photo has no name. So the photo itself goes first,
            // under the reveal rule of the photo scan's own screen (PhotoBehindFindings):
            // it is a picture of the sensitive text, drawn only while a value is shown,
            // and hidden again with the values (hide, leaving, backgrounding).
            if !photoPictures.isEmpty {
                Section {
                    PhotoBehindFindings(pictures: photoPictures, revealed: anyRevealed)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.ferretGroupedBackground)
            }

            if !file.error.isEmpty {
                Section {
                    Label(file.error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            if file.incomplete {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        // The HEADLINE is now cause-aware, because one cause contradicts
                        // the generic caveat. "no body text (metadata still scanned)"
                        // means the file's details WERE checked and may be the source of
                        // findings listed on this very screen — so "results may be
                        // partial" is right but "nothing was checked" would be wrong.
                        // With only the old `incomplete` bool there was no way to tell.
                        Label(file.coverageHeadline, systemImage: "clock.badge.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                        // Say WHY, in the user's terms. Prefers the engine's structured
                        // per-file cause (v2.4.0) mapped to a sentence; falls back to the
                        // whole-run prose line when no cause was stated, since the engine
                        // does not promise one.
                        //
                        // The raw `detail` is deliberately NOT shown: measured output for
                        // a deflated .docx is "Text Extractor: no text extracted from
                        // .docx…", and "Text Extractor" is our internals, not their
                        // problem.
                        if let explanation = file.coverageExplanation {
                            Text(explanation)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("IncompleteReason")
                        }
                    }
                }
            }

            // NEVER claim clean for a file the engine did not finish reading. The
            // amber "did not fully complete" banner above is a caveat, not a
            // retraction: showing both said "results may be partial" and "no
            // sensitive data detected" at once, and a user reads the green seal.
            // An incomplete file gets the banner alone.
            if file.isVerifiedClean {
                Section {
                    // Level-dependent, like the scan-level bar. `isVerifiedClean` is
                    // findingCount == 0, and the scan-time FindingPolicy has already removed the
                    // from the kept set — so a file whose findings were all withheld is
                    // indistinguishable from a genuinely empty one and earns the same green
                    // seal. Under the high-risk-only default that made this screen contradict
                    // the bar one level up, and this is the more specific, more trusted one.
                    Label(vm.resultsSensitivity.perFileCleanHeadline,
                          systemImage: "checkmark.seal")
                        .foregroundStyle(.green)
                }
            } else {
                if anyRevealed {
                    if aiEnabled {
                        Section { aiDoubleCheckRow }
                    } else if aiEnabledInSettings {
                        // Opted in, but this device can't run it right now — explain
                        // instead of vanishing (same rule as the photo detail).
                        Section { AIUnavailableNote(capability: AIVerifier.capability) }
                    }
                }
                Section {
                    ForEach(Array(file.findings.enumerated()), id: \.element.id) { idx, finding in
                        let fid = finding.qualifiedID(inFileAt: path)
                        let isShown = revealedIDs.contains(fid)
                        // Undo is offered only where this view owns the AI state
                        // (real file paths). For photo findings (canReveal == false)
                        // the verdict is bridged in read-only from the photo
                        // scanner; its durable undo lives on the photo detail screen,
                        // so showing an undo here that reverts only this transient
                        // dashboard overlay would diverge from the source of truth.
                        FindingRow(finding: finding, reveal: isShown,
                                   aiVerdict: vm.aiVerdict(for: finding, inFileAt: path),
                                   aiUnchecked: vm.aiIsUnchecked(finding, inFileAt: path),
                                   onUndoAI: canReveal && vm.aiVerdict(for: finding, inFileAt: path) != nil
                                       ? { vm.clearAIVerdict(for: finding, inFileAt: path) } : nil,
                                   startExpanded: (LaunchOptions.expandFirst && idx == 0)
                                       || fid == focusFindingID,
                                   onRequestReveal: canReveal ? { revealOne(finding) } : nil,
                                   onRequestHide: canReveal ? { hideOne(finding) } : nil,
                                   isRevealing: canReveal && isShown && !isShownRaw(finding),
                                   externalExpanded: Binding(
                                       get: { expandedIDs.contains(fid) },
                                       set: { if $0 { expandedIDs.insert(fid) } else { expandedIDs.remove(fid) } }))
                            // Tagged so we can scroll straight to the finding the
                            // user tapped in All Findings.
                            .id(fid)
                    }
                } header: {
                    Text(pluralized(file.findingCount, "finding"))
                } footer: {
                    if file.findings.isEmpty {
                        // Nothing to reveal, so say nothing. This footer read "Tap the eye
                        // on a finding, or Reveal All above" on a file with 0 findings —
                        // instructions for controls that were not on screen.
                        EmptyView()
                    } else if !canReveal {
                        Text("Values are hidden. Open this photo from the Photos scan to reveal them.")
                    } else {
                        Text(anyRevealed
                             ? "Showing the actual values — handle with care."
                             : "Values are hidden. Tap the **eye** on a finding, or **Reveal All** above.")
                    }
                }
            }
        }
        .ferretListStyle()
        .navigationTitle(file.name)
        .ferretInlineTitle()
        .toolbar {
            if !file.findings.isEmpty && canReveal {
                ToolbarItem(placement: .ferretTrailing) {
                    Button {
                        if allRevealed { hideAllInFile() } else { revealAllInFile() }
                    } label: {
                        if isMaterializing && !hasRawValues {
                            ProgressView()
                        } else {
                            Label(allRevealed ? "Hide All" : "Reveal All",
                                  systemImage: allRevealed ? "eye.slash" : "eye")
                        }
                    }
                    .accessibilityIdentifier("Reveal")
                }
            }
        }
        .onChange(of: hasRawValues) { has in
            if has { isMaterializing = false }
            // If the store dropped raw values out from under us (e.g. the app
            // backgrounded and re-masked), forget our reveal tracking so the rows
            // re-mask in the UI too.
            else { revealedIDs.removeAll() }
        }
        .onAppear {
            if LaunchOptions.reveal && canReveal { revealAllInFile() }
            // Arriving from a specific finding (All Findings tap): scroll it into
            // view. It's already auto-expanded via startExpanded. Defer a beat so
            // the List has laid out its rows before we scroll.
            if let focusFindingID {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    withAnimation { proxy.scrollTo(focusFindingID, anchor: .top) }
                }
            }
        }
        .onDisappear {
            // Leaving the detail screen re-masks: raw values live only while this
            // screen is on-screen, never lingering in the shared store afterward.
            vm.maskValues(for: path)
            revealedIDs.removeAll()
        }
        }
    }

    /// True when this finding's raw value is actually present in the store (the
    /// async materialize landed) — distinct from "the user asked to reveal it".
    private func isShownRaw(_ finding: Finding) -> Bool {
        !finding.matchText.isEmpty
    }

    /// Materialize the file once (if needed) and mark this ONE finding revealed.
    /// Keeps the row expanded so revealing never folds it shut.
    private func revealOne(_ finding: Finding) {
        let fid = finding.qualifiedID(inFileAt: path)
        revealedIDs.insert(fid)
        expandedIDs.insert(fid)
        materializeIfNeeded()
        failsafeUnstick(fid)
    }

    /// If a reveal never produces a value, drop the reveal flag after a timeout so
    /// the row returns to a tappable masked state rather than a stuck spinner.
    private func failsafeUnstick(_ fid: String) {
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            let landed = file.findings
                .first { $0.qualifiedID(inFileAt: path) == fid }?
                .matchText.isEmpty == false
            if !landed { revealedIDs.remove(fid) }
        }
    }

    /// Hide ONE finding. If it was the last one shown, re-mask the file so no raw
    /// value lingers in the store.
    private func hideOne(_ finding: Finding) {
        revealedIDs.remove(finding.qualifiedID(inFileAt: path))
        if revealedIDs.isEmpty {
            didMaterialize = false
            vm.maskValues(for: path)
        }
    }

    private func revealAllInFile() {
        for f in file.findings {
            let fid = f.qualifiedID(inFileAt: path)
            revealedIDs.insert(fid)
            failsafeUnstick(fid)
        }
        materializeIfNeeded()
    }

    private func hideAllInFile() {
        revealedIDs.removeAll()
        didMaterialize = false
        vm.maskValues(for: path)
    }

    /// Kick the async materialize (once), with a spinner + failsafe timeout.
    private func materializeIfNeeded() {
        guard !didMaterialize, !hasRawValues else { return }
        didMaterialize = true
        isMaterializing = true
        vm.revealValues(for: path)
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !hasRawValues { isMaterializing = false }
        }
    }

    /// The per-file "Double-check with AI" control (shared `AIDoubleCheckRow`). Runs
    /// the on-device model over all of this file's revealed findings at once
    /// (batched); each row then shows its AI second opinion. Only rendered when AI
    /// is available + enabled + revealed.
    @ViewBuilder
    private var aiDoubleCheckRow: some View {
        // Scope AI to the entries the user actually revealed (revealedIDs), so it
        // never opines on findings that were merely materialized as a side effect
        // of revealing a sibling in the same file.
        let scope = revealedIDs
        let coverage = vm.aiCoverage(for: path, onlyFindingIDs: scope)
        AIDoubleCheckRow(
            checkedCount: coverage.checked,
            totalCount: coverage.total,
            isVerifying: vm.isVerifyingAI,
            undoNoun: "file",
            onCheck: { Task { await vm.verifyWithAI(for: path, onlyFindingIDs: scope) } },
            onUndo: { vm.clearAIVerdicts(for: path) },
            progress: vm.aiProgress,
            onRetryUnchecked: { Task { await vm.verifyWithAI(for: path, retryOnly: true, onlyFindingIDs: scope) } })
    }
}
