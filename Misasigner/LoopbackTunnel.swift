import Foundation
import NetworkExtension
import Observation

enum LoopbackTunnelError: LocalizedError {
    case unavailable(String)
    case startFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message):
            return "The built-in local tunnel could not be configured. \(message)"
        case .startFailed(let message):
            return "The built-in local tunnel could not start. \(message)"
        }
    }
}

/// Manages the packet tunnel that is embedded in Black Bundle.
///
/// This is not a remote VPN. The extension routes 10.7.0.1 back to this phone,
/// which lets IDeviceKit talk to the device's own installation service without
/// Wi-Fi, a home network, or an external VPN app.
@MainActor
@Observable
final class LoopbackTunnel {
    static let shared = LoopbackTunnel()

    private(set) var status: NEVPNStatus = .invalid
    private(set) var lastError: String?
    private var manager: NETunnelProviderManager?

    var isConnected: Bool { status == .connected }
    var isConnecting: Bool { status == .connecting || status == .reasserting }

    var statusText: String {
        switch status {
        case .connected:
            return "Local tunnel connected"
        case .connecting, .reasserting:
            return "Starting local tunnel…"
        case .disconnecting:
            return "Stopping local tunnel…"
        case .disconnected:
            return "Local tunnel is off"
        case .invalid:
            return "Local tunnel not started"
        @unknown default:
            return "Local tunnel unavailable"
        }
    }

    var providerBundleIdentifier: String {
        let appBundleID = Bundle.main.bundleIdentifier ?? "local.blackbundle.prototype"
        return appBundleID + ".TunnelProv"
    }

    private init() {
        _ = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let connection = notification.object as? NEVPNConnection else {
                return
            }
            Task { @MainActor in
                if connection === self.manager?.connection {
                    self.status = connection.status
                }
            }
        }
    }

    /// Loads or creates the VPN configuration and starts the tunnel.
    /// The first call can show iOS's "allow VPN configuration" prompt.
    func startAndWait(timeout: TimeInterval = 30) async throws {
        let manager: NETunnelProviderManager
        do {
            manager = try await loadOrCreateManager()
        } catch {
            lastError = error.localizedDescription
            status = .invalid
            throw LoopbackTunnelError.unavailable(
                "Make sure the TunnelProvider extension is embedded and this build has the Network Extension entitlement. \(error.localizedDescription)"
            )
        }

        self.manager = manager
        status = manager.connection.status

        switch status {
        case .connected:
            return
        case .connecting, .reasserting:
            try await waitForConnected(manager, timeout: timeout)
            return
        case .disconnecting:
            try? await Task.sleep(for: .milliseconds(500))
        case .disconnected, .invalid:
            break
        @unknown default:
            break
        }

        do {
            try manager.connection.startVPNTunnel()
        } catch {
            lastError = error.localizedDescription
            throw LoopbackTunnelError.startFailed(error.localizedDescription)
        }

        try await waitForConnected(manager, timeout: timeout)
    }

    func stop() {
        manager?.connection.stopVPNTunnel()
    }

    func refreshStatus() {
        if let manager {
            status = manager.connection.status
        }
    }

    private func waitForConnected(
        _ manager: NETunnelProviderManager,
        timeout: TimeInterval
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            let current = manager.connection.status
            status = current
            if current == .connected {
                return
            }

            try? await Task.sleep(for: .milliseconds(250))
        }

        lastError = "The local tunnel did not connect."
        throw LoopbackTunnelError.startFailed(
            "The tunnel did not connect within \(Int(timeout)) seconds. Accept the VPN configuration prompt from iOS, then try again."
        )
    }

    private func loadOrCreateManager() async throws -> NETunnelProviderManager {
        let managers = try await loadAllManagers()

        if let existing = managers.first(where: { manager in
            guard let proto = manager.protocolConfiguration as? NETunnelProviderProtocol else {
                return false
            }
            return proto.providerBundleIdentifier == providerBundleIdentifier
        }) {
            if !existing.isEnabled {
                existing.isEnabled = true
                try await save(existing)
            }
            return existing
        }

        let manager = NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = providerBundleIdentifier
        proto.serverAddress = "10.7.0.1"
        manager.protocolConfiguration = proto
        manager.localizedDescription = "Black Bundle local tunnel"
        manager.isEnabled = true

        try await save(manager)
        return manager
    }

    private func loadAllManagers() async throws -> [NETunnelProviderManager] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[NETunnelProviderManager], Error>) in
            NETunnelProviderManager.loadAllFromPreferences { managers, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: managers ?? [])
                }
            }
        }
    }

    private func save(_ manager: NETunnelProviderManager) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            manager.saveToPreferences { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
