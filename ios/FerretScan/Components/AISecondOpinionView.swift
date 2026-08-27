// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Why the AI second opinion can't run here, shown in place of
/// `AIDoubleCheckRow` when the user has the feature ENABLED but the device
/// can't currently provide it (Apple Intelligence off, model still downloading,
/// unsupported OS/hardware). Without this the control simply vanished, which
/// reads as a missing feature rather than an unmet prerequisite.
struct AIUnavailableNote: View {
    let capability: AICapability

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("AI second opinion unavailable")
                    .font(.subheadline.bold())
                    .foregroundStyle(.secondary)
                Text(capability.explanation)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("AIUnavailable")
    }
}

/// The "Double-check with AI" control + per-scan Undo, shared by the folder-scan
/// file detail and the photo detail so both read identically. The caller supplies
/// the counts (checked / total), the busy flag, the noun for the undo label
/// ("file" / "photo"), and the verify/undo actions — everything else is identical.
struct AIDoubleCheckRow: View {
    let checkedCount: Int
    let totalCount: Int
    let isVerifying: Bool
    /// Noun for the per-scan undo label, e.g. "file" or "photo".
    let undoNoun: String
    let onCheck: () -> Void
    let onUndo: () -> Void
    /// Live progress while verifying: (# findings judged so far, total sent).
    /// (0, 0) means "no live progress" — falls back to a plain spinner.
    var progress: (done: Int, total: Int) = (0, 0)
    /// Retry action for residual unchecked findings; nil hides the retry banner.
    var onRetryUnchecked: (() -> Void)? = nil

    /// True when the AI ran but left ≥1 revealed finding unchecked.
    private var hasUnchecked: Bool { checkedCount > 0 && checkedCount < totalCount }

    var body: some View {
        VStack(spacing: 8) {
            Button(action: onCheck) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(checkedCount > 0 ? "Re-check with AI" : "Double-check with AI")
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if isVerifying { ProgressView() }
                }
                // Whole row tappable — the Spacer was a dead zone.
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isVerifying)
            .accessibilityIdentifier("AIDoubleCheck")

