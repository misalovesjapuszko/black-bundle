import Foundation
import Observation

// MARK: - Library

/// One imported IPA plus the state of the last signing pass for it.
struct LibraryApp: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    /// Original filename, shown if the bundle has no usable display name.
    var fileName: String
    var name: String
    var bundleIdentifier: String
    var version: String
    var sizeBytes: Int64
    var importedAt: Date
    /// Filename inside the icon cache directory. `nil` means use generated artwork.
    var iconFileName: String?
    /// Filename inside the imported IPA directory.
    var ipaFileName: String

    var signedFileName: String?
    var signedAt: Date?
    var signedBundleIdentifier: String?
    var signedVersion: String?
    var signedCredentialName: String?
    var signedProfileName: String?
    var signedCredentialID: UUID?
    var signedProfileID: UUID?
    var signedProfileExpiration: Date?
    var refreshOptions: SignOptions?
    var lastRefreshedAt: Date?
    var installedAt: Date?
    var lastError: String?
    var metadataError: String?

    init(
        id: UUID = UUID(),
        fileName: String,
        name: String,
        bundleIdentifier: String = "",
        version: String = "",
        sizeBytes: Int64 = 0,
        importedAt: Date = Date(),
        iconFileName: String? = nil,
        ipaFileName: String
    ) {
        self.id = id
        self.fileName = fileName
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.sizeBytes = sizeBytes
        self.importedAt = importedAt
        self.iconFileName = iconFileName
        self.ipaFileName = ipaFileName
        self.signedFileName = nil
        self.signedAt = nil
        self.signedBundleIdentifier = nil
        self.signedVersion = nil
        self.signedCredentialName = nil
        self.signedProfileName = nil
        self.signedCredentialID = nil
        self.signedProfileID = nil
        self.signedProfileExpiration = nil
        self.refreshOptions = nil
        self.lastRefreshedAt = nil
        self.installedAt = nil
        self.lastError = nil
        self.metadataError = nil
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return (fileName as NSString).deletingPathExtension
    }

    var hasMetadata: Bool { !bundleIdentifier.isEmpty }

    var subtitle: String {
        if bundleIdentifier.isEmpty {
            return "App info not read yet"
        }
        if version.isEmpty {
            return bundleIdentifier
        }
        return "\(bundleIdentifier) · \(version)"
    }
}

// MARK: - Credentials

struct SigningCredential: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var fileName: String
    var subjectCommonName: String
    var organizationName: String?
    var keyAlgorithm: String
    var expirationDate: Date
    var importedAt: Date
    var serialNumber: String? = nil
    var teamIdentifier: String? = nil
    var generatedByAppleAccount: Bool = false

    private enum CodingKeys: String, CodingKey {
        case id
        case fileName
        case subjectCommonName
        case organizationName
        case keyAlgorithm
        case expirationDate
        case importedAt
        case serialNumber
        case teamIdentifier
        case generatedByAppleAccount
    }

    init(
        id: UUID,
        fileName: String,
        subjectCommonName: String,
        organizationName: String?,
        keyAlgorithm: String,
        expirationDate: Date,
        importedAt: Date,
        serialNumber: String? = nil,
        teamIdentifier: String? = nil,
        generatedByAppleAccount: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.subjectCommonName = subjectCommonName
        self.organizationName = organizationName
        self.keyAlgorithm = keyAlgorithm
        self.expirationDate = expirationDate
        self.importedAt = importedAt
        self.serialNumber = serialNumber
        self.teamIdentifier = teamIdentifier
        self.generatedByAppleAccount = generatedByAppleAccount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        fileName = try container.decode(String.self, forKey: .fileName)
        subjectCommonName = (try? container.decodeIfPresent(String.self, forKey: .subjectCommonName)) ?? ""
        organizationName = try? container.decodeIfPresent(String.self, forKey: .organizationName)
        keyAlgorithm = (try? container.decodeIfPresent(String.self, forKey: .keyAlgorithm)) ?? ""
        expirationDate = try container.decode(Date.self, forKey: .expirationDate)
        importedAt = try container.decode(Date.self, forKey: .importedAt)
        serialNumber = try? container.decodeIfPresent(String.self, forKey: .serialNumber)
        teamIdentifier = try? container.decodeIfPresent(String.self, forKey: .teamIdentifier)
        generatedByAppleAccount = (try? container.decodeIfPresent(Bool.self, forKey: .generatedByAppleAccount)) ?? false
    }

    var displayName: String {
        subjectCommonName.isEmpty ? fileName : subjectCommonName
    }

    var isExpired: Bool { expirationDate <= Date() }
}

