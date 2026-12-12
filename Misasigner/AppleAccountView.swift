import SwiftUI

struct AppleAccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var appleID = ""
    @State private var password = ""
    @State private var confirmingReset = false
    @State private var customServer = ""
    @State private var customServerError: String?

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Form {
                if let account = model.appleAccount {
                    signedInSections(account)
                } else {
                    signedOutSections
                }

                if let message = model.appleAuthMessage, !message.isEmpty {
                    Section {
                        HStack(alignment: .top, spacing: 10) {
                            if model.appleBusy {
                                ProgressView()
                                    .controlSize(.small)
                            } else if case .failed = model.appleAuthState {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                            } else {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                Section {
                    Button {
                        model.showCredentials = true
                    } label: {
                        Label("Manual signing files", systemImage: "key.fill")
                    }
                    Text("Advanced: import a .p12 certificate and .mobileprovision profile instead of using Apple Account provisioning.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } footer: {
                    Text("Apple Account provisioning uses Apple's unofficial developer services API. Sign in only with an account you are willing to use for sideloading. A secondary Apple Account is recommended.")
                }
            }
            .navigationTitle("Apple Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Two-Factor Code", isPresented: $model.appleTwoFactorPrompt) {
                TextField("Six-digit code", text: $model.appleTwoFactorCode)
                    .keyboardType(.numberPad)
                Button("Verify") { model.submitTwoFactorCode() }
                Button("Cancel", role: .cancel) { model.cancelTwoFactor() }
            } message: {
                Text("Enter the code Apple sent to your trusted device.")
            }
            .confirmationDialog(
                "Reset signing certificate?",
                isPresented: $confirmingReset,
                titleVisibility: .visible
            ) {
                Button("Revoke and Replace", role: .destructive) {
                    Task { await model.resetAppleCertificate() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This revokes the team's existing development certificate. Apps signed with it, including AltStore or SideStore apps on this account, may stop working. Only do this if you cannot reuse the existing certificate.")
            }
            .sheet(isPresented: $model.showCredentials) {
                CredentialsView()
            }
        }
    }

    // MARK: Signed in

    @ViewBuilder
    private func signedInSections(_ account: AppleAccountRecord) -> some View {
        Section {
            HStack(spacing: 13) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.indigo)
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.displayName)
                        .font(.headline)
                    Text(account.appleID)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Signed in \(Formatters.day(account.signedInAt))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)

            LabeledContent("Team", value: account.teamName)
            LabeledContent("Team ID", value: account.teamIdentifier)
            LabeledContent("Type", value: account.teamType)

            if model.appleAuthState != .ready {
                Button("Sign Out and Sign In Again", role: .destructive) {
                    model.signOutApple()
                }
            }
        } header: {
            Text("Account")
        }

        Section {
            if model.appleBusy {
                HStack(spacing: 9) {
                    ProgressView()
                        .controlSize(.small)
                    Text(model.appleAuthMessage ?? "Working…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                Task { await model.prepareAppleSigning() }
            } label: {
                Label("Prepare signing certificate & profile", systemImage: "checkmark.seal")
            }
            .disabled(model.appleBusy)

            Button(role: .destructive) {
                confirmingReset = true
            } label: {
                Label("Reset signing certificate", systemImage: "arrow.counterclockwise.circle")
            }
            .disabled(model.appleBusy)

            if let serial = model.appleCertificateSerial, !serial.isEmpty {
                LabeledContent("Certificate", value: String(serial.prefix(16)))
            }
        } header: {
            Text("Signing")
        } footer: {
            Text("Black Bundle creates a development certificate and a wildcard provisioning profile for the selected team. The profile is reused for every app and refreshed automatically when it is close to expiry.")
        }

        if model.appleTeams.count > 1 {
            Section {
                Picker("Development team", selection: Binding(
                    get: { model.appleAccount?.teamIdentifier ?? "" },
                    set: { model.selectAppleTeam($0) }
                )) {
                    ForEach(model.appleTeams) { team in
                        Text("\(team.name) · \(team.typeLabel)").tag(team.identifier)
                    }
                }
            } header: {
                Text("Team")
            } footer: {
                Text("Free teams have a seven-day profile and a limited number of active apps. The wildcard profile is scoped to this team.")
            }
        }

        Section {
            Picker("Anisette server", selection: Binding(
                get: { model.appleAnisetteServerID },
                set: { model.selectAnisetteServer($0) }
            )) {
                ForEach(model.appleAnisetteServers) { server in
                    Text(server.name).tag(server.address)
                }
            }
            .disabled(model.appleBusy)
            customAnisetteRow
        } header: {
            Text("Anisette")
        } footer: {
            Text("Change servers if sign-in or profile creation cannot reach Apple. The server only relays device-identity headers. You can run your own anisette-v3 server and enter its URL here.")
        }

        deviceSection

        Section {
            Button("Sign Out", role: .destructive) {
                model.signOutApple()
            }
            .disabled(model.appleBusy)
        } footer: {
            Text("Signing out removes the saved Apple session and token. Existing certificates and profiles stay on the device so already-signed apps keep working.")
        }
    }

    // MARK: Signed out

    @ViewBuilder
    private var signedOutSections: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "person.badge.key.fill")
                        .font(.title2)
                        .foregroundStyle(.indigo)
                    Text("Sign in with your Apple Account")
                        .font(.headline)
                }
                Text("Black Bundle asks Apple for a development certificate and provisioning profile on this device. You do not need to export a .p12 or download a .mobileprovision from a computer.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }

        Section {
            TextField("Apple ID", text: $appleID)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)

            SecureField("Password", text: $password)
                .textContentType(.password)

            Picker("Anisette server", selection: Binding(
                get: { model.appleAnisetteServerID },
                set: { model.selectAnisetteServer($0) }
            )) {
                ForEach(model.appleAnisetteServers) { server in
                    Text(server.name).tag(server.address)
                }
            }
            .disabled(model.appleBusy)
            customAnisetteRow
        } header: {
            Text("Apple Account")
        } footer: {
            Text("The anisette server only relays Apple's device-identity handshake. It never receives your password, certificate, or app data. Your password is sent to Apple and is not stored. You can run your own anisette-v3 server and enter its URL here.")
        }

        Section {
            Button {
                Task {
                    await model.signInToApple(appleID: appleID, password: password)
                    password = ""
                }
            } label: {
                HStack {
                    if model.appleBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(model.appleBusy ? "Signing In…" : "Sign In")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .disabled(model.appleBusy || appleID.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
        }

        deviceSection
    }

    private var customAnisetteRow: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField("Custom anisette server URL", text: $customServer)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.caption)
            Button("Use custom server") {
                if let error = model.addAnisetteServer(customServer) {
                    customServerError = error
                } else {
                    customServer = ""
                    customServerError = nil
                }
            }
            .font(.caption.bold())
            .disabled(model.appleBusy || customServer.trimmingCharacters(in: .whitespaces).isEmpty)

            if let customServerError {
                Text(customServerError)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Device

    @ViewBuilder
    private var deviceSection: some View {
        Section {
            if let udid = PairingInstaller.deviceUDID {
                LabeledContent("Device UDID", value: udid)
                    .font(.caption.monospaced())
            } else {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pairing file needed")
                            .font(.subheadline.weight(.semibold))
                        Text("Import a pairing file in Settings → Device install. It contains this device's UDID, which Apple needs before issuing a development profile.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button {
                    model.tab = .settings
                    dismiss()
                } label: {
                    Label("Open Device Install", systemImage: "link.badge.plus")
                }
            }
        } header: {
            Text("Device")
        } footer: {
            Text("The pairing file is also used by the built-in installer. It stays on this device and is never uploaded.")
        }
    }
}
