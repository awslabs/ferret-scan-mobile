// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// One expandable finding row. Shared by the folder-scan file detail, the photo
/// results list, and the photo detail so all three present a finding identically:
/// masked/revealed value, line, assessment, rationale, and — once the AI has
/// reviewed it — the second-opinion card plus the compact status badge.
struct FindingRow: View {
    let finding: Finding
    let reveal: Bool
    /// The AI second opinion for this finding, if the user has double-checked it.
    /// Advisory: it may adjust the DISPLAYED confidence; the engine's original
    /// stays on `finding.confidence` and is shown as "Engine: …".
    var aiVerdict: AIVerdict? = nil
    /// True when this finding was sent to the AI but got no verdict back (the
    /// model failed/abstained after retry). Drives the honest "Not checked by AI"
    /// marker so a coverage gap is never a silent blank that reads as "cleared".
    var aiUnchecked: Bool = false
    /// Optional per-finding undo of the AI verdict.
    var onUndoAI: (() -> Void)? = nil
    var startExpanded: Bool = false
    /// Optional: tap a masked value to reveal it (parent does the on-demand scan).
    var onRequestReveal: (() -> Void)? = nil
    /// Optional: tap a revealed value to hide it again (per-entry mask).
    var onRequestHide: (() -> Void)? = nil
    /// True when the user asked to reveal this finding but the file's raw value
    /// hasn't materialized yet (async re-scan in flight) — shows a "revealing…"
    /// placeholder so an in-flight reveal isn't invisible.
    var isRevealing: Bool = false
    /// Optional file caption (e.g. "contacts.csv") shown under the type. Used by the
    /// All Findings list, whose rows span multiple files, so each row says which
    /// file it came from; nil in single-file views where the file is implied.
    var fileContext: String? = nil
    /// Optional EXTERNALLY-owned expansion state. When provided, the row's
    /// expand/collapse is driven by this binding instead of internal @State — so
    /// expansion survives the parent List being restructured (e.g. All Findings
    /// inserting/removing its "check with AI" section, which would otherwise wipe a
    /// row's local @State and silently collapse it). nil = self-managed (default).
    var externalExpanded: Binding<Bool>? = nil
    @State private var localExpanded = false
    /// The text size in use. It decides where the badges go (`badgesGoUnderTheText`).
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The effective expansion binding: the caller's if given, else the local one.
    private var expansion: Binding<Bool> {
        externalExpanded ?? $localExpanded
    }

    private var showingRaw: Bool { reveal && !finding.matchText.isEmpty }

    /// What "Copy" puts on the pasteboard, and how the menu item labels itself.
    ///
    /// Gated on `showingRaw` — what the row IS showing — never on whether
    /// `matchText` merely happens to be populated. Those differ: reveal is
    /// per-entry in the UI but per-FILE in the model, because `revealValues(for:)`
    /// re-scans the whole file with `showMatch: true` and stores the result for
    /// every finding in it. So a sibling row can hold plaintext while rendering the
    /// mask and the label "Hidden" — and copying on mere presence handed out that
    /// row's secret while the UI said it was hidden.
    ///
    /// Exposed (not private) as the seam these two are pinned by: the copy lives in
    /// a `.contextMenu` closure that a unit test cannot invoke, so the decision has
    /// to be readable from outside the view or it goes untested. `RevealCopyGateTests`
    /// fails if either reverts to keying off `matchText`.
    var copyPayload: String { showingRaw ? finding.matchText : finding.masked }
    var copyLabel: String { showingRaw ? "Copy Value" : "Copy Masked Value" }

    /// The small line under the value on a closed row, or nil for none.
    ///
    /// A list of findings from many files passes `fileContext`, which names the file
    /// and where in it. A single file's list passes nothing, and the row then shows a
    /// caption only for a value found in a file stored inside this one ("Embedded
    /// picture image1.jpg"). A document that holds one picture twice lists each of the
    /// picture's values twice, with the same title, value and level, and this is all a
    /// closed row has to tell the two apart.
    ///
    /// Exposed (not private) for the same reason as `copyPayload`: a unit test cannot
    /// read the body, so the choice has to be readable from outside the view.
    var caption: String? { fileContext ?? finding.location.embeddedPlace }

