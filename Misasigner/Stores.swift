import Foundation
import Security

// MARK: - Paths

enum AppPaths {
    static let fileManager = FileManager.default

    static var applicationSupport: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("BlackBundle", isDirectory: true)
    }

    static var documents: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
    }

    static var imports: URL {
        documents.appendingPathComponent("Imported", isDirectory: true)
    }

    static var signed: URL {
        documents.appendingPathComponent("Signed", isDirectory: true)
    }

    static var icons: URL {
        applicationSupport.appendingPathComponent("Icons", isDirectory: true)
    }

    static var credentials: URL {
        applicationSupport.appendingPathComponent("Credentials", isDirectory: true)
    }

    static var signingCache: URL {
        applicationSupport.appendingPathComponent("SigningCache", isDirectory: true)
    }

    static var temp: URL {
        fileManager.temporaryDirectory.appendingPathComponent("BlackBundle", isDirectory: true)
    }

    static var stateFile: URL {
        applicationSupport.appendingPathComponent("state.json")
    }

    static func importURL(fileName: String) -> URL {
        imports.appendingPathComponent(fileName)
    }

    static func signedURL(fileName: String) -> URL {
        signed.appendingPathComponent(fileName)
    }

    static func iconURL(for appID: UUID) -> URL {
        icons.appendingPathComponent("\(appID.uuidString).png")
    }

    static func p12URL(fileName: String) -> URL {
        credentials.appendingPathComponent(fileName)
    }

    static func profileURL(fileName: String) -> URL {
        credentials.appendingPathComponent(fileName)
    }

    static func prepare() throws {
        for directory in [applicationSupport, imports, signed, icons, credentials, signingCache, temp] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        var noBackup = URLResourceValues()
        noBackup.isExcludedFromBackup = true
        for directory in [imports, signed, icons, credentials, signingCache, temp] {
            var mutable = directory
            try? mutable.setResourceValues(noBackup)
        }
    }

    static func clearTemporaryFiles() {
        let contents = (try? fileManager.contentsOfDirectory(
            at: temp,
            includingPropertiesForKeys: nil
        )) ?? []
        for url in contents {
            try? fileManager.removeItem(at: url)
        }
    }

    static func clearSigningStagingFiles() {
        let contents = (try? fileManager.contentsOfDirectory(
            at: signed,
            includingPropertiesForKeys: nil
        )) ?? []
        for url in contents where url.lastPathComponent.hasPrefix(".") {
            try? fileManager.removeItem(at: url)
        }
    }

    static func size(of directory: URL) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }
}

// MARK: - Keychain

enum KeychainError: LocalizedError {
    case status(OSStatus)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .status(let status):
            if let message = SecCopyErrorMessageString(status, nil) {
                return "Keychain error: \(message as String)"
            }
            return "Keychain error \(status)."
        case .invalidData:
            return "The saved credential password could not be read."
        }
    }
}

enum KeychainStore {
    private static let service = "local.blackbundle.credential-password"

    private static func query(for id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString
        ]
    }

    static func setPassword(_ password: String, for id: UUID) throws {
        var base = query(for: id)
        SecItemDelete(base as CFDictionary)

        guard !password.isEmpty else { return }

        base[kSecValueData as String] = Data(password.utf8)
        base[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let status = SecItemAdd(base as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.status(status)
        }
    }

    static func password(for id: UUID) throws -> String {
        var lookup = query(for: id)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)

        if status == errSecItemNotFound {
            return ""
        }
        guard status == errSecSuccess else {
            throw KeychainError.status(status)
        }
        guard let data = item as? Data,
              let password = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidData
        }
        return password
    }

    static func deletePassword(for id: UUID) {
        SecItemDelete(query(for: id) as CFDictionary)
    }
}

// MARK: - Provisioning profile payload

struct ProvisioningProfileDetails: Sendable {
    var name: String?
    var teamName: String?
    var uuid: String?
    var expirationDate: Date?
    var deviceCount: Int?
}

enum ProfileInspector {
    static func details(from profileData: Data) -> ProvisioningProfileDetails {
        guard let plistData = extractPlist(from: profileData),
              let object = try? PropertyListSerialization.propertyList(
                from: plistData,
                options: [],
                format: nil
              ),
              let dictionary = object as? [String: Any] else {
            return ProvisioningProfileDetails()
        }

        let expiration: Date?
        if let date = dictionary["ExpirationDate"] as? Date {
            expiration = date
        } else if let string = dictionary["ExpirationDate"] as? String {
            expiration = ISO8601DateFormatter().date(from: string)
        } else {
            expiration = nil
        }

        return ProvisioningProfileDetails(
            name: dictionary["Name"] as? String,
            teamName: dictionary["TeamName"] as? String,
            uuid: dictionary["UUID"] as? String,
            expirationDate: expiration,
            deviceCount: (dictionary["ProvisionedDevices"] as? [Any])?.count
        )
    }

    /// A `.mobileprovision` is a CMS envelope around a plist. The signing
    /// library already decodes the fields it needs; this extraction is only for
    /// the friendlier display fields (name, UUID, device count).
    static func extractPlist(from data: Data) -> Data? {
        let xmlStart = data.range(of: Data("<?xml".utf8))
        let xmlEnd = data.range(of: Data("</plist>".utf8), options: .backwards)
        if let start = xmlStart?.lowerBound,
           let end = xmlEnd?.upperBound,
           start < end {
            return data.subdata(in: start..<end)
        }

        if let start = data.range(of: Data("bplist00".utf8))?.lowerBound {
            let candidate = data.subdata(in: start..<data.count)
            if (try? PropertyListSerialization.propertyList(
                from: candidate,
                options: [],
                format: nil
            )) != nil {
                return candidate
            }
        }
        return nil
    }
}
