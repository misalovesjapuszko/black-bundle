import Foundation
import CoreFoundation
import Darwin
import RorkSign

// MARK: - Metadata

struct ImportedAppMetadata: Sendable {
    var name: String
    var bundleIdentifier: String
    var version: String
}

enum MetadataService {
    static func extract(ipaURL: URL, iconDestination: URL) throws -> ImportedAppMetadata {
        let workspace = AppPaths.temp.appendingPathComponent(
            "metadata-\(UUID().uuidString)",
            isDirectory: true
        )
        try AppPaths.fileManager.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? AppPaths.fileManager.removeItem(at: workspace) }

        let report = try RorkSigner.extractIPAMetadata(
            at: ipaURL,
            outputDirectory: workspace
        )

        if !report.iconName.isEmpty {
            let source = workspace.appendingPathComponent(report.iconName)
            if AppPaths.fileManager.fileExists(atPath: source.path) {
                try? AppPaths.fileManager.removeItem(at: iconDestination)
                try? AppPaths.fileManager.copyItem(at: source, to: iconDestination)
            }
        }

        return ImportedAppMetadata(
            name: report.appName,
            bundleIdentifier: report.appBundleIdentifier,
            version: report.appVersion
        )
    }
}

// MARK: - Signing

enum SigningError: LocalizedError {
    case missingFile(String)
    case emptyBundleIdentifier
    case invalidBundleIdentifier(String)
    case profileExpired
    case certificateExpired
    case certificateNotYetValid
    case profileDoesNotSupportBundleID(String, String)
    case invalidMinimumOS(String)
    case outputMissing
    case temporaryDirectoryUnavailable

    var errorDescription: String? {
        switch self {
        case .missingFile(let name):
            return "The file \(name) is missing. Re-import it and try again."
        case .emptyBundleIdentifier:
            return "Enter a bundle identifier before signing."
        case .invalidBundleIdentifier(let value):
            return "“\(value)” is not a valid bundle identifier. Use letters, numbers, periods, and hyphens."
        case .profileExpired:
            return "This provisioning profile has expired. Import a fresh profile."
        case .certificateExpired:
            return "This signing certificate has expired. Import a fresh certificate."
        case .certificateNotYetValid:
            return "This signing certificate is not valid yet. Check the device date and the certificate validity period."
        case .profileDoesNotSupportBundleID(let bundleID, let pattern):
            return "The selected profile authorizes “\(pattern)”, not “\(bundleID)”. Change the bundle identifier or choose a profile with a matching App ID."
        case .invalidMinimumOS(let value):
            return "“\(value)” is not a valid minimum iOS version. Use a value like 16.0."
        case .outputMissing:
            return "The signer finished but did not produce an IPA. Check the signing log and try again."
        case .temporaryDirectoryUnavailable:
            return "A temporary signing directory could not be created."
        }
    }
}

enum SigningService {
    static func sign(
        ipaURL: URL,
        outputURL: URL,
        p12URL: URL,
        profileURL: URL,
        password: String,
        currentDisplayName: String,
        currentVersion: String,
        options: SignOptions,
        cacheURL: URL,
        progress: @escaping @Sendable (String) -> Void
    ) throws -> SignOutcome {
        let fileManager = AppPaths.fileManager
        guard fileManager.fileExists(atPath: ipaURL.path) else {
            throw SigningError.missingFile(ipaURL.lastPathComponent)
        }
        guard fileManager.fileExists(atPath: p12URL.path) else {
            throw SigningError.missingFile(p12URL.lastPathComponent)
        }
        guard fileManager.fileExists(atPath: profileURL.path) else {
            throw SigningError.missingFile(profileURL.lastPathComponent)
        }

        let bundleID = BundleIdentifier.normalized(options.bundleIdentifier)
        guard !bundleID.isEmpty else {
            throw SigningError.emptyBundleIdentifier
        }
        guard BundleIdentifier.isValid(bundleID) else {
            throw SigningError.invalidBundleIdentifier(bundleID)
        }

        let startedAt = Date()
        let credentialData = try Data(contentsOf: p12URL)
        let profileData = try Data(contentsOf: profileURL)

        progress("Checking certificate and profile…")

        let profile = try RorkSigner.decodeProvisioningProfile(profileData)
        if profile.isExpired() {
            throw SigningError.profileExpired
        }
        guard profile.supportsBundleIdentifier(bundleID) else {
            throw SigningError.profileDoesNotSupportBundleID(
                bundleID,
                profile.authorizedBundleIdentifier ?? profile.applicationIdentifier ?? "an unknown App ID"
            )
        }

        let credentialReport = try RorkSigner.checkProfileCredential(
            provisioningProfileData: profileData,
            credentialData: credentialData,
            password: password
        )
        let leaf = credentialReport.signingCredential.leafCertificate
        if leaf.isNotYetValid() {
            throw SigningError.certificateNotYetValid
        }
        if leaf.isExpired() {
            throw SigningError.certificateExpired
        }

        try fileManager.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        // Sign into a sibling staging file so a failed run never destroys a
        // previously signed output with the same name.
        let stagingOutput = outputURL.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).ipa")
        try? fileManager.removeItem(at: stagingOutput)

