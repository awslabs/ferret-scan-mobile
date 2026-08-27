// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// The "About" + "More" footer of Settings: legal/informational rows (Terms,
/// Privacy, Licenses, Version) and sharing. Kept out of SettingsView to keep
/// that file focused on scan/detector configuration.
///
/// Everything here is on-device and offline: Privacy/Terms/Licenses are in-app
/// text (no hosted URLs, matching the app's no-network story), and "Share the
/// app" shares a text blurb with no link (there is no App Store URL yet).
struct AboutSections: View {
    @State private var shareItems: [Any]?

    var body: some View {
        Section {
            NavigationLink {
                LegalTextView(title: "Terms & Conditions", markdown: AboutContent.terms)
            } label: {
                Label("Terms & Conditions", systemImage: "doc.text")
            }
            NavigationLink {
                LegalTextView(title: "Privacy Policy", markdown: AboutContent.privacy)
            } label: {
                Label("Privacy Policy", systemImage: "lock")
            }
            NavigationLink {
                LicensesView()
            } label: {
                Label("Licenses", systemImage: "list.bullet.rectangle")
            }
            HStack {
                Label("Version", systemImage: "info.circle")
                Spacer()
                Text(AboutContent.versionString)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Label("Engine", systemImage: "bolt")
                Spacer()
                // Show the human-readable engine release (e.g. "v2.1.2") rather
                // than the commit hash — the hash is still recorded in
                // EngineVersion.sha for provenance, but the version is what users
                // recognize and can match against release notes.
                Text(EngineVersion.version)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("About")
        }

        Section {
            // Opens the repo in the browser. A Link (not a Button + openURL) so the
            // row gets the platform's own external-link affordance and VoiceOver
            // announces it as a link rather than a button that mysteriously leaves
            // the app.
            Link(destination: AboutContent.repoURL) {
                Label("Star us on GitHub", systemImage: "star")
            }
            .accessibilityIdentifier("StarOnGitHub")
            Button {
                shareItems = [AboutContent.shareText]
            } label: {
                Label("Share the app", systemImage: "square.and.arrow.up")
            }
        } header: {
            Text("More")
        } footer: {
            madeWithFooter
        }
        // Presented via the UIKit helper, NOT a nested `.sheet`: these sections live
        // inside SettingsView, which is itself presented as a sheet. A sibling
        // `.sheet` here competes for the same per-host presentation slot, so the
        // share sheet appeared and was torn down again within a frame.
        .shareSheet(items: $shareItems)
    }

    /// "Made with 💜 …" centered footer, mirroring the reference layout.
    private var madeWithFooter: some View {
        HStack {
            Spacer()
            Text("Made with 💜 🇺🇸 — on-device, private by design.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.top, 8)
    }
}

/// Static About/legal content. Kept in code (not remote) so it works offline and
/// ships with the binary; sourced from the app's documented on-device model.
enum AboutContent {
    /// The public repo. A `staticString` initializer would still be optional, so
    /// this is built once here and force-unwrapped ONLY because the literal is a
    /// compile-time constant that cannot fail to parse — doing it in the view body
    /// would put a crash risk on a code path a reviewer has to re-check every time.
    static let repoURL = URL(string: "https://github.com/awslabs/ferret-scan-mobile")!

    static var versionString: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(short) (\(build))"
    }

    #if os(macOS)
    static let shareText =
        "Ferret Scan — find sensitive data (PII, secrets, credit cards, SSNs) in your files and photos, entirely on-device. No account, no network, nothing leaves your Mac."
    #else
    static let shareText =
        "Ferret Scan — find sensitive data (PII, secrets, credit cards, SSNs) in your files and photos, entirely on-device. No account, no network, nothing leaves your device."
    #endif

    static let terms = """
    **Ferret Scan — Terms & Conditions**

    Ferret Scan is provided "as is", without warranty of any kind, express or \
    implied. It is a tool to help you find potentially sensitive data on your \
    own device; it does not guarantee that it will find every instance of \
    sensitive data, and you remain responsible for how you handle your files.

    **On-device only.** Scanning runs entirely on your device. The app has no \
    account, no backend, and does not transmit the contents of your files, \
    photos, or scan results anywhere.

    **Your responsibility.** You are responsible for the files you choose to \
    scan and for any action you take based on the results.

    **License.** The app is open source under the Apache License 2.0. See the \
    Licenses screen for details.

    By using Ferret Scan you acknowledge these terms.
    """

    // MUST stay factually true of the SHIPPED build, and in step with the Android
    // text in About.kt. This previously said "your data never leaves your device"
    // and "there is no personal data for us to access" — written when the app had no
    // network capability at all. Anonymous usage telemetry (SPEC §2.14) made both
    // sentences false for a build with a TelemetryDeck App ID injected, so the
    // scanning promise is now stated precisely (nothing a scan touches leaves) and
    // the one exception is disclosed rather than contradicted.
    // Precision-worded per platform: every sentence MUST stay factually true of
    // the SHIPPED build. The macOS text differs where the platform genuinely
    // does (clipboard expiry is app-enforced with no Universal Clipboard
    // exclusion; at-rest protection is FileVault + owner-only permissions, not
    // iOS Data Protection classes) — the honest-downgrade rule from
    // docs/macos-design.md §5.
    #if os(macOS)
    static let privacy = """
    **Ferret Scan — Privacy Policy**

    **The short version: nothing a scan touches ever leaves your device.**

    - **On-device scanning.** All detection runs locally on your Mac. File \
    contents, photos, file names, folder paths, and findings are never uploaded \
    or sent off-device.
    - **No account, no backend.** The app has no login, and no server holds your \
    data.
    - **What's stored on your Mac.** Your scan history (masked findings and \
    the folders you scanned) and your settings are stored locally in the app's \
    private container with owner-only permissions, excluded from Time Machine \
    backups. Turn on FileVault to encrypt them (and everything else) at rest. \
    You can clear the history at any time from the Insights screen.
    - **Revealed values.** A raw value is only shown when you explicitly click \
    Reveal, is kept in memory only, and is cleared when you switch to another \
    app, lock the screen, or close the window. Copied values are cleared from \
    the clipboard by the app after your chosen interval; until then macOS may \
    sync them to your other devices via Universal Clipboard.
    - **Anonymous usage statistics.** This build may send anonymous, aggregated \
    usage statistics (TelemetryDeck) so we can see which features are used and \
    where errors happen: event names, coarse count ranges (for example \
    "11-25 files"), and yes/no flags. It can never include file names, folder \
    paths, photo content, or anything a scan finds — the app has no way to put \
    that data into a statistic. No IP addresses are stored and there is no \
    cross-app tracking. Settings shows whether this build has it active.

    Beyond those anonymous statistics, there is no personal data for us to \
    access, sell, or share.
    """
    #else
    static let privacy = """
    **Ferret Scan — Privacy Policy**

    **The short version: nothing a scan touches ever leaves your device.**

    - **On-device scanning.** All detection runs locally on your iPhone. File \
    contents, photos, file names, folder paths, and findings are never uploaded \
    or sent off-device.
    - **No account, no backend.** The app has no login, and no server holds your \
    data.
    - **What's stored on your device.** Your scan history (masked findings and \
    the folders you scanned) and your settings are stored locally, protected \
    at rest, and excluded from device backups. You can clear the history at any \
    time from the Insights screen.
    - **Revealed values.** A raw value is only shown when you explicitly tap \
    Reveal, is kept in memory only, and is cleared when you leave or background \
    the app. Copied values can be auto-cleared from the clipboard (see Privacy \
    settings) and never sync to your other devices.
    - **Anonymous usage statistics.** This build may send anonymous, aggregated \
    usage statistics (TelemetryDeck) so we can see which features are used and \
    where errors happen: event names, coarse count ranges (for example \
    "11-25 files"), and yes/no flags. It can never include file names, folder \
    paths, photo content, or anything a scan finds — the app has no way to put \
    that data into a statistic. No IP addresses are stored and there is no \
    cross-app tracking. Settings shows whether this build has it active.

    Beyond those anonymous statistics, there is no personal data for us to \
    access, sell, or share.
    """
    #endif
}

/// Renders a block of Markdown-ish text as a simple scrollable legal page.
private struct LegalTextView: View {
    let title: String
    let markdown: String

    var body: some View {
        ScrollView {
            Text(LocalizedStringKey(markdown))
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(title)
        .ferretInlineTitle()
    }
}

/// Open-source acknowledgements. The app itself is Apache-2.0; this also credits
/// the bundled third-party dependency.
private struct LicensesView: View {
    var body: some View {
        List {
            Section {
                Text("Ferret Scan")
                    .font(.headline)
                Text("© Amazon.com, Inc. or its affiliates.\nLicensed under the Apache License, Version 2.0.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("This app")
            }

            Section {
                Text("The detection engine (ferret-scan) is Apache-2.0, © Amazon.com, Inc.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Engine")
            }
        }
        .navigationTitle("Licenses")
        .ferretInlineTitle()
    }
}
