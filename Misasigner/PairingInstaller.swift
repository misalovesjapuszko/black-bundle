import Combine
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import IDeviceSwift

// MARK: - Events

/// Progress and state changes emitted while installing an IPA over the device tunnel.
enum PairingInstallEvent: Sendable, Equatable {
    case phase(String)
    case upload(Double)
    case install(Double)
    case completed
    case failed(String)
}

// MARK: - Errors

enum PairingInstallError: LocalizedError, Sendable {
    case missingPairingFile
    case tunnelUnavailable(String)
    case installFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingPairingFile:
            return "Black Bundle needs a pairing file before it can install to this device. Import one in Device install and try again."
        case .tunnelUnavailable(let message):
            return "Black Bundle's built-in local tunnel is not available. \(message)"
        case .installFailed(let message):
            return "Black Bundle could not finish the install. \(message)"
        case .cancelled:
            return "The Black Bundle install was cancelled."
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .missingPairingFile:
            return "Generate a pairing file on a computer, then import it from the Device install screen. The pairing file stays on this device."
        case .tunnelUnavailable:
            return "The built-in tunnel needs the Network Extension entitlement. Use a paid Apple Developer account and allow the VPN configuration prompt when iOS asks."
        case .installFailed:
            return "Check that the IPA is valid and that the device connection is still active, then try again."
        case .cancelled:
            return nil
        }
    }

    var allowsDirectFallback: Bool {
        switch self {
        case .missingPairingFile, .tunnelUnavailable:
            return true
        case .installFailed, .cancelled:
            return false
        }
    }
}

// MARK: - Installer

enum PairingInstaller {
    /// `Documents/pairingFile.plist`, as expected by IDeviceSwift.
    static var pairingFileURL: URL {
        URL(fileURLWithPath: HeartbeatManager.pairingFile())
    }

