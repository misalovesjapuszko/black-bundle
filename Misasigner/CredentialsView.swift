import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct CredentialsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var showingCertificateImporter = false
    @State private var showingProfileImporter = false
    @State private var stagedCertificate: StagedCertificate?
    @State private var stagedCertificateURL: URL?
    @State private var importingProfile = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if model.credentials.isEmpty {
                        emptyCertificatesRow
                    } else {
                        ForEach(model.credentials) { credential in
                            certificateRow(credential)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        model.deleteCredential(credential)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                } header: {
                    Text("Certificates")
                } footer: {
                    Text("A .p12 certificate signs the app. Its password is stored in the iOS Keychain.")
                }

                Section {
                    if model.profiles.isEmpty {
                        emptyProfilesRow
                    } else {
                        ForEach(model.profiles) { profile in
                            profileRow(profile)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        model.deleteProfile(profile)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                } header: {
                    Text("Provisioning profiles")
                } footer: {
                    Text("A .mobileprovision profile authorizes the bundle identifier and lists the devices allowed to install the signed app.")
                }

                Section {
                    Button {
                        showingCertificateImporter = true
                    } label: {
                        Label("Import certificate (.p12)", systemImage: "key.fill")
                    }
                    .disabled(importingProfile)

                    Button {
                        showingProfileImporter = true
                    } label: {
                        Label("Import profile (.mobileprovision)", systemImage: "doc.fill")
                    }
                    .disabled(importingProfile)

                    if importingProfile {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Reading provisioning profile…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Add signing files")
                } footer: {
                    Text("The certificate and profile must belong to the same Apple Developer team. Black Bundle runs this preflight in the sign sheet; the files can be imported in either order.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Manual Signing")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showingCertificateImporter,
                allowedContentTypes: [UTType(filenameExtension: "p12") ?? .data]
            ) { result in
                switch result {
                case .success(let url):
                    stageCertificate(url)
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError {
                        model.presentError("Certificate import failed", error.localizedDescription)
                    }
                }
            }
            .fileImporter(
                isPresented: $showingProfileImporter,
                allowedContentTypes: [UTType(filenameExtension: "mobileprovision") ?? .data]
            ) { result in
                switch result {
                case .success(let url):
                    Task { await importProfile(from: url) }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError {
                        model.presentError("Profile import failed", error.localizedDescription)
                    }
                }
            }
            .sheet(item: $stagedCertificate, onDismiss: removeStagedCertificate) { staged in
                CertificatePasswordSheet(stagedURL: staged.url)
            }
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
        }
    }

    // MARK: - Rows

    private func certificateRow(_ credential: SigningCredential) -> some View {
        HStack(spacing: 13) {
            Image(systemName: "key.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.indigo)
                .frame(width: 38, height: 38)
                .background(
                    .indigo.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(credential.subjectCommonName.isEmpty ? credential.fileName : credential.subjectCommonName)
                        .font(.headline)
                        .lineLimit(1)

                    if credential.isExpired {
                        StatusBadge(kind: .expired)
                    }
                }

                Text(certificateSubtitle(credential))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text("Expires \(Formatters.day(credential.expirationDate))")
                    .font(.caption)
                    .foregroundStyle(credential.isExpired ? Color.red : Color.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }

    private func profileRow(_ profile: ProvisioningProfileRecord) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: "doc.text.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.indigo)
                .frame(width: 38, height: 38)
                .background(
                    .indigo.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(profile.displayName)
                        .font(.headline)
                        .lineLimit(1)

                    if profile.isWildcard {
                        StatusBadge(kind: .unsigned, text: "Wildcard")
                    }
                    if profile.isExpired {
                        StatusBadge(kind: .expired)
                    }
                }

                Text(teamSubtitle(profile))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text("App ID: \(profile.appIDPattern)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(expiryText(profile))
                    if let deviceCount = profile.deviceCount {
                        Text("·")
                        Text("\(deviceCount) device\(deviceCount == 1 ? "" : "s")")
                    }
                }
                .font(.caption)
                .foregroundStyle(profile.isExpired ? Color.red : Color.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }

    private var emptyCertificatesRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "key.fill")
                .font(.subheadline)
                .foregroundStyle(.indigo)
                .frame(width: 30, height: 30)
                .background(
                    .indigo.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("No certificates yet")
                    .font(.subheadline.weight(.semibold))
                Text("Import a .p12 exported from Keychain Access or the Apple Developer portal to sign apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private var emptyProfilesRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "doc.text.fill")
                .font(.subheadline)
                .foregroundStyle(.indigo)
                .frame(width: 30, height: 30)
                .background(
                    .indigo.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("No provisioning profiles yet")
                    .font(.subheadline.weight(.semibold))
                Text("Import a .mobileprovision that includes this device and authorizes the app’s bundle identifier.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Display helpers

    private func certificateSubtitle(_ credential: SigningCredential) -> String {
        let algorithm = credential.keyAlgorithm.isEmpty ? "Unknown key" : credential.keyAlgorithm
        if let organization = credential.organizationName,
           !organization.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(organization) · \(algorithm)"
        }
        return algorithm
    }

    private func teamSubtitle(_ profile: ProvisioningProfileRecord) -> String {
        let team = profile.teamIdentifier.isEmpty ? "Unknown team" : profile.teamIdentifier
        if let teamName = profile.teamName,
           !teamName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(teamName) · \(team)"
        }
        return team
    }

    private func expiryText(_ profile: ProvisioningProfileRecord) -> String {
        guard let expirationDate = profile.expirationDate else {
            return "Expiry not listed"
        }
        return "Expires \(Formatters.day(expirationDate))"
    }

    // MARK: - Import

    /// Copies the security-scoped file into our own temp directory while access is held,
    /// so the password sheet can read it later without a scope.
    private func stageCertificate(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        do {
            try AppPaths.fileManager.createDirectory(
                at: AppPaths.temp,
                withIntermediateDirectories: true
            )
            let destination = AppPaths.temp.appendingPathComponent("\(UUID().uuidString).p12")
            if AppPaths.fileManager.fileExists(atPath: destination.path) {
                try AppPaths.fileManager.removeItem(at: destination)
            }
            try AppPaths.fileManager.copyItem(at: url, to: destination)
            stagedCertificateURL = destination
            stagedCertificate = StagedCertificate(url: destination)
        } catch {
            model.presentError("Certificate import failed", error.localizedDescription)
        }
    }

    private func removeStagedCertificate() {
        stagedCertificate = nil
        guard let url = stagedCertificateURL else { return }
        try? AppPaths.fileManager.removeItem(at: url)
        stagedCertificateURL = nil
    }

    private func importProfile(from url: URL) async {
        guard !importingProfile else { return }
        importingProfile = true
        defer { importingProfile = false }

        do {
            _ = try await model.importProfile(from: url)
        } catch {
            model.presentError("Profile import failed", error.localizedDescription)
        }
    }
}

// MARK: - Password sheet

private struct StagedCertificate: Identifiable {
    let id = UUID()
    let url: URL
}

private struct CertificatePasswordSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let stagedURL: URL

    @State private var password = ""
    @State private var errorMessage: String?
    @State private var isImporting = false
    @FocusState private var passwordFieldFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($passwordFieldFocused)
                        .disabled(isImporting)
                        .onSubmit(importCertificate)
                } header: {
                    Text("Certificate password")
                } footer: {
                    Text("Leave blank if the .p12 was exported without a password. The password is stored in the iOS Keychain and is never uploaded.")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.octagon.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .navigationTitle("Unlock certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .disabled(isImporting)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button(action: importCertificate) {
                        if isImporting {
                            ProgressView()
                        } else {
                            Text("Import")
                        }
                    }
                    .disabled(isImporting)
                }
            }
            .interactiveDismissDisabled(isImporting)
            .onAppear {
                passwordFieldFocused = true
            }
        }
    }

    private func importCertificate() {
        guard !isImporting else { return }
        isImporting = true
        errorMessage = nil

        Task {
            do {
                _ = try await model.importCredential(from: stagedURL, password: password)
                dismiss()
            } catch {
                let description = error.localizedDescription
                errorMessage = description.isEmpty
                    ? "The certificate could not be imported."
                    : description
            }
            isImporting = false
        }
    }
}
