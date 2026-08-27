// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import SwiftUI

/// The one-time setup behind the "Scan My Device" button.
///
/// Presented from that button rather than as a separate onboarding screen, so Home has
/// exactly ONE call to action in every state — before setup, mid-scan and after. An
/// onboarding flow the user can dismiss leaves Home with a button that does nothing,
/// which is the state this design exists to remove.
///
/// It asks for exactly two things and explains why, because both are genuine grants and
/// a user who does not understand a permission prompt denies it.
struct DeviceScanSetupView: View {
    @ObservedObject var settings: ScanSettings
    /// Called with the folder the user granted, so the caller can persist the bookmark
    /// (the caller owns the ScanViewModel, this sheet does not).
    var onFolderGranted: (URL) -> Void
    var onStart: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var photoAccess = PhotoLibraryAccess.current
    @State private var showingFolderPicker = false
    @State private var grantedFolderName: String?

    private var hasAnySource: Bool {
        photoAccess.canScan || settings.resolveBookmark() != nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Ferret Scan looks for sensitive data that's already on your device — "
                         + "and never sends any of it anywhere.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    photosStep
                    foldersStep

                    // Said plainly rather than buried in a footnote: this is the one
                    // claim the whole product rests on, and it is the reason a user
                    // should be willing to grant the two things above.
                    Label("Everything is scanned on this device. No account, no network.",
                          systemImage: "lock.shield")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Set Up Your Scan")
            .ferretInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    dismiss()
                    onStart()
                } label: {
                    Text(hasAnySource ? "Start Scan" : "Choose Something to Scan")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                // Disabled rather than hidden: a missing button reads as a broken
                // screen, whereas a dimmed one with two obvious steps above it reads
                // as "do one of these first".
                .disabled(!hasAnySource)
                .padding()
                .background(.bar)
                .accessibilityIdentifier("StartDeviceScan")
            }
            .sheet(isPresented: $showingFolderPicker) {
                FolderPicker { url in
                    showingFolderPicker = false
                    guard let url else { return }
                    grantedFolderName = url.lastPathComponent
                    onFolderGranted(url)
                }
            }
        }
    }

    // MARK: - Steps

    private var photosStep: some View {
        stepCard(number: "1", title: "Photos", icon: "photo.on.rectangle.angled",
                 blurb: "Screenshots of logins, photos of IDs and cards — the most common "
                      + "place a secret hides, and the hardest to find by hand.") {
            switch photoAccess {
            case .granted:
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline)
            case .notAsked:
                Button("Allow Photos") {
                    Task { photoAccess = await PhotoLibraryAccess.request() }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("AllowPhotos")
            case .denied:
                // iOS will not re-prompt once refused, so offering the button again
                // would do nothing and read as broken. Send them where it can change.
                VStack(alignment: .leading, spacing: 6) {
                    Label("Not allowed", systemImage: "xmark.circle")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                    Link("Open Settings to allow", destination: URL(string: UIApplication.openSettingsURLString)!)
                        .font(.footnote)
                }
            }
        }
    }

    /// The folder currently granted, if any. Read from the stored bookmark rather than
    /// from `grantedFolderName`, which only knows about a pick made in THIS session — the
    /// reason the sheet used to say "Add a Folder" while a folder was already in use.
    private var currentFolderName: String? {
        grantedFolderName ?? settings.resolveBookmark()?.lastPathComponent
    }

    private var foldersStep: some View {
        // "Folder", singular. Only ONE is stored (a single `lastFolderBookmark`), so a
        // plural title promised accumulation the app does not do — and picking a second
        // folder silently REPLACED the first, with nothing on screen saying so.
        stepCard(number: "2", title: "Folder", icon: "folder.badge.plus",
                 blurb: "iOS won't let any app read your files without you pointing at them "
                      + "first. Pick a folder once and Ferret Scan can re-scan it any time.") {
            VStack(alignment: .leading, spacing: 8) {
                if let name = currentFolderName {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Currently scanning: \(name)")
                            // The single-folder limit, stated where the consequence
                            // lands. Silently swapping the folder someone set up weeks
                            // ago is the kind of thing they only notice when a scan comes
                            // back suspiciously clean.
                            Text("Only one folder is supported — choosing another replaces this one.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    .font(.subheadline)
                } else {
                    Label("No folder added yet", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                }
                Button(currentFolderName == nil ? "Add a Folder" : "Choose a Different Folder") {
                    showingFolderPicker = true
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("AddFolder")
                // Named suggestions, because "pick a folder" is useless advice if you
                // don't know iOS keeps downloads somewhere non-obvious.
                Text("Try On My iPhone → Downloads, or a folder in iCloud Drive.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func stepCard<Content: View>(number: String, title: String, icon: String,
                                        blurb: String,
                                        @ViewBuilder control: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                Text("\(number). \(title)").font(.headline)
            }
            Text(blurb)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            control()
        }
        .padding()
        .background(Color.ferretCardBackground, in: RoundedRectangle(cornerRadius: 12))
    }
}
#endif
