// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
import Foundation

/// Canned AI verifier behind the -aiStub launch flag: reports .available and
/// returns deterministic verdicts, so the AI second-opinion UI (the reveal-gated
/// "Double-check with AI" row, verdict cards, undo) can be exercised and
/// screenshot-verified on machines without Apple Intelligence. Mirrors the unit
/// tests' MockVerifier; compiled out of Release entirely.
struct DebugStubVerifier: FindingVerifier {
    var capability: AICapability = .available

    func verify(_ inputs: [FindingInput]) async -> [String: AIVerdict] {
        var out: [String: AIVerdict] = [:]
        for f in inputs {
            // Vary the verdict by detector so the UI shows both a down-rank and
            // a keep — the two visually distinct verdict cards.
            let a: AIAssessment = f.type.localizedCaseInsensitiveContains("card")
                ? .likelyTest : .real
            out[f.id] = AIVerdict(
                assessment: a, reason: "Stubbed verdict (-aiStub debug flag).",
                engineConfidence: f.engineConfidence,
                suggestedConfidence: AIVerdict.adjusted(engine: f.engineConfidence, for: a))
        }
        return out
    }

    /// Install the stub when -aiStub / -aiStubUnavailable is present. Call once at
    /// app init. The unavailable variant makes the "why AI can't run" note
    /// deterministic on ANY machine, including one with Apple Intelligence on.
    static func installIfRequested() {
        if LaunchOptions.aiStub {
            AIVerifier.override = DebugStubVerifier()
        } else if LaunchOptions.aiStubUnavailable {
            AIVerifier.override = DebugStubVerifier(capability: .appleIntelligenceNotEnabled)
        }
    }
}
#endif
