import CryptoKit
import Foundation
import Security
import AltSign

// MARK: - Errors

enum AppleAccountError: LocalizedError, Sendable {
    case notSignedIn
    case noTeam
    case noAnisetteServer
    case anisette(String)
    case authentication(String)
    case twoFactorCancelled
    case certificateConflict
    case certificateCreation(String)
    case deviceRegistration(String)
    case appID(String)
    case profile(String)
    case missingUDID
    case sessionExpired

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Sign in with your Apple Account first."
        case .noTeam:
            return "This Apple Account does not have a development team."
        case .noAnisetteServer:
            return "No anisette server is configured. Add one in Apple Account settings."
        case .anisette(let message):
            return "Apple sign-in data could not be generated. \(message)"
        case .authentication(let message):
            return "Apple Account sign-in failed. \(message)"
        case .twoFactorCancelled:
            return "Two-factor verification was cancelled."
        case .certificateConflict:
            return "This team already has a development certificate, but its private key is not on this device. Reset the signing certificate below if you want Black Bundle to replace it. This can break apps signed with the old certificate."
        case .certificateCreation(let message):
            return "Apple did not create a signing certificate. \(message)"
        case .deviceRegistration(let message):
            return "This device could not be registered with Apple. \(message)"
        case .appID(let message):
            return "Apple did not create an App ID. \(message)"
        case .profile(let message):
            return "Apple did not create a provisioning profile. \(message)"
        case .missingUDID:
            return "Black Bundle needs this device's UDID. Import a pairing file in Settings → Device install first."
        case .sessionExpired:
            return "The Apple Account session expired. Sign in again."
        }
    }
}

// MARK: - Anisette servers

struct AnisetteServer: Identifiable, Hashable, Codable, Sendable {
    var name: String
    var address: String

    var id: String { address }

    var url: URL? {
        guard let url = URL(string: address),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    var host: String { url?.host ?? address }

    static let bundled: [AnisetteServer] = [
        .init(name: "SideStore", address: "https://ani.sidestore.io"),
        .init(name: "SideStore (.app)", address: "https://ani.sidestore.app"),
        .init(name: "nythepegasus", address: "https://ani.npeg.us"),
        .init(name: "WE. Studio", address: "https://anisette.wedotstud.io"),
        .init(name: "crystall1nedev", address: "https://anisette.crystall1ne.dev")
    ]
}

struct AnisetteDataResult: Sendable {
    var data: ALTAnisetteData
    var userAgent: String?
    var serverName: String
    var clientInfo: String?
}

// MARK: - Keychain helpers

private enum AnisetteVault {
    private static let service = "local.blackbundle.anisette"

    static func load(account: String) -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else {
            return nil
        }
        return item as? Data
    }

    static func save(_ data: Data, account: String) {
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(match as CFDictionary)
        var query = match
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecValueData as String] = data
        SecItemAdd(query as CFDictionary, nil)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum AppleSessionVault {
    private static let service = "local.blackbundle.apple-session"
    private static let account = "current"

    static func load() -> AppleSessionToken? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(AppleSessionToken.self, from: data)
    }

    static func save(_ token: AppleSessionToken) {
        guard let data = try? JSONEncoder().encode(token) else { return }
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(match as CFDictionary)
        var query = match
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecValueData as String] = data
        SecItemAdd(query as CFDictionary, nil)
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Device identity

struct AnisetteIdentity: Sendable {
    static let byteCount = 16

    let bytes: Data

    init?(bytes: Data) {
        guard bytes.count == Self.byteCount else { return nil }
        self.bytes = bytes
    }

