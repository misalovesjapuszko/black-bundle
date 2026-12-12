import SwiftUI

struct AppDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let appID: UUID

    @State private var showingSigner = false
    @State private var confirmingDelete = false
    @State private var showingPairingSetup = false

    private var app: LibraryApp? {
        model.apps.first(where: { $0.id == appID })
    }

    private var pairingReady: Bool {
        PairingInstaller.hasPairingFile
    }

    var body: some View {
        Group {
            if let app {
                content(app)
            } else {
                ContentUnavailableView(
                    "App removed",
                    systemImage: "trash",
                    description: Text("This app is no longer in your library.")
                )
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
        .navigationTitle(app?.displayName ?? "App")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingSigner) {
            SignFlowView(appID: appID)
        }
        .sheet(isPresented: $showingPairingSetup) {
            PairingSetupView(
                isBusy: model.installingAppID != nil || model.signingSession?.isRunning == true
            )
        }
        .confirmationDialog(
            "Delete \(app?.displayName ?? "this app")?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete app and signed IPA", role: .destructive) {
                if let app { model.deleteApp(app) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The imported IPA, icon, and signed output will be removed from this device.")
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await model.refreshMetadata(appID: appID) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model.metadataLoading.contains(appID))
                .accessibilityLabel("Read app info again")
            }
        }
    }

    private func content(_ app: LibraryApp) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(app)
                actions(app)
                deviceInstallCard

                if model.installingAppID == app.id {
                    InstallProgressCard(
                        phase: model.installPhase ?? "Installing…",
                        uploadProgress: model.installUploadProgress,
                        installProgress: model.installDeviceProgress,
                        pairing: model.installUsesPairing
                    )
                }

                if let metadataError = app.metadataError, app.bundleIdentifier.isEmpty {
                    infoErrorCard(metadataError)
                }

                detailsCard(app)

                if let signedURL = model.signedURL(for: app) {
                    signedCard(app, signedURL: signedURL)
                }

                if let error = app.lastError {
                    errorCard(error)
                }

                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Label("Delete app", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(model.installingAppID == app.id
                          || model.signingSession?.isRunning == true
                          || model.autoRefreshRunning
                          || model.refreshingAppIDs.contains(app.id))
                .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func header(_ app: LibraryApp) -> some View {
        VStack(spacing: 11) {
            AppIconView(app: app, size: 96)
                .padding(.top, 6)

            Text(app.displayName)
                .font(.title.bold())
                .multilineTextAlignment(.center)

            Text(app.bundleIdentifier.isEmpty ? "Bundle identifier not read" : app.bundleIdentifier)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)

            HStack(spacing: 8) {
                if model.metadataLoading.contains(app.id) {
                    StatusBadge(kind: .reading)
                } else if model.isProfileExpired(app) {
                    StatusBadge(kind: .expired)
                } else if model.isRefreshDue(app) {
                    StatusBadge(kind: .refresh)
                } else if app.installedAt != nil {
                    StatusBadge(kind: .installed)
                } else if model.signedURL(for: app) != nil {
                    StatusBadge(kind: .signed)
                } else {
                    StatusBadge(kind: .unsigned)
                }

                if !app.version.isEmpty {
                    Text("v\(app.version)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var canInstall: Bool {
        pairingReady || model.directInstallEnabled
    }

    @ViewBuilder
    private func actions(_ app: LibraryApp) -> some View {
        if let signedURL = model.signedURL(for: app) {
            VStack(spacing: 10) {
                if canInstall {
                    Button {
                        model.install(appID: app.id)
                    } label: {
                        HStack(spacing: 8) {
                            if model.installingAppID == app.id {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "arrow.down.app.fill")
                            }
                            Text(model.installingAppID == app.id ? "Installing…" : "Install on this device")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.installingAppID != nil
                              || model.signingSession?.isRunning == true
                              || model.autoRefreshRunning
                              || !model.refreshingAppIDs.isEmpty)
                } else {
                    ShareLink(item: signedURL) {
                        Label("Share signed IPA", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                HStack(spacing: 10) {
                    Button {
                        showingSigner = true
                    } label: {
                        Label("Sign again", systemImage: "signature")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.installingAppID != nil
                              || model.autoRefreshRunning
                              || model.refreshingAppIDs.contains(app.id))

                    if canInstall {
                        ShareLink(item: signedURL) {
                            Label("Share IPA", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if canInstall {
                    Text(pairingReady
                         ? "Install uses the built-in local tunnel. Keep Black Bundle open until the installation finishes."
                         : "Install uses the advanced direct installer. This build must have the mobile installation entitlement.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    Text("Signing is complete. Installation setup is optional — share the signed IPA or set it up in Device install.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        } else {
            VStack(spacing: 9) {
                Button {
                    showingSigner = true
                } label: {
                    Label("Sign this IPA", systemImage: "signature")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(((model.credentials.isEmpty || model.profiles.isEmpty) && model.appleAccount == nil)
                          || model.installingAppID != nil
                          || model.autoRefreshRunning
                          || model.refreshingAppIDs.contains(app.id))

                if app.bundleIdentifier.isEmpty {
                    Text("App info was not read. Enter the bundle identifier in the signing screen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else if model.credentials.isEmpty || model.profiles.isEmpty {
                    Text("Sign in with your Apple Account in Store, or import a signing certificate and profile from Settings → Manual signing files.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    private var deviceInstallCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: pairingReady ? "checkmark.shield.fill" : "link.badge.plus")
                .font(.title3)
                .foregroundStyle(pairingReady ? Color.green : Color.indigo)
                .frame(width: 38, height: 38)
                .background(
                    (pairingReady ? Color.green : Color.indigo).opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("Device install")
                    .font(.subheadline.bold())
                Text(pairingReady
                     ? "Pairing file found. Install uses the built-in local tunnel."
                     : "Set up a pairing file to use the built-in on-device installer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            Button(pairingReady ? "Manage" : "Set up") {
                showingPairingSetup = true
            }
            .font(.caption.bold())
            .buttonStyle(.bordered)
            .disabled(model.installingAppID != nil || model.signingSession?.isRunning == true)
        }
        .surfaceCard(padding: 14)
    }

    private func detailsCard(_ app: LibraryApp) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Details")
                .font(.headline)
            InfoRow("Version", app.version.isEmpty ? "—" : app.version)
            InfoRow("Bundle ID", app.bundleIdentifier.isEmpty ? "—" : app.bundleIdentifier, monospaced: true)
            InfoRow("Size", Formatters.bytes(app.sizeBytes))
            InfoRow("Imported", Formatters.date(app.importedAt))
            InfoRow("Original file", app.fileName)
        }
        .surfaceCard()
    }

    private func signedCard(_ app: LibraryApp, signedURL: URL) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Signed output", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Spacer()
                Text(Formatters.bytes(fileSize(signedURL)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            InfoRow("Signed", Formatters.date(app.signedAt))
            InfoRow("Bundle ID", app.signedBundleIdentifier ?? "—", monospaced: true)
            if let version = app.signedVersion, !version.isEmpty {
                InfoRow("Version", version)
            }
            InfoRow("Certificate", app.signedCredentialName ?? "—")
            InfoRow("Profile", app.signedProfileName ?? "—")
            InfoRow("Profile expires", Formatters.date(app.signedProfileExpiration))

            if let refreshStatus = model.refreshStatusText(for: app) {
                Text(refreshStatus)
                    .font(.caption)
                    .foregroundStyle(refreshStatus.hasPrefix("Profile expired") || refreshStatus.hasPrefix("Refresh due")
                                     ? Color.orange
                                     : Color.secondary)
            }

            if app.refreshOptions != nil {
                Button {
                    model.refreshNow(appID: app.id)
                } label: {
                    HStack(spacing: 8) {
                        if model.refreshingAppIDs.contains(app.id) {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(model.refreshingAppIDs.contains(app.id) ? "Refreshing…" : "Refresh now")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.refreshingAppIDs.contains(app.id)
                          || model.autoRefreshRunning
                          || model.installingAppID != nil
                          || model.signingSession?.isRunning == true)
            } else {
                Text("Sign this app again with a certificate and profile to enable refresh reminders and one-tap refresh.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let lastRefreshed = app.lastRefreshedAt {
                InfoRow("Last refreshed", Formatters.date(lastRefreshed))
            }

            if let installedAt = app.installedAt {
                InfoRow("Install requested", Formatters.date(installedAt))
            }

            ShareLink(item: signedURL) {
                Label("Share signed IPA", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .padding(.top, 2)
        }
        .surfaceCard()
    }

    private func infoErrorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("App info could not be read", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.bold())
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Try again") {
                Task { await model.refreshMetadata(appID: appID) }
            }
            .font(.caption.bold())
        }
        .surfaceCard()
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Last signing attempt failed", systemImage: "xmark.octagon.fill")
                .font(.subheadline.bold())
                .foregroundStyle(.red)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .surfaceCard()
    }

    private func fileSize(_ url: URL) -> Int64 {
        let attributes = try? AppPaths.fileManager.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