    static var hasPairingFile: Bool {
        guard let data = try? Data(contentsOf: pairingFileURL), !data.isEmpty else {
            return false
        }
        return (try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        )) != nil
    }

    /// The UDID embedded in the pairing record. Apple's developer API needs
    /// this to register the device before it can issue a development profile.
    static var deviceUDID: String? {
        guard let data = try? Data(contentsOf: pairingFileURL),
              let object = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ),
              let dictionary = object as? [String: Any] else {
            return nil
        }
        for key in ["UDID", "UniqueDeviceID", "TargetDeviceUDID"] {
            if let value = dictionary[key] as? String,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        return nil
    }

    static func removePairingFile() {
        try? FileManager.default.removeItem(at: pairingFileURL)
    }

    static var pairingGuideURL: URL {
        URL(string: "https://github.com/claration/Impactor#pairing-file")!
    }

    /// Copies a user-selected pairing file into Documents and restarts the heartbeat.
    static func importPairingFile(from url: URL) throws {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let data = try Data(contentsOf: url)
        var destination = pairingFileURL
        try data.write(to: destination, options: .atomic)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? destination.setResourceValues(values)

        // `start(_:)` is not actor-isolated, but it manages UIKit-facing state and
        // spawns the heartbeat thread. Kick it off on the main actor.
        Task { @MainActor in
            HeartbeatManager.shared.start(true)
        }
    }

    /// Installs an IPA on the connected device using AFC staging and installation_proxy.
    ///
    /// The progress closure can be called from any thread and may be called more than
    /// once per state transition.
    static func install(
        ipaURL: URL,
        progress: @escaping @Sendable (PairingInstallEvent) -> Void
    ) async throws {
        let emitter = EventEmitter(progress: progress)

        guard hasPairingFile else {
            emitter.finish(.failed(PairingInstallError.missingPairingFile.localizedDescription))
            throw PairingInstallError.missingPairingFile
        }

        guard FileManager.default.fileExists(atPath: ipaURL.path) else {
            let message = "The IPA file no longer exists at \(ipaURL.lastPathComponent)."
            emitter.finish(.failed(message))
            throw PairingInstallError.installFailed(message)
        }

        if Task.isCancelled {
            emitter.finish(.failed(PairingInstallError.cancelled.localizedDescription))
            throw PairingInstallError.cancelled
        }

        // Start Black Bundle's own packet tunnel. There is no external VPN app
        // and no Wi-Fi requirement: the extension routes 10.7.0.1 back to this
        // device. iOS may ask for VPN permission the first time.
        emitter.phase("Starting the built-in local tunnel")
        do {
            try await LoopbackTunnel.shared.startAndWait()
        } catch {
            let message = error.localizedDescription
            emitter.finish(.failed(message))
            throw PairingInstallError.tunnelUnavailable(message)
        }

        // On iOS 17.4 and later IDeviceSwift's InstallationProxy sets up the RSD
        // tunnel itself. On older systems, wait for the tunnel route before
        // starting the heartbeat: HeartbeatManager does not retry if the socket
        // is not up.
        let isRsd = HeartbeatManager.shared.isRsd
        if !isRsd {
            emitter.phase("Checking the device tunnel")

            let connected: Bool
            do {
                connected = try await waitForTunnelConnection()
            } catch {
                emitter.finish(.failed(PairingInstallError.cancelled.localizedDescription))
                throw PairingInstallError.cancelled
            }

            guard connected else {
                let message = "The built-in tunnel is connected, but 10.7.0.1 is not reachable yet. Try again in a moment."
                emitter.finish(.failed(message))
                throw PairingInstallError.tunnelUnavailable(message)
            }
        }

        await MainActor.run {
            HeartbeatManager.shared.start(true)
        }

        if !isRsd {
            emitter.phase("Starting the device heartbeat")
            guard await waitForHeartbeatThread() else {
                if Task.isCancelled {
                    emitter.finish(.failed(PairingInstallError.cancelled.localizedDescription))
                    throw PairingInstallError.cancelled
                }
                let message = "The device heartbeat did not start. Check the pairing file and try again."
                emitter.finish(.failed(message))
                throw PairingInstallError.tunnelUnavailable(message)
            }
        }

        if Task.isCancelled {
            emitter.finish(.failed(PairingInstallError.cancelled.localizedDescription))
            throw PairingInstallError.cancelled
        }

        let viewModel = InstallerStatusViewModel(isIdevice: true)
        var cancellables = Set<AnyCancellable>()

        viewModel.$status
            .sink { status in
                switch status {
                case .none:
                    break
                case .ready:
                    emitter.phase("Preparing install")
                case .sendingManifest, .sendingPayload:
                    emitter.phase("Uploading app")
                case .installing:
                    emitter.phase("Installing app")
                case .completed(let result):
                    switch result {
                    case .success:
                        emitter.finish(.completed)
                    case .failure(let error):
                        emitter.finish(.failed(error.localizedDescription))
                    }
                case .broken(let error):
                    emitter.finish(.failed(error.localizedDescription))
                }
            }
            .store(in: &cancellables)

        viewModel.$uploadProgress
            .removeDuplicates()
            .sink { value in
                emitter.upload(value)
            }
            .store(in: &cancellables)

        viewModel.$installProgress
            .removeDuplicates()
            .sink { value in
                emitter.install(value)
            }
            .store(in: &cancellables)

        // Keep the Combine subscriptions alive until the install finishes.
        defer {
            withExtendedLifetime(cancellables) {}
        }

        emitter.phase("Preparing install")

        let proxy = InstallationProxy(viewModel: viewModel)

        do {
            try await proxy.install(at: ipaURL, suspend: false)
        } catch is CancellationError {
            emitter.finish(.failed(PairingInstallError.cancelled.localizedDescription))
            throw PairingInstallError.cancelled
        } catch {
            if let pairingError = error as? PairingInstallError {
                emitter.finish(.failed(pairingError.localizedDescription))
                throw pairingError
            }

            let message = "Check that the built-in local tunnel is connected and the pairing file is for this device. \(error.localizedDescription)"
            emitter.finish(.failed(message))
            throw PairingInstallError.installFailed(message)
        }

        // The package normally sets `.completed` itself; this covers any path where
        // it returned without publishing that status. The emitter de-duplicates it.
        if let failure = emitter.failureMessage {
            throw PairingInstallError.installFailed(failure)
        }
        emitter.finish(.completed)
    }

    /// Waits for the built-in tunnel to start routing 10.7.0.1 to the device.
    private static func waitForTunnelConnection(
        timeout: TimeInterval = 15
    ) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            if Task.isCancelled {
                throw PairingInstallError.cancelled
            }

            if await isTunnelConnected() {
                return true
            }

            try? await Task.sleep(for: .milliseconds(300))
        }

        if Task.isCancelled {
            throw PairingInstallError.cancelled
        }

        return await isTunnelConnected()
    }

    /// Waits for HeartbeatManager's heartbeat thread to start. IDeviceSwift keeps
    /// its TCP provider internal, so this uses the public thread state and then
    /// gives the handshake a short moment to finish before handing off to AFC.
    private static func waitForHeartbeatThread(
        timeout: TimeInterval = 8
    ) async -> Bool {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(timeout)
        var restarted = false

        while Date() < deadline {
            if Task.isCancelled { return false }
            if HeartbeatManager.shared.heartbeatThread?.isExecuting == true {
                // The thread starts before the provider is assigned. Give the
                // pairing handshake a moment, then let InstallationProxy open AFC.
                try? await Task.sleep(for: .milliseconds(1_500))
                return true
            }

            if !restarted, Date().timeIntervalSince(startedAt) > 2.5 {
                restarted = true
                await MainActor.run {
                    HeartbeatManager.shared.start(true)
                }
            }

            try? await Task.sleep(for: .milliseconds(200))
        }

        return HeartbeatManager.shared.heartbeatThread?.isExecuting == true
    }

    private static func isTunnelConnected() async -> Bool {
        await Task.detached(priority: .userInitiated) {
            HeartbeatManager.shared.checkSocketConnection(timeoutInSeconds: 1).isConnected
        }.value
    }

    // MARK: Event delivery

    /// Serialises events and drops anything that arrives after a terminal event.
    private final class EventEmitter: @unchecked Sendable {
        private let lock = NSLock()
        private let progress: @Sendable (PairingInstallEvent) -> Void
        private var finished = false
        private var lastPhase: String?
        private var terminalFailure: String?

        init(progress: @escaping @Sendable (PairingInstallEvent) -> Void) {
            self.progress = progress
        }

        var failureMessage: String? {
            lock.lock()
            defer { lock.unlock() }
            return terminalFailure
        }

        func phase(_ text: String) {
            lock.lock()
            defer { lock.unlock() }
            guard !finished, text != lastPhase else { return }
            lastPhase = text
            progress(.phase(text))
        }

        func upload(_ value: Double) {
            guard let value = Self.clamped(value) else { return }
            sendIfActive(.upload(value))
        }

        func install(_ value: Double) {
            guard let value = Self.clamped(value) else { return }
            sendIfActive(.install(value))
        }

        func finish(_ event: PairingInstallEvent) {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return }
            finished = true
            if case .failed(let message) = event {
                terminalFailure = message
            }
            progress(event)
        }

        private func sendIfActive(_ event: PairingInstallEvent) {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return }
            progress(event)
        }

        private static func clamped(_ value: Double) -> Double? {
            guard value.isFinite else { return nil }
            return min(max(value, 0), 1)
        }
    }
}