    static func loadOrCreate() -> AnisetteIdentity {
        let account = "device-identity"
        if let data = AnisetteVault.load(account: account),
           let identity = AnisetteIdentity(bytes: data) {
            return identity
        }
        var generator = SystemRandomNumberGenerator()
        let data = Data((0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        AnisetteVault.save(data, account: account)
        return AnisetteIdentity(bytes: data)!
    }

    var identifier: String { bytes.base64EncodedString() }

    var localUserID: String {
        SHA256.hash(data: bytes).map { String(format: "%02X", $0) }.joined()
    }

    var deviceIdentifier: String {
        var uuid = UUID()
        withUnsafeMutableBytes(of: &uuid) { destination in
            _ = bytes.copyBytes(to: destination)
        }
        return uuid.uuidString
    }

    static func reset() {
        AnisetteVault.delete(account: "device-identity")
    }
}

// MARK: - Remote anisette

enum RemoteAnisetteClient {
    private static let timeout: TimeInterval = 20
    private static let provisioningTimeout: TimeInterval = 30
    private static let appleLookupURL = URL(string: "https://gsa.apple.com/grandslam/GsService2/lookup")!

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = 90
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static func fetch(from server: AnisetteServer) async throws -> AnisetteDataResult {
        guard let base = server.url else {
            throw AppleAccountError.anisette("\(server.name) does not have a usable address.")
        }

        do {
            let result = try await fetchVersion3(from: base, serverName: server.name)
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Legacy servers expose the headers at the root. Try them before
            // surfacing the v3 error.
            if let legacy = try? await fetchLegacy(from: base, serverName: server.name) {
                return legacy
            }
            throw AppleAccountError.anisette(error.localizedDescription)
        }
    }

    // MARK: v3

    private static func fetchVersion3(from base: URL, serverName: String) async throws -> AnisetteDataResult {
        let client = try await clientInformation(from: base, serverName: serverName)
        let identity = AnisetteIdentity.loadOrCreate()
        let blobAccount = "adi-\(serverName)-\(base.host ?? "server")"

        var blob = AnisetteVault.load(account: blobAccount)
        if blob == nil {
            blob = try await provision(against: base, clientInfo: client.info, userAgent: client.userAgent, identity: identity)
            if let blob {
                AnisetteVault.save(blob, account: blobAccount)
            }
        }
        guard let provisioningBlob = blob else {
            throw AppleAccountError.anisette("The server did not return provisioning data.")
        }

        do {
            return try await headers(
                from: base,
                identity: identity,
                provisioningBlob: provisioningBlob,
                fallbackClientInfo: client.info,
                userAgent: client.userAgent,
                serverName: serverName
            )
        } catch {
            // A reset server invalidates the cached ADI blob. Provision once
            // more instead of making the user clear app data.
            AnisetteVault.delete(account: blobAccount)
            let fresh = try await provision(against: base, clientInfo: client.info, userAgent: client.userAgent, identity: identity)
            guard let fresh else {
                throw AppleAccountError.anisette("The server did not return provisioning data.")
            }
            AnisetteVault.save(fresh, account: blobAccount)
            return try await headers(
                from: base,
                identity: identity,
                provisioningBlob: fresh,
                fallbackClientInfo: client.info,
                userAgent: client.userAgent,
                serverName: serverName
            )
        }
    }

    private struct ClientInformation: Sendable {
        var info: String
        var userAgent: String
    }

    private static func clientInformation(from base: URL, serverName: String) async throws -> ClientInformation {
        let url = base.appendingPathComponent("v3").appendingPathComponent("client_info")
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AppleAccountError.anisette("\(serverName) returned an invalid client_info response.")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppleAccountError.anisette("\(serverName) returned invalid client_info JSON.")
        }
        let info = string(in: object, keys: ["client_info", "clientInfo"])
        let userAgent = string(in: object, keys: ["user_agent", "userAgent"])
        guard let info, let userAgent else {
            throw AppleAccountError.anisette("\(serverName) client_info is missing fields.")
        }
        return ClientInformation(info: info, userAgent: userAgent)
    }

    private static func provision(
        against base: URL,
        clientInfo: String,
        userAgent: String,
        identity: AnisetteIdentity
    ) async throws -> Data? {
        let links = try await appleProvisioningLinks(
            clientInfo: clientInfo,
            userAgent: userAgent,
            identity: identity
        )
        guard var components = URLComponents(
            url: base.appendingPathComponent("v3").appendingPathComponent("provisioning_session"),
            resolvingAgainstBaseURL: true
        ) else {
            throw AppleAccountError.anisette("The anisette server address is invalid.")
        }
        components.scheme = components.scheme == "http" ? "ws" : "wss"
        guard let socketURL = components.url else {
            throw AppleAccountError.anisette("The anisette provisioning URL is invalid.")
        }

        let socket = session.webSocketTask(with: socketURL)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        while true {
            let message = try await withThrowingTaskGroup(of: URLSessionWebSocketTask.Message.self) { group in
                group.addTask {
                    try await socket.receive()
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(provisioningTimeout))
                    throw AppleAccountError.anisette("Anisette provisioning timed out.")
                }
                guard let first = try await group.next() else {
                    throw AppleAccountError.anisette("Anisette provisioning stopped.")
                }
                group.cancelAll()
                return first
            }

            let text: String
            switch message {
            case .string(let value):
                text = value
            case .data(let data):
                text = String(decoding: data, as: UTF8.self)
            @unknown default:
                throw AppleAccountError.anisette("The provisioning session sent an unsupported message.")
            }

            guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let result = json["result"] as? String else {
                throw AppleAccountError.anisette("The provisioning session sent an invalid message.")
            }

            switch result {
            case "GiveIdentifier":
                try await send(["identifier": identity.identifier], on: socket)
            case "GiveStartProvisioningData":
                let spim = try await appleStartProvisioning(
                    url: links.start,
                    clientInfo: clientInfo,
                    userAgent: userAgent,
                    identity: identity
                )
                try await send(["spim": spim], on: socket)
            case "GiveEndProvisioningData":
                guard let cpim = json["cpim"] as? String else {
                    throw AppleAccountError.anisette("The provisioning server did not return cpim.")
                }
                let finish = try await appleFinishProvisioning(
                    url: links.finish,
                    cpim: cpim,
                    clientInfo: clientInfo,
                    userAgent: userAgent,
                    identity: identity
                )
                try await send(["ptm": finish.ptm, "tk": finish.tk], on: socket)
            case "ProvisioningSuccess":
                guard let encoded = json["adi_pb"] as? String,
                      let blob = Data(base64Encoded: encoded),
                      !blob.isEmpty else {
                    throw AppleAccountError.anisette("The provisioning server did not return ADI data.")
                }
                return blob
            default:
                let message = (json["message"] as? String) ?? "The provisioning server returned \(result)."
                throw AppleAccountError.anisette(message)
            }
        }
    }