        let workspace = AppPaths.temp.appendingPathComponent(
            "sign-\(UUID().uuidString)",
            isDirectory: true
        )
        do {
            try fileManager.createDirectory(at: workspace, withIntermediateDirectories: true)
        } catch {
            throw SigningError.temporaryDirectoryUnavailable
        }
        defer { try? fileManager.removeItem(at: workspace) }

        let trimmedName = options.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedVersion = options.version.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMinimumOS = options.minimumOSVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedMinimumOS.isEmpty,
           trimmedMinimumOS.range(of: #"^[0-9]+(\.[0-9]+){0,2}$"#, options: .regularExpression) == nil {
            throw SigningError.invalidMinimumOS(trimmedMinimumOS)
        }

        let displayName: String? = (trimmedName.isEmpty || trimmedName == currentDisplayName)
            ? nil
            : trimmedName
        let version: String? = (trimmedVersion.isEmpty || trimmedVersion == currentVersion)
            ? nil
            : trimmedVersion

        let diagnostics = SigningDiagnostics(eventHandler: { level, message in
            if level == .info {
                progress(message)
            }
        })

        var appOptions = AppSigningOptions(
            bundleIdentifier: bundleID,
            rootProvisioningProfile: profileData,
            displayName: displayName,
            bundleVersion: version,
            minimumOSVersion: trimmedMinimumOS.isEmpty ? nil : trimmedMinimumOS,
            enableDocuments: options.enableDocuments,
            removeExtensions: options.removeExtensions,
            removeWatchApps: options.removeWatchApps,
            removeUISupportedDevices: options.removeUISupportedDevices,
            embedProvisioningProfiles: true,
            codeDirectoryHashingMode: .sha256Only,
            signingCache: SigningCacheOptions(
                directoryURL: cacheURL,
                readExistingEntries: !options.forceRebuild
            ),
            diagnostics: diagnostics
        )
        appOptions.rootEntitlementsXML = ""
        appOptions.entitlementsResourceName = nil

        progress("Signing \(bundleID)…")

        let report: IPAArchiveSigningReport
        do {
            report = try RorkSigner.signIPA(
                at: ipaURL,
                outputURL: stagingOutput,
                provisioningProfileData: profileData,
                credentialData: credentialData,
                password: password,
                options: appOptions,
                archiveCompressionMode: options.fastMode ? .stored : .deflated,
                temporaryDirectory: workspace
            )
        } catch {
            try? fileManager.removeItem(at: stagingOutput)
            throw error
        }

        guard fileManager.fileExists(atPath: stagingOutput.path) else {
            throw SigningError.outputMissing
        }

        do {
            if fileManager.fileExists(atPath: outputURL.path) {
                _ = try fileManager.replaceItemAt(outputURL, withItemAt: stagingOutput)
            } else {
                try fileManager.moveItem(at: stagingOutput, to: outputURL)
            }
        } catch {
            try? fileManager.removeItem(at: stagingOutput)
            throw error
        }

        guard fileManager.fileExists(atPath: outputURL.path) else {
            throw SigningError.outputMissing
        }

        let attributes = try? fileManager.attributesOfItem(atPath: outputURL.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0

        return SignOutcome(
            outputURL: outputURL,
            signedCodeCount: report.signedCodePaths.count,
            cachedCodeCount: report.cachedCodePaths.count,
            sealedBundleCount: report.sealedBundlePaths.count,
            duration: Date().timeIntervalSince(startedAt),
            outputSize: size
        )
    }
}

// MARK: - Installation

enum InstallationError: LocalizedError {
    case unavailable
    case failed(Int32)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "The private installation service is not available on this iOS build."
        case .failed(let code):
            return "iOS rejected the install (code \(code)). A normal sandboxed app is not allowed to install other apps. Share the signed IPA and use AltStore, SideStore, or Files, or install this app on a device that grants the MobileInstallation entitlement."
        }
    }
}

enum InstallationService {
    /// Best-effort on-device install through MobileInstallation.
    ///
    /// This only succeeds when the running app was signed with
    /// `com.apple.private.mobileinstall.allowedSPI` (TrollStore, a jailbroken
    /// device, or a special enterprise certificate). On a stock device the
    /// signing half still works; the signed IPA must be exported.
    static func install(ipaURL: URL) throws {
        typealias InstallFunction = @convention(c) (
            CFString,
            CFDictionary?,
            UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?
        ) -> Int32

        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/MobileInstallation.framework/MobileInstallation",
            RTLD_NOW
        ) else {
            throw InstallationError.unavailable
        }
        defer { dlclose(handle) }

        guard let symbol = dlsym(handle, "MobileInstallationInstall") else {
            throw InstallationError.unavailable
        }

        let install = unsafeBitCast(symbol, to: InstallFunction.self)
        let options: [String: Any] = ["ApplicationType": "User"]
        let result = install(ipaURL.path as CFString, options as CFDictionary, nil, nil)

        guard result == 0 else {
            throw InstallationError.failed(result)
        }
    }
}
