import SwiftUI

struct SignFlowView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let appID: UUID

    @State private var credentialID: UUID?
    @State private var profileID: UUID?
    @State private var bundleID = ""
    @State private var displayName = ""
    @State private var version = ""
    @State private var minimumOS = ""
    @State private var removeExtensions = false
    @State private var removeWatchApps = false
    @State private var removeUISupportedDevices = false
    @State private var enableDocuments = false
    @State private var fastMode = true
    @State private var forceRebuild = false
    @State private var didSeed = false
    @State private var preflight: SignPreflight?
    @State private var checking = false
    @State private var preflightKeyUsed = ""
    @State private var seededDisplayName = ""
    @State private var seededVersion = ""
    @State private var preparingAppleProfile = false
    @State private var showingAppleAccount = false

    private var app: LibraryApp? {
        model.apps.first(where: { $0.id == appID })
    }

    private var session: SigningSession? {
        guard let session = model.signingSession, session.appID == appID else { return nil }
        return session
    }

    private var isSigning: Bool {
        session?.isRunning == true
    }

    private var canSign: Bool {
        app != nil
            && credentialID != nil
            && profileID != nil
            && preflight?.isReady == true
            && preflightKeyUsed == preflightKey
            && !checking
            && !isSigning
            && !model.autoRefreshRunning
            && model.refreshingAppIDs.isEmpty
    }

    private var preflightKey: String {
        "\(credentialID?.uuidString ?? "-")|\(profileID?.uuidString ?? "-")|\(bundleID)"
    }

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Group {
                if let session {
                    SigningRunView(session: session)
                } else {
                    form
                }
            }
            .navigationTitle(session == nil ? "Sign IPA" : "Signing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if session == nil {
                        Button("Cancel") { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let session {
                        if !session.isRunning {
                            Button("Done") {
                                model.clearSigningSession()
                                dismiss()
                            }
                        }
                    } else {
                        Button("Sign") { startSigning() }
                            .disabled(!canSign)
                    }
                }
            }
            .interactiveDismissDisabled(isSigning)
            .alert(item: Binding(
                get: { model.alert },
                set: { model.alert = $0 }
            )) { alert in
                Alert(
                    title: Text(alert.title),
                    message: Text(alert.message),
                    dismissButton: .default(Text("OK"))
                )
            }
            .onAppear { seed() }
            .sheet(isPresented: $showingAppleAccount) {
                AppleAccountView()
            }
            .onChange(of: app?.bundleIdentifier) { _, newValue in
                if bundleID.isEmpty, let newValue, !newValue.isEmpty {
                    bundleID = newValue
                }
            }
            .onChange(of: app?.displayName) { _, newValue in
                guard let newValue, !newValue.isEmpty, displayName == seededDisplayName else { return }
                displayName = newValue
                seededDisplayName = newValue
            }
            .onChange(of: app?.version) { _, newValue in
                guard let newValue, !newValue.isEmpty, version == seededVersion else { return }
                version = newValue
                seededVersion = newValue
            }
            .task(id: preflightKey) {
                await updatePreflight()
            }
            .onDisappear {
                if let session = model.signingSession,
                   session.appID == appID,
                   !session.isRunning {
                    model.clearSigningSession()
                }
            }
        }
    }

    // MARK: - Form

    private var form: some View {
        Form {
            Section {
                if model.credentials.isEmpty || model.profiles.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Signing files needed", systemImage: "key.fill")
                            .font(.subheadline.bold())
                        Text("Use your Apple Account or import a .p12 certificate and .mobileprovision profile in Settings → Manual signing files.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if model.appleAccount == nil {
                            Button("Sign in with Apple Account") {
                                showingAppleAccount = true
                            }
                            .font(.caption.bold())
                        } else {
                            Button {
                                prepareAppleAssets()
                            } label: {
                                if preparingAppleProfile {
                                    HStack(spacing: 7) {
                                        ProgressView().controlSize(.small)
                                        Text("Creating profile…")
                                    }
                                } else {
                                    Text("Create profile with Apple Account")
                                }
                            }
                            .font(.caption.bold())
                            .disabled(preparingAppleProfile)
                        }
                        Button("Open Store") {
                            model.tab = .store
                            dismiss()
                        }
                        .font(.caption.bold())
                    }
                    .padding(.vertical, 4)
                } else {
                    if model.appleAccount != nil {
                        Button {
                            prepareAppleAssets()
                        } label: {
                            HStack(spacing: 7) {
                                if preparingAppleProfile {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "person.badge.key")
                                }
                                Text(preparingAppleProfile ? "Creating Apple profile…" : "Use Apple Account for this bundle")
                            }
                        }
                        .font(.caption.bold())
                        .disabled(preparingAppleProfile)
                    }

                    Picker("Certificate", selection: $credentialID) {
                        Text("Choose a certificate").tag(UUID?.none)
                        ForEach(model.credentials) { credential in
                            Text(credential.displayName).tag(Optional(credential.id))
                        }
                    }

                    Picker("Profile", selection: $profileID) {
                        Text("Choose a profile").tag(UUID?.none)
                        ForEach(model.profiles) { profile in
                            Text(profile.displayName).tag(Optional(profile.id))
                        }
                    }

                    preflightStatus
                }
            } header: {
                Text("Signing assets")
            } footer: {
                Text("Signing only needs the certificate and profile. A pairing file, built-in tunnel, or direct-install entitlement is only used by the optional Install button.")
            }

            Section {
                TextField("Bundle identifier", text: $bundleID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(.body, design: .monospaced))

                TextField("Display name", text: $displayName)
                    .textInputAutocapitalization(.words)

                TextField("Version", text: $version)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("Minimum iOS (optional)", text: $minimumOS)
                    .keyboardType(.decimalPad)
            } header: {
                Text("Bundle")
            } footer: {
                Text("Changing the bundle identifier also rewrites embedded extension identifiers. The selected profile must authorize the new identifier.")
            }

            Section {
                Toggle("Remove all extensions", isOn: $removeExtensions)
                Toggle("Remove Watch app", isOn: $removeWatchApps)
                Toggle("Remove UISupportedDevices", isOn: $removeUISupportedDevices)
                Toggle("Enable Files app access", isOn: $enableDocuments)
            } header: {
                Text("Options")
            } footer: {
                Text("Removing extensions is the quickest fix when an extension is not covered by the selected profile.")
            }

            Section {
                Toggle("Fast mode (no compression)", isOn: $fastMode)
                Toggle("Force rebuild (ignore cache)", isOn: $forceRebuild)
            } header: {
                Text("Speed")
            } footer: {
                Text("Fast mode writes the signed IPA with stored ZIP entries. It is typically much faster; the output can be larger. Cached Mach-O signatures are reused across runs.")
            }

            Section {
                Button {
                    startSigning()
                } label: {
                    Label("Sign IPA", systemImage: "signature")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canSign)
            } footer: {
                if checking {
                    Text("Checking the certificate and profile…")
                } else if let preflight, !preflight.isReady {
                    Text(preflight.message)
                } else if bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Enter a bundle identifier to continue.")
                } else if credentialID == nil || profileID == nil {
                    Text("Choose a certificate and a profile.")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var preflightStatus: some View {
        if checking {
            HStack(spacing: 9) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else if let preflight {
            VStack(alignment: .leading, spacing: 7) {
                Label(preflight.message, systemImage: preflight.isReady ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.footnote)
                    .foregroundStyle(preflight.isReady ? Color.green : Color.red)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(Array(preflight.warnings.enumerated()), id: \.offset) { _, warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Actions

    private func seed() {
        guard !didSeed, let app else { return }
        didSeed = true

        bundleID = app.bundleIdentifier
        displayName = app.displayName
        version = app.version
        fastMode = model.fastMode
        seededDisplayName = displayName
        seededVersion = version

        if model.credentials.count == 1 {
            credentialID = model.credentials[0].id
        }
        if let matching = model.profiles.first(where: {
            $0.supports(bundleIdentifier: app.bundleIdentifier)
        }) {
            profileID = matching.id
        } else if model.profiles.count == 1 {
            profileID = model.profiles[0].id
        }
    }

    private func updatePreflight() async {
        let key = preflightKey
        guard let credentialID,
              let profileID,
              !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            preflight = nil
            preflightKeyUsed = ""
            checking = false
            return
        }

        checking = true
        preflight = nil
        preflightKeyUsed = ""
        defer {
            if !Task.isCancelled {
                checking = false
            }
        }

        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }

        let result = await model.preflight(
            credentialID: credentialID,
            profileID: profileID,
            bundleIdentifier: bundleID
        )
        guard !Task.isCancelled else { return }

        preflight = result
        preflightKeyUsed = key
    }

    private func prepareAppleAssets() {
        guard !preparingAppleProfile else { return }
        let normalized = BundleIdentifier.normalized(bundleID)
        guard !normalized.isEmpty else {
            model.presentError("Bundle identifier needed", "Enter a bundle identifier before creating an Apple profile.")
            return
        }

        preparingAppleProfile = true
        Task { @MainActor in
            defer { preparingAppleProfile = false }
            do {
                let assets = try await model.ensureAppleSigningAssets(bundleIdentifier: normalized)
                credentialID = assets.credential.id
                profileID = assets.profile.id
                if !assets.usedWildcardProfile {
                    removeExtensions = true
                }
            } catch {
                model.presentError("Apple Account signing", error.localizedDescription)
            }
        }
    }

    private func startSigning() {
        guard let app,
              let credentialID,
              let profileID,
              preflight?.isReady == true,
              preflightKeyUsed == preflightKey,
              !checking else {
            return
        }

        let options = SignOptions(
            bundleIdentifier: BundleIdentifier.normalized(bundleID),
            displayName: displayName,
            version: version,
            minimumOSVersion: minimumOS,
            removeExtensions: removeExtensions,
            removeWatchApps: removeWatchApps,
            removeUISupportedDevices: removeUISupportedDevices,
            enableDocuments: enableDocuments,
            fastMode: fastMode,
            forceRebuild: forceRebuild
        )

        model.fastMode = fastMode
        model.startSigning(
            appID: app.id,
            credentialID: credentialID,
            profileID: profileID,
            options: options
        )
    }
}

// MARK: - Run / result

private struct SigningRunView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let session: SigningSession

    private var canInstallFromSuccess: Bool {
        PairingInstaller.hasPairingFile || model.directInstallEnabled
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if session.isRunning {
                    runningContent
                } else if let outcome = session.outcome {
                    successContent(outcome)
                } else {
                    failureContent
                }
            }
            .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var runningContent: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .padding(.top, 26)

            Text(session.phase)
                .font(.title3.bold())

            TimelineView(.periodic(from: session.startedAt, by: 1)) { context in
                Text(Formatters.duration(context.date.timeIntervalSince(session.startedAt)))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ProgressLogView(messages: session.messages)
                .padding(.top, 4)

            Text("Keep Black Bundle open while signing. Unpacking, signing, and repacking a large IPA can take a few minutes.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
    }

    private func successContent(_ outcome: SignOutcome) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 58))
                .foregroundStyle(.green)
                .padding(.top, 20)

            Text("IPA signed")
                .font(.title2.bold())

            Text("\(outcome.signedCodeCount) binaries signed · \(outcome.cachedCodeCount) from cache")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: 10) {
                InfoRow("Time", Formatters.duration(outcome.duration))
                InfoRow("Output size", Formatters.bytes(outcome.outputSize))
                InfoRow("Sealed bundles", "\(outcome.sealedBundleCount)")
                InfoRow("Saved as", outcome.outputURL.lastPathComponent, monospaced: true)
            }
            .surfaceCard()
            .frame(maxWidth: .infinity)

            if canInstallFromSuccess {
                Button {
                    model.install(appID: session.appID)
                } label: {
                    HStack(spacing: 8) {
                        if model.installingAppID == session.appID {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "arrow.down.app.fill")
                        }
                        Text(model.installingAppID == session.appID ? "Installing…" : "Install on this device")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.installingAppID != nil
                          || model.autoRefreshRunning
                          || !model.refreshingAppIDs.isEmpty)

                HStack(spacing: 10) {
                    ShareLink(item: outcome.outputURL) {
                        Label("Share IPA", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        model.clearSigningSession()
                    } label: {
                        Label("Sign again", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                ShareLink(item: outcome.outputURL) {
                    Label("Share signed IPA", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    model.clearSigningSession()
                } label: {
                    Label("Sign again", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if model.installingAppID == session.appID {
                InstallProgressCard(
                    phase: model.installPhase ?? "Installing…",
                    uploadProgress: model.installUploadProgress,
                    installProgress: model.installDeviceProgress,
                    pairing: model.installUsesPairing
                )
                .frame(maxWidth: .infinity)
            }

            Button("Done") {
                model.clearSigningSession()
                dismiss()
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .frame(maxWidth: .infinity)

            if canInstallFromSuccess {
                Text(PairingInstaller.hasPairingFile
                     ? "Install uses the built-in local tunnel. Keep Black Bundle open until it finishes."
                     : "Install uses the advanced direct installer. This build must have the mobile installation entitlement.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("Signing is complete. No install setup is required to share or save the signed IPA.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var failureContent: some View {
        VStack(spacing: 14) {
            Image(systemName: "xmark.octagon.fill")
                .font(.system(size: 54))
                .foregroundStyle(.red)
                .padding(.top, 24)

            Text("Signing failed")
                .font(.title2.bold())

            Text(session.errorMessage ?? "The signer reported an unknown error.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)

            ProgressLogView(messages: session.messages)
                .frame(maxWidth: .infinity)

            Button("Back to options") {
                model.clearSigningSession()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }
}