// MARK: - Setup view

/// Standalone setup sheet for pairing-file import and the built-in tunnel.
struct PairingSetupView: View {
    var isBusy = false

    @Environment(\.dismiss) private var dismiss

    @State private var hasPairingFile = PairingInstaller.hasPairingFile
    @State private var isImportingPairingFile = false
    @State private var isShowingAlert = false
    @State private var alertMessage = ""

    @State private var tunnel = LoopbackTunnel.shared
    @State private var isStartingTunnel = false
    @State private var isCheckingConnection = false
    @State private var connectionResult: String?
    @State private var connectionCheckSucceeded: Bool?
    @State private var confirmingPairingRemoval = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Black Bundle installs directly to your device with two pieces in place: a pairing file generated once on a computer, and Black Bundle's built-in loopback tunnel.")
                    Text("The tunnel is embedded in this app. There is no external VPN app and no remote server. It routes 10.7.0.1 back to this device, so installation works offline, away from home, with Wi-Fi and cellular off.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("The pairing file stays on this device and is never uploaded. It grants access to your device, so keep it private.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("On-device install setup")
                }

                Section {
                    HStack(spacing: 12) {
                        Image(systemName: hasPairingFile ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(hasPairingFile ? Color.green : Color.orange)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(hasPairingFile ? "Pairing file found" : "Pairing file not found")
                                .font(.body.weight(.medium))
                            Text(hasPairingFile ? "Ready for on-device installs." : "Import a pairing file to continue.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(PairingInstaller.pairingFileURL.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                } header: {
                    Text("Slot 1 · Pairing file")
                }

                Section {
                    Button {
                        isImportingPairingFile = true
                    } label: {
                        Label("Import pairing file", systemImage: "square.and.arrow.down")
                    }
                    .disabled(isBusy)

                    Link(destination: PairingInstaller.pairingGuideURL) {
                        Label("Get a pairing file", systemImage: "questionmark.circle")
                    }

                    if hasPairingFile {
                        Button(role: .destructive) {
                            confirmingPairingRemoval = true
                        } label: {
                            Label("Remove pairing file", systemImage: "trash")
                        }
                        .disabled(isBusy)
                    }
                } header: {
                    Text("Pairing file")
                } footer: {
                    Text(isBusy
                         ? "Wait for the current signing or installation operation to finish before changing signing files."
                         : "The pairing file is created once on a computer. The guide explains how to generate one for this device. On iOS 17.4 or newer, regenerate it with a current tool if an older pairing file is rejected.")
                }

                Section {
                    HStack(spacing: 12) {
                        Image(systemName: tunnel.isConnected ? "checkmark.shield.fill" : "network")
                            .foregroundStyle(tunnel.isConnected ? Color.green : Color.orange)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(tunnel.statusText)
                                .font(.body.weight(.medium))
                            Text("Built into Black Bundle. No external app.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if tunnel.isConnected {
                        Button {
                            tunnel.stop()
                        } label: {
                            Label("Stop local tunnel", systemImage: "stop.circle")
                        }
                        .disabled(isBusy || isStartingTunnel)
                    } else {
                        Button {
                            startTunnel()
                        } label: {
                            HStack {
                                Label("Start local tunnel", systemImage: "play.circle")
                                Spacer()
                                if isStartingTunnel || tunnel.isConnecting {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(isBusy || isStartingTunnel || tunnel.isConnecting)
                    }
                } header: {
                    Text("Slot 2 · Built-in local tunnel")
                } footer: {
                    Text("The first start asks iOS to allow a VPN configuration. Accept it once. This is a local loopback tunnel, not a remote VPN. A paid Apple Developer account with the Network Extension entitlement is required to build the embedded extension.")
                }

                Section {
                    if #available(iOS 17.4, *) {
                        Text("This iOS version uses the RSD connection, so the old heartbeat check is not needed. The built-in tunnel must still be connected.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Button {
                            runConnectionCheck()
                        } label: {
                            HStack {
                                Label("Check connection", systemImage: "antenna.radiowaves.left.and.right")
                                Spacer()
                                if isCheckingConnection {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(isCheckingConnection || !tunnel.isConnected)

                        if let connectionResult {
                            Text(connectionResult)
                                .font(.footnote)
                                .foregroundStyle(connectionCheckSucceeded == true ? Color.green : Color.orange)
                        }
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    if #unavailable(iOS 17.4) {
                        Text("The check confirms the built-in tunnel is routing 10.7.0.1 to this device.")
                    }
                }
            }
            .navigationTitle("Device install")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                hasPairingFile = PairingInstaller.hasPairingFile
                tunnel.refreshStatus()
            }
            .fileImporter(
                isPresented: $isImportingPairingFile,
                allowedContentTypes: [.xmlPropertyList, .plist, .data],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .alert("Device install", isPresented: $isShowingAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
            .confirmationDialog(
                "Remove the pairing file?",
                isPresented: $confirmingPairingRemoval,
                titleVisibility: .visible
            ) {
                Button("Remove pairing file", role: .destructive) {
                    PairingInstaller.removePairingFile()
                    hasPairingFile = false
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("On-device install will stay disabled until you import a pairing file again.")
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }

            do {
                try PairingInstaller.importPairingFile(from: url)
                hasPairingFile = PairingInstaller.hasPairingFile
            } catch {
                showError(error)
            }

        case .failure(let error):
            let nsError = error as NSError
            guard nsError.code != NSUserCancelledError else { return }
            showError(error)
        }
    }

    private func startTunnel() {
        guard !isStartingTunnel else { return }
        isStartingTunnel = true
        connectionResult = nil
        connectionCheckSucceeded = nil

        Task {
            do {
                try await LoopbackTunnel.shared.startAndWait()
            } catch {
                showError(error)
            }
            isStartingTunnel = false
        }
    }

    private func runConnectionCheck() {
        guard !isCheckingConnection else { return }

        isCheckingConnection = true
        connectionResult = nil
        connectionCheckSucceeded = nil

        HeartbeatManager.shared.start(true)

        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)

            let result = await Task.detached(priority: .userInitiated) {
                HeartbeatManager.shared.checkSocketConnection()
            }.value

            await MainActor.run {
                isCheckingConnection = false
                connectionCheckSucceeded = result.isConnected

                if result.isConnected {
                    connectionResult = "Connected to the device tunnel at 10.7.0.1."
                } else {
                    let detail = result.error.map { " \($0)" } ?? ""
                    connectionResult = "Not connected. Start the built-in tunnel and try again.\(detail)"
                }
            }
        }
    }

    private func showError(_ error: Error) {
        alertMessage = error.localizedDescription
        isShowingAlert = true
    }
}