    private static func send(_ payload: [String: String], on socket: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: payload)
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }

    private static func headers(
        from base: URL,
        identity: AnisetteIdentity,
        provisioningBlob: Data,
        fallbackClientInfo: String,
        userAgent: String,
        serverName: String
    ) async throws -> AnisetteDataResult {
        var request = URLRequest(
            url: base.appendingPathComponent("v3").appendingPathComponent("get_headers")
        )
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = timeout
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "identifier": identity.identifier,
            "adi_pb": provisioningBlob.base64EncodedString()
        ])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AppleAccountError.anisette("\(serverName) returned an invalid get_headers response.")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppleAccountError.anisette("\(serverName) returned invalid get_headers JSON.")
        }
        if let result = object["result"] as? String, result == "GetHeadersError" {
            throw AppleAccountError.anisette((object["message"] as? String) ?? "The server rejected the provisioning data.")
        }

        guard let machineID = string(in: object, keys: ["X-Apple-I-MD-M", "machineID"]),
              let oneTimePassword = string(in: object, keys: ["X-Apple-I-MD", "oneTimePassword"]),
              let routingInfoText = string(in: object, keys: ["X-Apple-I-MD-RINFO", "routingInfo"]),
              let routingInfo = UInt64(routingInfoText) else {
            throw AppleAccountError.anisette("\(serverName) is missing the Apple anisette headers.")
        }
        let clientInfo = string(in: object, keys: ["X-MMe-Client-Info", "deviceDescription"]) ?? fallbackClientInfo

        let anisette = ALTAnisetteData(
            machineID: machineID,
            oneTimePassword: oneTimePassword,
            localUserID: identity.localUserID,
            routingInfo: routingInfo,
            deviceUniqueIdentifier: identity.deviceIdentifier,
            deviceSerialNumber: "0",
            deviceDescription: clientInfo,
            date: Date(),
            locale: Locale.current,
            timeZone: TimeZone.current
        )
        return AnisetteDataResult(
            data: anisette,
            userAgent: userAgent,
            serverName: serverName,
            clientInfo: clientInfo
        )
    }

    // MARK: Apple provisioning

    private static func appleProvisioningLinks(
        clientInfo: String,
        userAgent: String,
        identity: AnisetteIdentity
    ) async throws -> (start: URL, finish: URL) {
        var request = appleRequest(
            url: appleLookupURL,
            clientInfo: clientInfo,
            userAgent: userAgent,
            identity: identity
        )
        request.httpMethod = "GET"
        let data = try await appleData(for: request, stage: "Apple sign-in lookup")
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let urls = plist["urls"] as? [String: Any],
              let startString = urls["midStartProvisioning"] as? String,
              let finishString = urls["midFinishProvisioning"] as? String,
              let start = URL(string: startString),
              let finish = URL(string: finishString) else {
            throw AppleAccountError.anisette("Apple did not return provisioning endpoints.")
        }
        return (start, finish)
    }

    private static func appleStartProvisioning(
        url: URL,
        clientInfo: String,
        userAgent: String,
        identity: AnisetteIdentity
    ) async throws -> String {
        var request = appleRequest(url: url, clientInfo: clientInfo, userAgent: userAgent, identity: identity)
        request.httpMethod = "POST"
        request.httpBody = try plistBody(request: [:])
        let data = try await appleData(for: request, stage: "Apple provisioning start")
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let response = plist["Response"] as? [String: Any],
              let spim = response["spim"] as? String,
              !spim.isEmpty else {
            throw AppleAccountError.anisette("Apple did not return spim.")
        }
        return spim
    }

    private static func appleFinishProvisioning(
        url: URL,
        cpim: String,
        clientInfo: String,
        userAgent: String,
        identity: AnisetteIdentity
    ) async throws -> (ptm: String, tk: String) {
        var request = appleRequest(url: url, clientInfo: clientInfo, userAgent: userAgent, identity: identity)
        request.httpMethod = "POST"
        request.httpBody = try plistBody(request: ["cpim": cpim])
        let data = try await appleData(for: request, stage: "Apple provisioning finish")
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let response = plist["Response"] as? [String: Any],
              let ptm = response["ptm"] as? String,
              let tk = response["tk"] as? String else {
            throw AppleAccountError.anisette("Apple did not return ptm/tk.")
        }
        return (ptm, tk)
    }

    private static func appleRequest(
        url: URL,
        clientInfo: String,
        userAgent: String,
        identity: AnisetteIdentity
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/x-xml-plist", forHTTPHeaderField: "Content-Type")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(clientInfo, forHTTPHeaderField: "X-MMe-Client-Info")
        request.setValue(identity.localUserID, forHTTPHeaderField: "X-Apple-I-MD-LU")
        request.setValue(identity.deviceIdentifier, forHTTPHeaderField: "X-Mme-Device-Id")
        request.setValue(Locale.current.identifier, forHTTPHeaderField: "X-Apple-Locale")
        request.setValue(TimeZone.current.abbreviation() ?? "UTC", forHTTPHeaderField: "X-Apple-I-TimeZone")
        request.setValue(ISO8601DateFormatter().string(from: Date()), forHTTPHeaderField: "X-Apple-I-Client-Time")
        return request
    }

    private static func plistBody(request: [String: String]) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["Header": [:], "Request": request],
            format: .xml,
            options: 0
        )
    }

    private static func appleData(for request: URLRequest, stage: String) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AppleAccountError.anisette("\(stage) returned an invalid response.")
        }
        return data
    }

    // MARK: Legacy

    private static func fetchLegacy(from base: URL, serverName: String) async throws -> AnisetteDataResult {
        var request = URLRequest(url: base)
        request.timeoutInterval = timeout
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AppleAccountError.anisette("\(serverName) returned an invalid legacy response.")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppleAccountError.anisette("\(serverName) returned invalid legacy JSON.")
        }
        let machineID = string(in: object, keys: ["X-Apple-I-MD-M", "machineID"])
        let oneTimePassword = string(in: object, keys: ["X-Apple-I-MD", "oneTimePassword"])
        let routingInfoText = string(in: object, keys: ["X-Apple-I-MD-RINFO", "routingInfo"])
        let localUserID = string(in: object, keys: ["X-Apple-I-MD-LU", "localUserID"])
        let deviceIdentifier = string(in: object, keys: ["X-Mme-Device-Id", "deviceUniqueIdentifier"])
        let clientInfo = string(in: object, keys: ["X-MMe-Client-Info", "deviceDescription"])

        guard let machineID, let oneTimePassword, let routingInfoText, let routingInfo = UInt64(routingInfoText) else {
            throw AppleAccountError.anisette("\(serverName) did not return the required headers.")
        }

        let identity = AnisetteIdentity.loadOrCreate()
        let anisette = ALTAnisetteData(
            machineID: machineID,
            oneTimePassword: oneTimePassword,
            localUserID: localUserID ?? identity.localUserID,
            routingInfo: routingInfo,
            deviceUniqueIdentifier: deviceIdentifier ?? identity.deviceIdentifier,
            deviceSerialNumber: "0",
            deviceDescription: clientInfo ?? "<MacBookPro13,2> <macOS;13.1;22C65> <com.apple.AuthKit/1 (com.apple.dt.Xcode/3594.4.19)>",
            date: Date(),
            locale: Locale.current,
            timeZone: TimeZone.current
        )
        return AnisetteDataResult(
            data: anisette,
            userAgent: nil,
            serverName: serverName,
            clientInfo: clientInfo
        )
    }

    private static func string(in object: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = object[key] as? String, !value.isEmpty {
                return value
            }
            if let value = object[key] as? NSNumber {
                return value.stringValue
            }
            if let pair = object.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }) {
                if let text = pair.value as? String, !text.isEmpty {
                    return text
                }
                if let number = pair.value as? NSNumber {
                    return number.stringValue
                }
            }
        }
        return nil
    }
}