            // Honest coverage gap: some revealed findings couldn't be verified.
            // Never silent — offer a retry (the real cross-window recovery).
            if hasUnchecked && !isVerifying, let onRetryUnchecked {
                Button(action: onRetryUnchecked) {
                    HStack(spacing: 6) {
                        Image(systemName: "minus.circle").foregroundStyle(.secondary)
                        Text("AI checked \(checkedCount) of \(totalCount) — \(totalCount - checkedCount) couldn’t be verified.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Retry").font(.caption.bold()).foregroundStyle(.tint)
                        Spacer()
                    }
                    // Whole row tappable — the trailing Spacer was a dead zone.
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // Per-scan undo: revert every AI adjustment on this file/photo at once.
            if checkedCount > 0 && !isVerifying {
                Button(role: .destructive, action: onUndo) {
                    Label("Undo AI for this \(undoNoun)", systemImage: "arrow.uturn.backward")
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
        }
    }

    private var subtitle: String {
        if isVerifying {
            // progress.done is the cumulative count of findings actually resolved,
            // so show it directly (+1 to read as "working on the next one", capped
            // at the total). Before any land it reads "1 of N", then advances.
            return progress.total > 0
                ? "Double-checking \(min(progress.done + 1, progress.total)) of \(progress.total)…"
                : "Double-checking on-device…"
        }
        if checkedCount > 0 {
            return "AI reviewed \(checkedCount) of \(totalCount) — on-device"
        }
        return "On-device second opinion — may raise or lower a finding’s risk"
    }
}

/// Compact "AI ↑/↓/✓/?" status shown at a finding's trailing edge once the AI has
/// reviewed it: up = raised (red), down = lowered (orange), check = agreed,
/// question = unsure. Shared by folder and photo rows so the at-a-glance signal is
/// identical everywhere. The full reasoning lives in `AISecondOpinionView`.
struct AIStatusBadge: View {
    let verdict: AIVerdict

    var body: some View {
        // Raise-only: didUpRank is the sole band change. likelyTest never lowers
        // the band now — it's an advisory flag (orange "AI ⚑"), not a down-arrow,
        // so the badge never implies the AI demoted a finding.
        let (text, tint): (String, Color) =
            verdict.didUpRank ? ("AI ↑", .red)
            : verdict.assessment == .likelyTest ? ("AI ⚑", .orange)
            : verdict.assessment == .unsure ? ("AI ?", .secondary)
            : ("AI ✓", .secondary)
        Label(text, systemImage: "sparkles")
            .labelStyle(.titleAndIcon)
            .font(.caption2.bold())
            .foregroundStyle(tint)
    }
}

/// Shown at a finding's trailing edge when it was sent to the AI but got NO
/// verdict back (the model failed/abstained even after retry). Deliberately
/// severity-NEUTRAL — muted gray `minus.circle`, never green and never a
/// checkmark — so it reads as "we couldn't get a second opinion here (trust the
/// engine's band)", NOT as "AI cleared this". Distinct from "AI ?" (`.unsure`),
/// which means the model DID answer "can't tell".
struct AINotCheckedBadge: View {
    var body: some View {
        Label("Not checked", systemImage: "minus.circle")
            .labelStyle(.titleAndIcon)
            .font(.caption2.bold())
            .foregroundStyle(.tertiary)
    }
}

/// Shared AI second-opinion block — used by both the folder-scan finding detail
/// and the photo detail, so the two show identical "agrees / lowered / raised"
/// language with the engine's original always kept alongside.
struct AISecondOpinionView: View {
    let verdict: AIVerdict
    let engine: Confidence
    var engineVerdictLabel: String = ""
    /// Optional per-finding undo — reverts this row to the engine's confidence.
    var onUndo: (() -> Void)? = nil

    var body: some View {
        let v = verdict
        let headline: String = {
            // Raise-only: the AI can raise the band, never lower it. A likelyTest
            // opinion is ADVISORY — it doesn't move the band — so it's phrased as a
            // suggestion, not an authoritative "lowered from … to …".
            if v.didUpRank { return "AI raised this from \(v.engineConfidence.label) to \(v.suggestedConfidence.label)" }
            switch v.assessment {
            case .highRisk: return "AI agrees this is high-risk"
            case .real: return "AI agrees this looks real"
            case .likelyTest: return "AI suspects this is test / placeholder data"
            case .unsure: return "AI wasn’t sure"
            }
        }()
        let reason: String = {
            if !v.reason.isEmpty { return v.reason }
            if v.didUpRank { return "The AI judged this more likely to be a real, high-risk value." }
            if v.assessment == .likelyTest { return "The AI judged this to be test or placeholder data." }
            return ""
        }()
        // likelyTest is advisory (orange note, no band change); only an actual
        // up-rank is red. Everything else is neutral.
        let tint: Color = v.didUpRank ? .red : (v.assessment == .likelyTest ? .orange : .primary)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(.tint)
                Text("AI second opinion").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                if let onUndo {
                    Button("Undo", action: onUndo)
                        .font(.caption2.bold())
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                } else {
                    Text("on-device").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Label(headline, systemImage: v.assessment.icon)
                .font(.footnote.bold())
                .foregroundStyle(tint)
            if !reason.isEmpty {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // For an advisory likelyTest note, spell out that the risk band is
            // unchanged — the AI's suspicion is informational, the engine's band stands.
            Text(v.assessment == .likelyTest && !v.didAdjust
                 ? "Engine: \(engine.label)\(engineVerdictLabel.isEmpty ? "" : " · \(engineVerdictLabel)") — risk level unchanged (advisory only)"
                 : "Engine: \(engine.label)\(engineVerdictLabel.isEmpty ? "" : " · \(engineVerdictLabel)") — always kept")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.top, 2)
    }
}
