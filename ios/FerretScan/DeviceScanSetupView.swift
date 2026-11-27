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
    /// Where the picker should open for the tile that was tapped; nil for "Add a Folder".
    @State private var pickerStart: URL?
    /// The tile tapped most recently, so the hint under the tiles describes the place the
    /// user is actually looking for (after a cancelled picker, for instance).
    @State private var lastSuggested: SuggestedLocation = .downloads
    /// The folders currently granted, loaded once from the stored bookmarks and kept in
    /// step with every pick and removal made here. Read from the store rather than from
    /// picks made in THIS session only — the reason the sheet used to say "Add a Folder"
    /// while a folder was already in use.
    @State private var grantedFolders: [URL]

    init(settings: ScanSettings, onFolderGranted: @escaping (URL) -> Void,
         onStart: @escaping () -> Void) {
        _settings = ObservedObject(wrappedValue: settings)
        self.onFolderGranted = onFolderGranted
        self.onStart = onStart
        // Loaded here, not in onAppear: the Start button is `.disabled(!hasAnySource)`,
        // and a first frame with an empty list would flash it disabled for a user who
        // set a folder up weeks ago.
        _grantedFolders = State(initialValue: settings.resolveBookmarks())
    }

    private var hasAnySource: Bool {
        photoAccess.canScan || !grantedFolders.isEmpty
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
                FolderPicker(startingAt: pickerStart) { url in
                    showingFolderPicker = false
                    guard let url else { return }
                    // Mirror what ScanSettings.saveBookmark does: a folder granted again
                    // moves to the end instead of appearing twice.
                    grantedFolders.removeAll { $0.standardizedFileURL.path == url.standardizedFileURL.path }
                    grantedFolders.append(url)
                    onFolderGranted(url)
                }
            }
        }
    }

    private func openPicker(at location: SuggestedLocation?) {
        if let location { lastSuggested = location }
        pickerStart = location?.startingURL
        showingFolderPicker = true
    }

    private func remove(_ url: URL) {
        settings.forgetBookmark(for: url)
        grantedFolders.removeAll { $0.standardizedFileURL.path == url.standardizedFileURL.path }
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

    private var foldersStep: some View {
        // "Folders", plural, now that every granted folder is kept (issue #78). The
        // list below is the whole truth of what a device scan covers on disk, and each
        // row can be removed, so nothing is ever replaced silently.
        stepCard(number: "2", title: "Folders", icon: "folder.badge.plus",
                 blurb: "iOS can't find your folders by itself — no app can read a folder "
                      + "you haven't pointed it at. Pick each one once and Ferret Scan can "
                      + "re-scan all of them any time.") {
            VStack(alignment: .leading, spacing: 8) {
                if grantedFolders.isEmpty {
                    Label("No folder added yet", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                } else {
                    ForEach(grantedFolders, id: \.standardizedFileURL.path) { url in
                        HStack {
                            Label(url.lastPathComponent.displaySafe, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                remove(url)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Remove \(url.lastPathComponent.displaySafe)")
                        }
                    }
                    Text("Scan My Device covers every folder listed here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Named places, as tiles that open the picker there, because "pick a
                // folder" is useless advice if you don't know iOS keeps downloads
                // somewhere non-obvious. Shown until the first folder is granted; after
                // that the plain button is enough and the list above carries the state.
                if grantedFolders.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(SuggestedLocation.allCases) { location in
                            Button {
                                openPicker(at: location)
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: location.icon).font(.title3)
                                    Text(location.title).font(.caption2).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("SuggestedFolder-\(location.rawValue)")
                        }
                    }
                    // The hint that goes with the tiles, so a picker that opened
                    // somewhere else still leaves the user one step from the folder.
                    Text(lastSuggested.hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button(grantedFolders.isEmpty ? "Add a Folder" : "Add Another Folder") {
                    openPicker(at: nil)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("AddFolder")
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