struct ProvisioningProfileRecord: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var fileName: String
    var name: String
    var teamIdentifier: String
    var teamName: String?
    var applicationIdentifier: String?
    var profileUUID: String?
    var expirationDate: Date?
    var deviceCount: Int?
    var developerCertificateCount: Int
    var importedAt: Date

    var displayName: String {
        name.isEmpty ? fileName : name
    }

    var isWildcard: Bool {
        guard let pattern = applicationIdentifier else { return false }
        // The entitlement is <team-id>.<bundle-pattern>.
        let bundlePattern: String
        if pattern.hasPrefix(teamIdentifier + ".") {
            bundlePattern = String(pattern.dropFirst(teamIdentifier.count + 1))
        } else {
            bundlePattern = pattern
        }
        return bundlePattern == "*" || bundlePattern.hasSuffix(".*")
    }

    var isExpired: Bool {
        guard let expirationDate else { return false }
        return expirationDate <= Date()
    }

    var appIDPattern: String {
        guard let pattern = applicationIdentifier else { return "Unknown App ID" }
        if pattern.hasPrefix(teamIdentifier + ".") {
            return String(pattern.dropFirst(teamIdentifier.count + 1))
        }
        return pattern
    }

    func supports(bundleIdentifier: String) -> Bool {
        let target = BundleIdentifier.normalized(bundleIdentifier)
        guard !target.isEmpty, let pattern = applicationIdentifier else { return false }
        let expected = "\(teamIdentifier).\(target)"
        if pattern == expected { return true }
        let bundlePattern = pattern.hasPrefix(teamIdentifier + ".")
            ? String(pattern.dropFirst(teamIdentifier.count + 1))
            : pattern
        if bundlePattern == "*" || bundlePattern == target { return true }
        if bundlePattern.hasSuffix(".*") {
            let prefix = String(bundlePattern.dropLast(2))
            return target.hasPrefix(prefix + ".")
        }
        return false
    }
}

// MARK: - Signing

/// Values captured from the sign sheet when the user starts a run.
struct SignOptions: Sendable, Equatable, Codable, Hashable {
    var bundleIdentifier: String
    var displayName: String
    var version: String
    var minimumOSVersion: String
    var removeExtensions: Bool
    var removeWatchApps: Bool
    var removeUISupportedDevices: Bool
    var enableDocuments: Bool
    var fastMode: Bool
    var forceRebuild: Bool
}

struct SignOutcome: Sendable, Equatable {
    var outputURL: URL
    var signedCodeCount: Int
    var cachedCodeCount: Int
    var sealedBundleCount: Int
    var duration: TimeInterval
    var outputSize: Int64
}

struct SignPreflight: Sendable, Equatable {
    var isReady: Bool
    var message: String
    var warnings: [String]

    static func blocked(_ message: String) -> SignPreflight {
        SignPreflight(isReady: false, message: message, warnings: [])
    }
}

/// Live state for one signing run. The sign sheet watches this object.
@MainActor
@Observable
final class SigningSession {
    let id = UUID()
    let appID: UUID
    let appName: String
    let startedAt = Date()

    var phase = "Preparing"
    var messages: [String] = []
    var isRunning = true
    var outcome: SignOutcome?
    var errorMessage: String?

    init(appID: UUID, appName: String) {
        self.appID = appID
        self.appName = appName
    }

    func record(_ message: String) {
        let cleaned = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if messages.last != cleaned {
            messages.append(cleaned)
        }
        if messages.count > 400 {
            messages.removeFirst(messages.count - 400)
        }
    }

    func setPhase(_ value: String) {
        phase = value
    }

    func complete(_ outcome: SignOutcome) {
        self.outcome = outcome
        phase = "Finished"
        isRunning = false
        record("Done in \(Formatters.duration(outcome.duration))")
    }

    func fail(_ message: String) {
        errorMessage = message
        phase = "Failed"
        isRunning = false
        record(message)
    }
}

// MARK: - Alerts / persistence

struct UserAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

// MARK: - Apple Account

struct AppleTeamRecord: Identifiable, Codable, Hashable, Sendable {
    var identifier: String
    var name: String
    var type: String

    var id: String { identifier }

    var typeLabel: String {
        switch type.lowercased() {
        case "free": return "Free"
        case "individual": return "Individual"
        case "organization": return "Organization"
        default: return type.isEmpty ? "Team" : type
        }
    }
}

struct AppleAccountRecord: Codable, Hashable, Sendable {
    var appleID: String
    var identifier: String
    var firstName: String
    var lastName: String
    var teamIdentifier: String
    var teamName: String
    var teamType: String
    var signedInAt: Date