// MARK: - AltSign bridge

extension ALTAccount: @unchecked Sendable {}
extension ALTAppleAPISession: @unchecked Sendable {}
extension ALTAnisetteData: @unchecked Sendable {}
extension ALTTeam: @unchecked Sendable {}
extension ALTDevice: @unchecked Sendable {}
extension ALTX509Certificate: @unchecked Sendable {}
extension ALTCertificate: @unchecked Sendable {}
extension ALTAppID: @unchecked Sendable {}
extension ALTProvisioningProfile: @unchecked Sendable {}

/// Thin async wrappers around AltSign's callback API.
enum AppleSignInBridge {
    static func authenticate(
        appleID: String,
        password: String,
        anisetteData: ALTAnisetteData,
        xcodeVersion: String,
        verificationHandler: @escaping (@escaping (String?) -> Void) -> Void
    ) async throws -> (ALTAccount, ALTAppleAPISession) {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.sharedAPI.authenticate(
                appleID: appleID,
                password: password,
                anisetteData: anisetteData,
                xcodeVersion: xcodeVersion,
                verificationHandler: verificationHandler
            ) { account, session, error in
                if let account, let session {
                    continuation.resume(returning: (account, session))
                } else {
                    continuation.resume(throwing: AppleAccountError.authentication(
                        error?.localizedDescription ?? "Apple returned no account session."
                    ))
                }
            }
        }
    }

    static func fetchTeams(account: ALTAccount, session: ALTAppleAPISession) async throws -> [ALTTeam] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.sharedAPI.fetchTeams(for: account, session: session) { teams, error in
                if let teams {
                    continuation.resume(returning: teams)
                } else {
                    continuation.resume(throwing: AppleAccountError.authentication(
                        error?.localizedDescription ?? "Apple returned no teams."
                    ))
                }
            }
        }
    }

    static func fetchDevices(team: ALTTeam, session: ALTAppleAPISession) async throws -> [ALTDevice] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.sharedAPI.fetchDevices(for: team, types: [.iphone, .ipad], session: session) { devices, error in
                if let devices {
                    continuation.resume(returning: devices)
                } else {
                    continuation.resume(throwing: AppleAccountError.deviceRegistration(
                        error?.localizedDescription ?? "Apple returned no devices."
                    ))
                }
            }
        }
    }

    static func registerDevice(
        name: String,
        identifier: String,
        type: ALTDeviceType,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> ALTDevice {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.sharedAPI.registerDevice(
                name: name,
                identifier: identifier,
                type: type,
                team: team,
                session: session
            ) { device, error in
                if let device {
                    continuation.resume(returning: device)
                } else {
                    continuation.resume(throwing: AppleAccountError.deviceRegistration(
                        error?.localizedDescription ?? "Apple rejected the device."
                    ))
                }
            }
        }
    }

    static func fetchCertificates(team: ALTTeam, session: ALTAppleAPISession) async throws -> [ALTX509Certificate] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.sharedAPI.fetchCertificates(for: team, session: session) { certificates, error in
                if let certificates {
                    continuation.resume(returning: certificates)
                } else {
                    continuation.resume(throwing: AppleAccountError.certificateCreation(
                        error?.localizedDescription ?? "Apple returned no certificates."
                    ))
                }
            }
        }
    }

    static func addCertificate(
        machineName: String,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> ALTCertificate {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.sharedAPI.addCertificate(
                machineName: machineName,
                to: team,
                session: session
            ) { certificate, error in
                if let certificate {
                    continuation.resume(returning: certificate)
                } else {
                    continuation.resume(throwing: AppleAccountError.certificateCreation(
                        error?.localizedDescription ?? "Apple rejected the certificate request."
                    ))
                }
            }
        }
    }

    static func revokeCertificate(
        _ certificate: ALTX509Certificate,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ALTAppleAPI.sharedAPI.revoke(certificate, for: team, session: session) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: AppleAccountError.certificateCreation(
                        error?.localizedDescription ?? "Apple did not revoke the certificate."
                    ))
                }
            }
        }
    }

    static func fetchAppIDs(team: ALTTeam, session: ALTAppleAPISession) async throws -> [ALTAppID] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.sharedAPI.fetchAppIDs(for: team, session: session) { appIDs, error in
                if let appIDs {
                    continuation.resume(returning: appIDs)
                } else {
                    continuation.resume(throwing: AppleAccountError.appID(
                        error?.localizedDescription ?? "Apple returned no App IDs."
                    ))
                }
            }
        }
    }

    static func addAppID(
        name: String,
        bundleIdentifier: String,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> ALTAppID {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.sharedAPI.addAppID(
                withName: name,
                bundleIdentifier: bundleIdentifier,
                team: team,
                session: session
            ) { appID, error in
                if let appID {
                    continuation.resume(returning: appID)
                } else {
                    continuation.resume(throwing: AppleAccountError.appID(
                        error?.localizedDescription ?? "Apple rejected the App ID."
                    ))
                }
            }
        }
    }

    static func fetchProfile(
        appID: ALTAppID,
        deviceType: ALTDeviceType,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> ALTProvisioningProfile {
        try await ALTAppleAPI.sharedAPI.fetchProvisioningProfile(
            for: appID,
            deviceType: deviceType,
            team: team,
            session: session
        )
    }

    static func deleteProfile(
        _ profile: ALTProvisioningProfile,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws {
        try await ALTAppleAPI.sharedAPI.deleteProvisioningProfile(profile, for: team, session: session)
    }

    static func fetchFreshProfile(
        appID: ALTAppID,
        deviceType: ALTDeviceType,
        team: ALTTeam,
        session: ALTAppleAPISession,
        deleteExisting: Bool
    ) async throws -> ALTProvisioningProfile {
        if deleteExisting,
           let existing = try? await fetchProfile(
               appID: appID,
               deviceType: deviceType,
               team: team,
               session: session
           ) {
            try? await deleteProfile(existing, team: team, session: session)
        }
        return try await fetchProfile(
            appID: appID,
            deviceType: deviceType,
            team: team,
            session: session
        )
    }
}
