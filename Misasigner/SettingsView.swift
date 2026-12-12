import Foundation
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var usage: StorageUsage?
    @State private var confirmingSignedDeletion = false
    @State private var activeSheet: SettingsSheet?

    private enum SettingsSheet: Identifiable {
        case pairing
        case account
        case credentials

        var id: String {
            switch self {
            case .pairing: return "pairing"
            case .account: return "account"
            case .credentials: return "credentials"
            }
        }
    }

    private var pairingReady: Bool {
        PairingInstaller.hasPairingFile
    }

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Form {
                Section {
                    Button {
                        activeSheet = .account
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: model.appleAccount == nil ? "person.crop.circle.badge.plus" : "person.crop.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.indigo)
                                .frame(width: 34, height: 34)
                                .background(.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.appleAccount == nil ? "Sign in with Apple Account" : "Apple Account")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(model.appleAccount.map { "\($0.teamName) · \($0.teamType)" }
                                     ?? "Create certificates and profiles on-device.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 0)

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                    }

                    Button {
                        activeSheet = .credentials
                    } label: {
                        Label("Manual signing files", systemImage: "key.fill")
                    }
                } header: {
                    Text("Signing account")
                } footer: {
                    Text("Apple Account provisioning creates the certificate and profile automatically. Manual .p12 and .mobileprovision imports remain available for advanced use.")
                }

                Section {
                    Toggle("Fast mode (no compression)", isOn: $model.fastMode)
                } header: {
                    Text("Signing")
                } footer: {
                    Text("Fast mode writes the signed IPA without recompressing files. It is usually much faster, but the output can be larger. Turn it off for the smallest file.")
                }

                Section {
                    Toggle(
                        "Refresh reminders",
                        isOn: Binding(
                            get: { model.refreshRemindersEnabled },
                            set: { newValue in
                                Task { await model.setRefreshRemindersEnabled(newValue) }
                            }
                        )
                    )

                    Picker(
                        "Remind me",
                        selection: Binding(
                            get: { model.refreshLeadDays },
                            set: { model.setRefreshLeadDays($0) }
                        )
                    ) {
                        Text("1 day before").tag(1)
                        Text("2 days before").tag(2)
                        Text("3 days before").tag(3)
                    }
                    .disabled(!model.refreshRemindersEnabled)

                    Toggle(
                        "Auto-refresh when app opens",
                        isOn: Binding(
                            get: { model.autoRefreshEnabled },
                            set: { model.setAutoRefreshEnabled($0) }
                        )
                    )

                    if model.autoRefreshRunning {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(model.autoRefreshStatus ?? "Refreshing…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else if let status = model.autoRefreshStatus {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let last = model.lastAutoRefreshAt {
                        LabeledContent("Last auto-refresh", value: Formatters.date(last))
                    }

                    Button {
                        model.refreshAllDue()
                    } label: {
                        Label("Refresh due apps now", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.refreshableApps.isEmpty
                              || model.autoRefreshRunning
                              || model.installingAppID != nil
                              || model.signingSession?.isRunning == true
                              || !model.refreshingAppIDs.isEmpty)

                    if model.refreshRemindersEnabled && !model.refreshNotificationsAuthorized {
                        Text("Notifications are disabled in iOS Settings, so reminders cannot be delivered.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text("Refresh")
                } footer: {
                    Text("Auto-refresh runs when Black Bundle opens; iOS does not allow reliable background signing. Keep the app open until it finishes. With an Apple Account signed in it requests a fresh profile from Apple; otherwise it uses the newest imported profile. It still cannot create a profile without Apple Account or a fresh .mobileprovision.")
                }

                Section {
                    Toggle("Dark mode", isOn: $model.darkMode)
                } header: {
                    Text("Appearance")
                }

                Section {
                    LabeledContent("Imported IPAs", value: formattedSize(usage?.importedBytes))
                    LabeledContent("Signed IPAs", value: formattedSize(usage?.signedBytes))
                    LabeledContent("Signing cache", value: formattedSize(usage?.cacheBytes))

                    Button {
                        clearCache()
                    } label: {
                        Label("Clear signing cache", systemImage: "trash")
                    }
                    .disabled(model.signingSession?.isRunning == true
                              || model.installingAppID != nil
                              || model.autoRefreshRunning
                              || !model.refreshingAppIDs.isEmpty)

                    Button(role: .destructive) {
                        confirmingSignedDeletion = true
                    } label: {
                        Label("Delete signed IPAs", systemImage: "trash")
                    }
                    .disabled(model.signingSession?.isRunning == true
                              || model.installingAppID != nil
                              || model.autoRefreshRunning
                              || !model.refreshingAppIDs.isEmpty)
                } header: {
                    Text("Storage")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Imported IPAs and signing files are kept until you delete them. The signing cache can be cleared safely; cached signatures are rebuilt on the next signing run.")
                        if let usage {
                            Text("Total on this device: \(Formatters.bytes(usage.totalBytes))")
                        }
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("Built-in on-device install", systemImage: "lock.shield")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        Text("Black Bundle includes its own loopback tunnel. No external VPN app is needed. A one-time pairing file enables installation over the device's own service; it works offline and away from home with no Wi-Fi, cellular, or computer after setup.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 3)

                    Button {
                        activeSheet = .pairing
                    } label: {
                        Label(
                            pairingReady ? "Manage device install" : "Set up device install",
                            systemImage: pairingReady ? "checkmark.circle" : "link.badge.plus"
                        )
                    }
                    .disabled(model.installingAppID != nil || model.signingSession?.isRunning == true)
                } header: {
                    Text("Device install")
                } footer: {
                    Text(pairingReady
                         ? "Pairing file found. The built-in tunnel starts automatically when you install."
                         : "A one-time pairing file is required. Building the embedded tunnel requires a paid Apple Developer account with the Network Extension entitlement.")
                }

                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("Direct install has limits", systemImage: "arrow.down.app.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        Text("The direct MobileInstallation path only works when the running Black Bundle build has the private mobile installation entitlement — for example with TrollStore, a jailbroken device, or a specially provisioned certificate.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 3)

                    Text("Otherwise, share the signed IPA and install it with AltStore or SideStore. The Files app can store or share an IPA, but it does not install one by itself.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 3)

                    Toggle("Advanced: try direct installer", isOn: $model.directInstallEnabled)
                        .font(.footnote)
                } header: {
                    Text("Installation")
                } footer: {
                    Text("The direct installer is a private API. Leave it off unless this Black Bundle build was signed with the mobile installation entitlement (TrollStore or similar).")
                }

                Section {
                    LabeledContent("Version", value: appVersion)
                    LabeledContent("Signing engine", value: "RorkSign 0.6.6 · zsign-compatible")

                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(.green)
                        Text("Signing happens locally on this device. The Apple Account password is sent only to Apple during sign-in; certificates and profiles stay in the app container.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 3)
                } header: {
                    Text("About")
                } footer: {
                    Text("Black Bundle has no analytics. The optional install path only talks to this device through its built-in local tunnel.")
                }
            }
            .navigationTitle("Settings")
            .task {
                await refreshUsage()
                await model.updateRefreshNotificationAuthorization()
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .pairing:
                    PairingSetupView(
                        isBusy: model.installingAppID != nil || model.signingSession?.isRunning == true
                    )
                case .account:
                    AppleAccountView()
                case .credentials:
                    CredentialsView()
                }
            }
            .confirmationDialog(
                "Delete signed IPAs?",
                isPresented: $confirmingSignedDeletion,
                titleVisibility: .visible
            ) {
                Button("Delete signed IPAs", role: .destructive) {
                    model.clearSignedOutputs()
                    refreshUsageAfterDelay()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All signed IPA files will be removed from this device. Imported IPAs and signing files are kept, so you can sign again later.")
            }
        }
    }

    // MARK: - Helpers

    private var appVersion: String {
        let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard let value, !value.isEmpty else { return "1.0" }
        return value
    }

    private func formattedSize(_ bytes: Int64?) -> String {
        guard let bytes else { return "…" }
        return Formatters.bytes(bytes)
    }

    private func refreshUsage() async {
        usage = await model.storageUsage()
    }

    private func refreshUsageAfterDelay() {
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            await refreshUsage()
        }
    }

    private func clearCache() {
        model.clearSigningCache()
        refreshUsageAfterDelay()
    }
}