    var displayName: String {
        let name = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? appleID : name
    }
}

struct AppleSessionToken: Codable, Hashable, Sendable {
    var dsid: String
    var authToken: String
    var appleID: String
    var teamIdentifier: String?
}

enum AppleAuthState: Equatable, Sendable {
    case signedOut
    case signingIn
    case awaitingTwoFactor
    case ready
    case failed(String)
}

// MARK: - Store

struct StoreSourceRecord: Identifiable, Codable, Hashable, Sendable {
    var url: String
    var name: String
    var identifier: String?
    var iconURL: String?
    var addedAt: Date
    var lastFetchedAt: Date?
    var appCount: Int?

    var id: String { url }

    var displayName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? url : name
    }
}

struct PersistedState: Codable {
    var version: Int = 1
    var apps: [LibraryApp] = []
    var credentials: [SigningCredential] = []
    var profiles: [ProvisioningProfileRecord] = []
    var appleAccount: AppleAccountRecord?
    var appleTeams: [AppleTeamRecord] = []
    var storeSources: [StoreSourceRecord] = []

    private enum CodingKeys: String, CodingKey {
        case version
        case apps
        case credentials
        case profiles
        case appleAccount
        case appleTeams
        case storeSources
    }

    init(
        version: Int = 1,
        apps: [LibraryApp] = [],
        credentials: [SigningCredential] = [],
        profiles: [ProvisioningProfileRecord] = [],
        appleAccount: AppleAccountRecord? = nil,
        appleTeams: [AppleTeamRecord] = [],
        storeSources: [StoreSourceRecord] = []
    ) {
        self.version = version
        self.apps = apps
        self.credentials = credentials
        self.profiles = profiles
        self.appleAccount = appleAccount
        self.appleTeams = appleTeams
        self.storeSources = storeSources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        apps = (try? container.decodeIfPresent([LibraryApp].self, forKey: .apps)) ?? []
        credentials = (try? container.decodeIfPresent([SigningCredential].self, forKey: .credentials)) ?? []
        profiles = (try? container.decodeIfPresent([ProvisioningProfileRecord].self, forKey: .profiles)) ?? []
        appleAccount = try? container.decodeIfPresent(AppleAccountRecord.self, forKey: .appleAccount)
        appleTeams = (try? container.decodeIfPresent([AppleTeamRecord].self, forKey: .appleTeams)) ?? []
        storeSources = (try? container.decodeIfPresent([StoreSourceRecord].self, forKey: .storeSources)) ?? []
    }
}

// MARK: - Formatting helpers

enum Formatters {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    static func bytes(_ count: Int64) -> String {
        byteFormatter.string(fromByteCount: max(0, count))
    }

    static func date(_ value: Date?) -> String {
        guard let value else { return "—" }
        return dateFormatter.string(from: value)
    }

    static func day(_ value: Date?) -> String {
        guard let value else { return "—" }
        return dayFormatter.string(from: value)
    }

    static func relative(_ value: Date?) -> String {
        guard let value else { return "Never" }
        let interval = Date().timeIntervalSince(value)
        if interval < 0 { return "Just now" }
        if interval < 60 { return "Just now" }
        if interval < 3_600 { return "\(Int(interval / 60))m ago" }
        if interval < 86_400 { return "\(Int(interval / 3_600))h ago" }
        let days = Int(interval / 86_400)
        if days < 7 { return "\(days)d ago" }
        return day(value)
    }

    static func duration(_ interval: TimeInterval) -> String {
        if interval < 1 {
            return "under a second"
        }
        if interval < 60 {
            return String(format: "%.1f s", interval)
        }
        let minutes = Int(interval) / 60
        let seconds = Int(interval) % 60
        return "\(minutes)m \(seconds)s"
    }

    static func daysRemaining(until date: Date?) -> Int? {
        guard let date else { return nil }
        return Calendar.current.dateComponents([.day], from: Date(), to: date).day
    }
}

enum BundleIdentifier {
    static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isValid(_ value: String) -> Bool {
        let trimmed = normalized(value)
        guard !trimmed.isEmpty, trimmed.count <= 255 else { return false }

        let labels = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return false }

        for label in labels {
            guard !label.isEmpty, label.count <= 63 else { return false }
            guard label.first != "-", label.last != "-" else { return false }
            guard label.allSatisfy({ character in
                character.isASCII
                    && (character.isLetter || character.isNumber || character == "-")
            }) else {
                return false
            }
        }
        return true
    }
}