    /// How many lines the caption may take: as many as it needs (nil is no limit).
    ///
    /// It had one line, cut in the middle, and the middle is where the place starts. In
    /// a list of findings from many files the caption is the file's name and the place.
    /// With a line number ("contacts.csv · line 3") that fits. With a file stored
    /// inside the file it does not: "word-embedded-jpeg.docx · embedded picture
    /// image1.jpg" was drawn as "word-embedded-j…picture image1.jpg", and an attached
    /// file as "word-attached-do…ile attachment.docx", without the words that say what
    /// the place is. At an accessibility text size the place alone was drawn as
    /// "Embed…age1.jpg". Seen on the iPhone simulator (2026-12-10). No test of the
    /// caption's text could show it: the text was whole and the drawing cut it.
    ///
    /// No limit, because a limit cuts the place again for a longer file name or a
    /// larger text size. Two lines hold a file name of about forty characters at the
    /// default size, and at accessibility size L the caption quoted above takes six.
    /// The length is bounded where the text comes from: the file's name by the file
    /// system, the embedded file's name by the facade (120 characters). The row's
    /// title, above it, has no limit either.
    ///
    /// Exposed (not private) for the same reason as `caption`.
    static let captionLineLimit: Int? = nil

    /// Whether the level badge, and the AI's badge with it, goes under the row's text
    /// and not beside it: at the five accessibility text sizes.
    ///
    /// Beside the text, the badge takes its width from the text at every size. At the
    /// largest text size, on a phone, it left the text about a third of the row. "GPS
    /// Location" was drawn as "GPS Lo-catio-n" and "Business Contact" as "Busi-ness
    /// Con-tact". In a list of findings from many files a 67-character file name took
    /// 20 lines of caption, which made that one row two screens tall. Seen on the
    /// iPhone simulator (2026-12-10). Under the text the badge costs a line, and the
    /// text has the row's width.
    ///
    /// The standard sizes keep the badge beside the text: at the largest of them
    /// "Business Contact" still fits on one line there.
    ///
    /// Exposed (not private) for the same reason as `caption`.
    static func badgesGoUnderTheText(at size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }

    /// The largest text size the row's icon grows to. The text goes on growing.
    ///
    /// The icon has a column 24 points wide and grows with the text. At the largest
    /// text size it was drawn wider than the column: the card icon reached the row's
    /// edge on one side and the value's first dot on the other. At this size, the
    /// second of the five accessibility sizes, it clears both. Seen on the iPhone
    /// simulator (2026-12-10); the sizes between the two were not looked at.
    ///
    /// Exposed (not private) for the same reason as `caption`.
    static let largestIconSize: DynamicTypeSize = .accessibility2

    /// Confidence to display: the AI's adjusted value if present, else the engine's.
    private var effectiveConfidence: Confidence { aiVerdict?.suggestedConfidence ?? finding.confidence }

    var body: some View {
        DisclosureGroup(isExpanded: expansion) {
            VStack(alignment: .leading, spacing: 10) {
                // The value. Tap to reveal (when hidden) or hide (when shown).
                LabeledContent {
                    let canToggle = onRequestReveal != nil || onRequestHide != nil
                    Button {
                        if showingRaw { onRequestHide?() } else { onRequestReveal?() }
                    } label: {
                        HStack(spacing: 6) {
                            Text(showingRaw ? finding.matchText : finding.masked)
                                .font(.system(.body, design: .monospaced))
                                // Selection is allowed for a MASKED value but not a
                                // revealed one. Selectable text is copyable with
                                // Cmd-C / Edit > Copy, which goes straight to the
                                // system pasteboard and bypasses SecureClipboard —
                                // so a real secret would be copied with no expiry
                                // timer, no changeCount check, and no terminate or
                                // launch reaper to clear it. The context-menu Copy
                                // below is the only path for a revealed value, and
                                // it enforces all of that (docs/macos-design.md
                                // §2.4 lists this interception as must-fix).
                                .ferretTextSelection(enabled: !showingRaw)
                                .foregroundStyle(showingRaw ? .primary : .secondary)
                            // Reveal asked but value not materialized yet: show a small
                            // spinner so an in-flight reveal isn't invisible.
                            if isRevealing && !showingRaw {
                                ProgressView().controlSize(.mini)
                            } else if canToggle {
                                Image(systemName: showingRaw ? "eye.slash" : "eye")
                                    .font(.caption)
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canToggle || (isRevealing && !showingRaw))
                    .accessibilityLabel(showingRaw ? "Hide value" : "Reveal value")
                    .contextMenu {
                        // Both the value and the label come from the reveal-gated
                        // properties above — see `copyPayload` for why this must not
                        // key off `finding.matchText` being populated.
                        Button {
                            SecureClipboard.copy(copyPayload)
                        } label: {
                            Label(copyLabel, systemImage: "doc.on.doc")
                        }
                        .accessibilityIdentifier("CopyValue")
                    }
                    #if os(macOS)
                    // Selection is off for a revealed value (see above), so say where
                    // Copy lives instead of leaving it looking uncopyable.
                    .help(showingRaw
                          ? "Right-click to copy this value — it is cleared from the clipboard automatically"
                          : "Click to reveal the value")
                    #endif
                } label: {
                    Text(showingRaw ? "Value" : "Hidden")
                }

                // Where the value is: "Line 12" for a value in the file's text. For a
                // value in the file's details, or in a picture or other file stored
                // inside it, "Found in" and the place, because the engine's line there
                // is no line of anything the user can open (FindingLocation). Both
                // arguments are plain strings, so a part name is shown as written and
                // never read as markup.
                LabeledContent(finding.location.label, value: finding.location.value)

                if !finding.verdictLabel.isEmpty {
                    // Label this as the SCANNER's assessment so it never reads as
                    // contradicting the AI second-opinion card below (which is a
                    // separate opinion that may raise or lower the displayed band).
                    LabeledContent("Scanner assessment", value: finding.verdictLabel)
                }

                if !finding.rationale.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Why this was flagged")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Text(finding.rationale)
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 2)
                }

                if let v = aiVerdict { AISecondOpinionView(verdict: v, engine: finding.confidence,
                                                            engineVerdictLabel: finding.verdictLabel,
                                                            onUndo: onUndoAI) }
            }
            .padding(.vertical, 6)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: finding.icon)
                    .foregroundStyle(finding.confidence.color)
                    // The icon stops growing where it stops fitting its column
                    // (`largestIconSize`).
                    .dynamicTypeSize(...Self.largestIconSize)
                    .frame(width: 24)
                if Self.badgesGoUnderTheText(at: dynamicTypeSize) {
                    // An accessibility text size: the badges go under the text, and
                    // the text has the row's width (`badgesGoUnderTheText`).
                    VStack(alignment: .leading, spacing: 6) {
                        closedRowText
                        badges(alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    closedRowText
                    Spacer()
                    badges(alignment: .trailing)
                }
            }
        }
        .onAppear { if startExpanded { expansion.wrappedValue = true } }
    }

    /// The closed row's text: the title, the value, and the caption when there is one.
    private var closedRowText: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(finding.typeTitle).font(.body)
            // Show the value right in the row so toggling Reveal has an
            // immediate, visible effect without expanding each row.
            Text(showingRaw ? finding.matchText : finding.masked)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(showingRaw ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            // Multi-file lists (All Findings) note the source file and where
            // in it; a single file's list notes a file stored inside it. It
            // wraps: on one line the place was cut out (`captionLineLimit`).
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(Self.captionLineLimit)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The level badge, and under it the AI's badge when the AI was asked about this
    /// finding. `alignment` is the side the two line up on.
    private func badges(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            ConfidenceBadge(confidence: effectiveConfidence)
            if let v = aiVerdict { AIStatusBadge(verdict: v) }
            else if aiUnchecked { AINotCheckedBadge() }
        }
    }
}

private extension View {
    /// `.textSelection(.enabled)` and `.textSelection(.disabled)` have DIFFERENT
    /// types, so they cannot be chosen with a ternary — branch on the view.
    @ViewBuilder
    func ferretTextSelection(enabled: Bool) -> some View {
        if enabled {
            self.textSelection(.enabled)
        } else {
            self.textSelection(.disabled)
        }
    }
}
