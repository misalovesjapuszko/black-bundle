import Foundation
import Observation
import UIKit
import RorkSign
import AltSign
import Security

struct StorageUsage: Sendable, Equatable {
    var importedBytes: Int64 = 0
    var signedBytes: Int64 = 0
    var cacheBytes: Int64 = 0
    var totalBytes: Int64 { importedBytes + signedBytes + cacheBytes }
}

@MainActor
@Observable
final class AppModel {
    enum Tab: Hashable {
        case store
        case library
        case settings
    }

    var tab: Tab = .store

    var apps: [LibraryApp] = []
    var credentials: [SigningCredential] = []
    var profiles: [ProvisioningProfileRecord] = []

    var darkMode: Bool {
        didSet { UserDefaults.standard.set(darkMode, forKey: "blackbundle.darkMode") }
    }

    var fastMode: Bool {
        didSet { UserDefaults.standard.set(fastMode, forKey: "blackbundle.fastMode") }
    }

    var directInstallEnabled: Bool {
        didSet { UserDefaults.standard.set(directInstallEnabled, forKey: "blackbundle.directInstall") }
    }

    var refreshRemindersEnabled: Bool {
        didSet { UserDefaults.standard.set(refreshRemindersEnabled, forKey: "blackbundle.refreshReminders") }
    }

    var autoRefreshEnabled: Bool {
        didSet { UserDefaults.standard.set(autoRefreshEnabled, forKey: "blackbundle.autoRefresh") }
    }

    var refreshLeadDays: Int {
        didSet { UserDefaults.standard.set(refreshLeadDays, forKey: "blackbundle.refreshLeadDays") }
    }

    var refreshNotificationsAuthorized = false
    var autoRefreshRunning = false
    var autoRefreshStatus: String?
    var lastAutoRefreshAt: Date?
    var refreshingAppIDs: Set<UUID> = []

    var alert: UserAlert?
    var importing = false
    var importProgress: String?
    var metadataLoading: Set<UUID> = []
    var signingSession: SigningSession?
    var installingAppID: UUID?
    var installPhase: String?
    var installUploadProgress: Double = 0
    var installDeviceProgress: Double = 0
    var installUsesPairing = false

    // Apple Account
    var appleAccount: AppleAccountRecord?
    var appleTeams: [AppleTeamRecord] = []
    var appleAuthState: AppleAuthState = .signedOut
    var appleAuthMessage: String?
    var appleTwoFactorPrompt = false
    var appleTwoFactorCode = ""
    var appleNeedsTeamSelection = false
    var appleAnisetteServers: [AnisetteServer] = AnisetteServer.bundled
    var appleAnisetteServerID: String = AnisetteServer.bundled[0].address
    var appleBusy = false
    var appleCertificateSerial: String?
    var appleProfileNeedsRefresh = false
    var showAppleAccount = false
    var showCredentials = false
    var showStoreSources = false

    // Store
    var storeSources: [StoreSourceRecord] = []
    var storeApps: [StoreApp] = []
    var storeLoading = false
    var storeError: String?
    var storeLastUpdated: Date?
    var storeSelectedSourceID: String?
    var storeActionStatus: String?
    var storeLastError: String?
    var storeDownloadProgress: Double?

    var autoInstallAfterSigning: UUID?

    private var appleSession: ALTAppleAPISession?
    private var appleSessionToken: AppleSessionToken?
    private var appleTwoFactorReply: ((String?) -> Void)?
    private var appleTwoFactorRequestedAt: Date?
    private var appleSigningTeam: ALTTeam?

    private var didLoad = false

    init() {
        let defaults = UserDefaults.standard
        darkMode = defaults.bool(forKey: "blackbundle.darkMode")
        if defaults.object(forKey: "blackbundle.fastMode") == nil {
            fastMode = true
        } else {
            fastMode = defaults.bool(forKey: "blackbundle.fastMode")
        }
        directInstallEnabled = defaults.bool(forKey: "blackbundle.directInstall")
        refreshRemindersEnabled = defaults.bool(forKey: "blackbundle.refreshReminders")
        autoRefreshEnabled = defaults.bool(forKey: "blackbundle.autoRefresh")
        let storedLead = defaults.object(forKey: "blackbundle.refreshLeadDays") as? Int
        refreshLeadDays = min(max(storedLead ?? 2, 1), 3)
        lastAutoRefreshAt = defaults.object(forKey: "blackbundle.lastAutoRefresh") as? Date
    }

    // MARK: Lifecycle

    func bootstrap() async {
        guard !didLoad else { return }
        didLoad = true

        do {
            try AppPaths.prepare()
        } catch {
            presentError("Storage unavailable", error.localizedDescription)
        }
        AppPaths.clearTemporaryFiles()
        AppPaths.clearSigningStagingFiles()
        loadState()
        validateStoredFiles()
        loadAppleDefaults()
        await prepareRefreshFeatures()
        await bootstrapStore()
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: AppPaths.stateFile) else { return }
        do {
            let state = try JSONDecoder().decode(PersistedState.self, from: data)
            apps = state.apps
            credentials = state.credentials
            profiles = state.profiles
            appleAccount = state.appleAccount
            appleTeams = state.appleTeams
            storeSources = state.storeSources
            appleAuthState = state.appleAccount == nil ? .signedOut : .ready
        } catch {
            let backup = AppPaths.stateFile.appendingPathExtension("bak")
            try? AppPaths.fileManager.removeItem(at: backup)
            try? AppPaths.fileManager.copyItem(at: AppPaths.stateFile, to: backup)
            presentError(
                "Library could not be loaded",
                "The saved library data is unreadable. A backup was kept as state.json.bak. New imports will still work. \(error.localizedDescription)"
            )
        }
    }

    private func validateStoredFiles() {
        let fileManager = AppPaths.fileManager

        apps = apps.compactMap { app in
            var updated = app
            guard fileManager.fileExists(atPath: AppPaths.importURL(fileName: app.ipaFileName).path) else {
                return nil
            }
            if let signedName = app.signedFileName,
               !fileManager.fileExists(atPath: AppPaths.signedURL(fileName: signedName).path) {
                updated.signedFileName = nil
                updated.signedAt = nil
                updated.signedBundleIdentifier = nil
                updated.signedVersion = nil
                updated.signedCredentialName = nil
                updated.signedProfileName = nil
                updated.signedCredentialID = nil
                updated.signedProfileID = nil
                updated.signedProfileExpiration = nil
                updated.refreshOptions = nil
                updated.lastRefreshedAt = nil
            }
            if let iconName = app.iconFileName,
               !fileManager.fileExists(atPath: AppPaths.icons.appendingPathComponent(iconName).path) {
                updated.iconFileName = nil
            }
            return updated
        }

        credentials = credentials.filter {
            fileManager.fileExists(atPath: AppPaths.p12URL(fileName: $0.fileName).path)
        }
        profiles = profiles.filter {
            fileManager.fileExists(atPath: AppPaths.profileURL(fileName: $0.fileName).path)
        }
    }

    private func saveState() {
        let state = PersistedState(
            version: 1,
            apps: apps,
            credentials: credentials,
            profiles: profiles,
            appleAccount: appleAccount,
            appleTeams: appleTeams,
            storeSources: storeSources
        )
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: AppPaths.stateFile, options: .atomic)
        } catch {
            presentError("Could not save library", error.localizedDescription)
        }
    }

    // MARK: - Store

    private func loadAppleDefaults() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "blackbundle.anisetteServers"),
           let saved = try? JSONDecoder().decode([AnisetteServer].self, from: data) {
            for server in saved where !appleAnisetteServers.contains(where: { $0.address == server.address }) {
                appleAnisetteServers.append(server)
            }
        }
        if let stored = defaults.string(forKey: "blackbundle.anisetteServer"),
           appleAnisetteServers.contains(where: { $0.address == stored }) {
            appleAnisetteServerID = stored
        } else if let first = appleAnisetteServers.first {
            appleAnisetteServerID = first.address
        }

        if storeSources.isEmpty {
            let seeded = defaults.bool(forKey: "blackbundle.didSeedStoreSources")
            if !seeded {
                storeSources = StoreService.recommendedSources()
                defaults.set(true, forKey: "blackbundle.didSeedStoreSources")
                saveState()
            }
        } else {
            defaults.set(true, forKey: "blackbundle.didSeedStoreSources")
        }
        if appleAccount != nil {
            appleSessionToken = AppleSessionVault.load()
            if appleSessionToken == nil {
                appleAuthState = .failed("Sign in again to restore the Apple Account session.")
            }
        }
    }

    func bootstrapStore() async {
        guard !storeSources.isEmpty, storeApps.isEmpty else { return }
        await refreshStore()
    }

    func refreshStore() async {
        guard !storeLoading else { return }
        storeLoading = true
        storeError = nil
        defer { storeLoading = false }

        var fetchedApps: [StoreApp] = []
        var failures: [String] = []

        for source in storeSources {
            do {
                let document = try await StoreService.fetch(source: source)
                fetchedApps.append(contentsOf: document.apps)
                if let index = storeSources.firstIndex(where: { $0.url == source.url }) {
                    storeSources[index].name = document.name
                    storeSources[index].identifier = document.identifier
                    storeSources[index].iconURL = document.iconURL
                    storeSources[index].lastFetchedAt = Date()
                    storeSources[index].appCount = document.apps.count
                }
            } catch is CancellationError {
                return
            } catch {
                failures.append("\(source.displayName): \(error.localizedDescription)")
            }
        }

        if !fetchedApps.isEmpty {
            storeApps = fetchedApps.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            storeLastUpdated = Date()
            saveState()
        }

        if !failures.isEmpty {
            storeError = failures.joined(separator: "\n")
        }
    }

    func addStoreSource(_ rawURL: String) async {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            presentError("Invalid source", "Enter a full source URL beginning with https://.")
            return
        }
        guard !storeSources.contains(where: { $0.url == trimmed }) else {
            presentError("Source already added", "That source is already in your list.")
            return
        }

        let record = StoreSourceRecord(
            url: trimmed,
            name: url.host ?? "Source",
            identifier: nil,
            iconURL: nil,
            addedAt: Date(),
            lastFetchedAt: nil,
            appCount: nil
        )
        storeSources.append(record)
        saveState()
        await refreshStore()
    }

    func removeStoreSource(_ source: StoreSourceRecord) {
        storeSources.removeAll { $0.url == source.url }
        storeApps.removeAll { $0.sourceIdentifier == source.identifier || $0.sourceName == source.name }
        saveState()
    }

    func restoreRecommendedStoreSources() async {
        for source in StoreService.recommendedSources() where !storeSources.contains(where: { $0.url == source.url }) {
            storeSources.append(source)
        }
        saveState()
        await refreshStore()
    }

    func appCount(for source: StoreSourceRecord) -> Int {
        storeApps.filter { $0.sourceIdentifier == source.identifier || $0.sourceName == source.name }.count
    }

    func installStoreApp(_ app: StoreApp) async {
        guard !appleBusy, !importing, installingAppID == nil,
              signingSession?.isRunning != true,
              !autoRefreshRunning,
              refreshingAppIDs.isEmpty,
              storeActionStatus == nil || storeActionStatus?.hasPrefix("Installed") == true else {
            presentError("Busy", "Wait for the current import, sign, or install to finish.")
            return
        }
        guard appleAccount != nil else {
            showAppleAccount = true
            return
        }
        guard PairingInstaller.hasPairingFile else {
            presentError(
                "Device install not set up",
                "Black Bundle needs a pairing file to install apps. Open Settings → Device install, import a pairing file once, then try again."
            )
            return
        }

        var temporaryURL: URL?
        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Black Bundle store install") {}
        defer {
            if let temporaryURL {
                try? AppPaths.fileManager.removeItem(at: temporaryURL)
            }
            storeDownloadProgress = nil
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }
        }

        storeLastError = nil
        do {
            storeActionStatus = "Downloading \(app.name)…"
            let downloaded = try await StoreService.download(app)
            temporaryURL = downloaded

            storeActionStatus = "Importing \(app.name)…"
            let appID: UUID
            if let existing = apps.first(where: {
                $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
            }) {
                try await replaceImportedIPA(existing: existing, with: downloaded, storeApp: app)
                appID = existing.id
            } else {
                guard let imported = await importIPA(from: downloaded) else {
                    throw StoreServiceError.downloadFailed("The IPA could not be imported.")
                }
                appID = imported
            }

            storeActionStatus = "Preparing Apple signing profile…"
            let assets = try await ensureAppleSigningAssets(bundleIdentifier: app.bundleIdentifier)

            guard apps.contains(where: { $0.id == appID }) else {
                throw StoreServiceError.downloadFailed("The imported app disappeared.")
            }

            let options = SignOptions(
                bundleIdentifier: app.bundleIdentifier,
                displayName: app.name,
                version: app.latest.version,
                minimumOSVersion: "",
                removeExtensions: !assets.usedWildcardProfile,
                removeWatchApps: !assets.usedWildcardProfile,
                removeUISupportedDevices: false,
                enableDocuments: false,
                fastMode: fastMode,
                forceRebuild: false
            )

            autoInstallAfterSigning = appID
            storeActionStatus = "Signing \(app.name)…"
            startSigning(
                appID: appID,
                credentialID: assets.credential.id,
                profileID: assets.profile.id,
                options: options
            )

            if signingSession?.appID != appID {
                autoInstallAfterSigning = nil
                storeActionStatus = nil
                storeLastError = "Could not start signing. Another operation is already running."
                presentError("Could not start signing", "Another signing or install operation is already running.")
            }
        } catch is CancellationError {
            storeActionStatus = nil
        } catch {
            autoInstallAfterSigning = nil
            storeActionStatus = nil
            storeLastError = error.localizedDescription
            if let appleError = error as? AppleAccountError {
                appleAuthState = .failed(appleError.localizedDescription)
                appleAuthMessage = appleError.localizedDescription
                if case .sessionExpired = appleError {
                    showAppleAccount = true
                }
                if case .certificateConflict = appleError {
                    showAppleAccount = true
                }
            }
            presentError("Install failed", error.localizedDescription)
        }
    }

    private func replaceImportedIPA(
        existing: LibraryApp,
        with downloaded: URL,
        storeApp: StoreApp
    ) async throws {
        importing = true
        importProgress = "Updating \(storeApp.name)…"
        defer {
            importing = false
            importProgress = nil
        }

        let destination = AppPaths.importURL(fileName: existing.ipaFileName)
        let size = try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: AppPaths.imports, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: downloaded, to: destination)
            let attributes = try? fileManager.attributesOfItem(atPath: destination.path)
            return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }.value

        guard let index = apps.firstIndex(where: { $0.id == existing.id }) else {
            throw StoreServiceError.downloadFailed("The existing app disappeared.")
        }
        if let oldSigned = apps[index].signedFileName {
            try? AppPaths.fileManager.removeItem(at: AppPaths.signedURL(fileName: oldSigned))
        }
        apps[index].fileName = "\(Self.safeFileName(storeApp.name)).ipa"
        apps[index].name = storeApp.name
        apps[index].bundleIdentifier = storeApp.bundleIdentifier
        apps[index].version = storeApp.latest.version
        apps[index].sizeBytes = size
        apps[index].signedFileName = nil
        apps[index].signedAt = nil
        apps[index].signedBundleIdentifier = nil
        apps[index].signedVersion = nil
        apps[index].signedCredentialName = nil
        apps[index].signedProfileName = nil
        apps[index].signedCredentialID = nil
        apps[index].signedProfileID = nil
        apps[index].signedProfileExpiration = nil
        apps[index].refreshOptions = nil
        apps[index].lastError = nil
        apps[index].metadataError = nil
        saveState()

        importProgress = "Reading app info…"
        await refreshMetadata(appID: existing.id)
    }

    // MARK: Apple Account

    private func appleServer() -> AnisetteServer? {
        appleAnisetteServers.first(where: { $0.address == appleAnisetteServerID })
            ?? appleAnisetteServers.first
    }

    func selectAnisetteServer(_ address: String) {
        appleAnisetteServerID = address
        appleSession = nil
        UserDefaults.standard.set(address, forKey: "blackbundle.anisetteServer")
    }

    @discardableResult
    func addAnisetteServer(_ rawAddress: String) -> String? {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host,
              !host.isEmpty else {
            return "Enter a server URL beginning with https:// or http://."
        }
        let server = AnisetteServer(name: host, address: trimmed)
        if !appleAnisetteServers.contains(where: { $0.address == trimmed }) {
            appleAnisetteServers.append(server)
        }
        selectAnisetteServer(trimmed)
        if let data = try? JSONEncoder().encode(appleAnisetteServers) {
            UserDefaults.standard.set(data, forKey: "blackbundle.anisetteServers")
        }
        return nil
    }

    func currentAppleAccountObject() -> ALTAccount? {
        guard let record = appleAccount else { return nil }
        let account = ALTAccount()
        account.appleID = record.appleID
        account.identifier = record.identifier
        account.firstName = record.firstName
        account.lastName = record.lastName
        return account
    }

    func ensureAppleSession() async throws -> ALTAppleAPISession {
        if let appleSession {
            return appleSession
        }
        guard let record = appleAccount else {
            throw AppleAccountError.notSignedIn
        }
        guard let token = appleSessionToken ?? AppleSessionVault.load(),
              token.appleID.caseInsensitiveCompare(record.appleID) == .orderedSame else {
            throw AppleAccountError.sessionExpired
        }
        guard let server = appleServer() else {
            throw AppleAccountError.noAnisetteServer
        }

        let anisette = try await RemoteAnisetteClient.fetch(from: server)
        ALTAppleAPI.sharedAPI.authenticationUserAgent = anisette.userAgent
        let session = ALTAppleAPISession(
            dsid: token.dsid,
            authToken: token.authToken,
            anisetteData: anisette.data,
            xcodeVersion: "26.0"
        )
        appleSession = session
        appleSessionToken = token
        return session
    }

    func signInToApple(appleID: String, password: String) async {
        guard !appleBusy else { return }
        let email = appleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty, !password.isEmpty else {
            presentError("Apple Account", "Enter your Apple ID and password.")
            return
        }
        guard let server = appleServer() else {
            presentError("Anisette server", "Add an anisette server first.")
            return
        }

        appleBusy = true
        appleAuthState = .signingIn
        appleAuthMessage = "Getting Apple sign-in data from \(server.name)…"
        defer { appleBusy = false }

        do {
            let anisette = try await RemoteAnisetteClient.fetch(from: server)
            ALTAppleAPI.sharedAPI.authenticationUserAgent = anisette.userAgent
            appleAuthMessage = "Signing in to Apple…"

            let (account, session) = try await AppleSignInBridge.authenticate(
                appleID: email,
                password: password,
                anisetteData: anisette.data,
                xcodeVersion: "26.0",
                verificationHandler: { [weak self] reply in
                    Task { @MainActor [weak self] in
                        self?.requestTwoFactorCode(reply)
                    }
                }
            )

            appleAuthMessage = "Loading development teams…"
            let teams = try await AppleSignInBridge.fetchTeams(account: account, session: session)
            guard !teams.isEmpty else {
                throw AppleAccountError.noTeam
            }

            let teamRecords = teams.map {
                AppleTeamRecord(
                    identifier: $0.identifier,
                    name: $0.name,
                    type: Self.teamTypeLabel($0.type)
                )
            }
            let preferred = teams.first(where: { $0.type == .free })
                ?? teams.first(where: { $0.type == .individual })
                ?? teams[0]
            let record = AppleAccountRecord(
                appleID: account.appleID,
                identifier: account.identifier,
                firstName: account.firstName,
                lastName: account.lastName,
                teamIdentifier: preferred.identifier,
                teamName: preferred.name,
                teamType: Self.teamTypeLabel(preferred.type),
                signedInAt: Date()
            )
            let token = AppleSessionToken(
                dsid: session.dsid,
                authToken: session.authToken,
                appleID: account.appleID,
                teamIdentifier: preferred.identifier
            )

            appleAccount = record
            appleTeams = teamRecords
            appleSession = session
            appleSessionToken = token
            appleSigningTeam = nil
            appleCertificateSerial = nil
            appleAuthState = .ready
            appleAuthMessage = "Signed in as \(record.displayName)."
            appleNeedsTeamSelection = teamRecords.count > 1
            AppleSessionVault.save(token)
            saveState()
        } catch is CancellationError {
            appleAuthState = .signedOut
            appleAuthMessage = nil
        } catch {
            appleAuthState = .failed(error.localizedDescription)
            appleAuthMessage = error.localizedDescription
        }
    }

    func submitTwoFactorCode() {
        let code = appleTwoFactorCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else {
            cancelTwoFactor()
            return
        }
        appleTwoFactorPrompt = false
        appleTwoFactorCode = ""
        appleAuthState = .signingIn
        appleAuthMessage = "Verifying the two-factor code…"
        let reply = appleTwoFactorReply
        appleTwoFactorReply = nil
        reply?(code)
    }

    func cancelTwoFactor() {
        appleTwoFactorPrompt = false
        appleTwoFactorCode = ""
        appleAuthState = .failed(AppleAccountError.twoFactorCancelled.localizedDescription)
        appleAuthMessage = AppleAccountError.twoFactorCancelled.localizedDescription
        let reply = appleTwoFactorReply
        appleTwoFactorReply = nil
        reply?(nil)
    }

    private func requestTwoFactorCode(_ reply: @escaping (String?) -> Void) {
        appleTwoFactorReply = reply
        appleTwoFactorCode = ""
        appleTwoFactorPrompt = true
        appleTwoFactorRequestedAt = Date()
        appleAuthState = .awaitingTwoFactor
        appleAuthMessage = "Enter the six-digit code Apple sent to your trusted device."

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(300))
            guard let self, self.appleTwoFactorPrompt, self.appleTwoFactorReply != nil else { return }
            self.cancelTwoFactor()
        }
    }

    func selectAppleTeam(_ identifier: String) {
        guard let team = appleTeams.first(where: { $0.identifier == identifier }),
              var record = appleAccount else { return }
        record.teamIdentifier = team.identifier
        record.teamName = team.name
        record.teamType = team.type
        appleAccount = record
        appleSigningTeam = nil
        appleCertificateSerial = nil
        appleProfileNeedsRefresh = true
        saveState()
    }

    func signOutApple() {
        appleAccount = nil
        appleTeams = []
        appleSession = nil
        appleSessionToken = nil
        appleSigningTeam = nil
        appleCertificateSerial = nil
        appleProfileNeedsRefresh = false
        appleAuthState = .signedOut
        appleAuthMessage = nil
        appleNeedsTeamSelection = false
        AppleSessionVault.delete()
        saveState()
    }

    private static func teamTypeLabel(_ type: ALTTeamType) -> String {
        switch type {
        case .free: return "Free"
        case .individual: return "Individual"
        case .organization: return "Organization"
        default: return "Team"
        }
    }

    private func currentAppleTeam(session: ALTAppleAPISession) async throws -> ALTTeam {
        if let appleSigningTeam {
            return appleSigningTeam
        }
        guard let accountObject = currentAppleAccountObject(),
              let record = appleAccount else {
            throw AppleAccountError.notSignedIn
        }
        let teams = try await AppleSignInBridge.fetchTeams(account: accountObject, session: session)
        guard let team = teams.first(where: { $0.identifier == record.teamIdentifier })
                ?? teams.first(where: { $0.type == .free })
                ?? teams.first(where: { $0.type == .individual })
                ?? teams.first else {
            throw AppleAccountError.noTeam
        }
        appleSigningTeam = team
        return team
    }

    func ensureAppleSigningAssets(
        bundleIdentifier: String,
        forceProfileRefresh: Bool = false
    ) async throws -> (credential: SigningCredential, profile: ProvisioningProfileRecord, usedWildcardProfile: Bool) {
        guard appleAccount != nil else {
            throw AppleAccountError.notSignedIn
        }
        let session = try await ensureAppleSession()
        let team = try await currentAppleTeam(session: session)

        try await ensureAppleDeviceRegistered(team: team, session: session)
        let credential = try await ensureAppleCertificate(team: team, session: session)
        let profileResult = try await ensureAppleProfile(
            team: team,
            session: session,
            bundleIdentifier: bundleIdentifier,
            forceRefresh: forceProfileRefresh
        )
        return (credential, profileResult.profile, profileResult.wildcard)
    }

    private func ensureAppleDeviceRegistered(
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws {
        guard let udid = PairingInstaller.deviceUDID else {
            throw AppleAccountError.missingUDID
        }
        let devices = try await AppleSignInBridge.fetchDevices(team: team, session: session)
        if devices.contains(where: { $0.identifier.caseInsensitiveCompare(udid) == .orderedSame }) {
            return
        }
        let deviceType: ALTDeviceType = UIDevice.current.userInterfaceIdiom == .pad ? .ipad : .iphone
        _ = try await AppleSignInBridge.registerDevice(
            name: UIDevice.current.name,
            identifier: udid,
            type: deviceType,
            team: team,
            session: session
        )
    }

    private func ensureAppleCertificate(
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> SigningCredential {
        let certificates = try await AppleSignInBridge.fetchCertificates(team: team, session: session)
        let usableCertificates = certificates.filter {
            $0.expiryDate == .distantPast || $0.expiryDate > Date()
        }

        if let existing = credentials.first(where: { credential in
            credential.generatedByAppleAccount
                && credential.teamIdentifier == team.identifier
                && !credential.isExpired
                && credential.serialNumber.map { serial in
                    usableCertificates.contains(where: { $0.serialNumber == serial })
                } ?? false
        }) {
            return existing
        }

        guard usableCertificates.isEmpty else {
            throw AppleAccountError.certificateConflict
        }

        let certificate = try await AppleSignInBridge.addCertificate(
            machineName: "Black Bundle - \(UIDevice.current.name)",
            team: team,
            session: session
        )
        let p12Password = UUID().uuidString
        let p12 = try certificate.encryptedP12Data(password: p12Password)
        let credential = try await storeGeneratedCredential(
            data: p12,
            password: p12Password,
            teamIdentifier: team.identifier,
            serialNumber: certificate.serialNumber
        )
        appleCertificateSerial = certificate.serialNumber
        appleProfileNeedsRefresh = true
        return credential
    }

    private func ensureAppleProfile(
        team: ALTTeam,
        session: ALTAppleAPISession,
        bundleIdentifier: String,
        forceRefresh: Bool
    ) async throws -> (profile: ProvisioningProfileRecord, wildcard: Bool) {
        let shouldRefresh = forceRefresh || appleProfileNeedsRefresh

        // A batch refresh (or a second app in the same refresh pass) can reuse a
        // profile that was just minted. This avoids deleting and recreating the
        // same wildcard profile for every app while still renewing it per pass.
        if !appleProfileNeedsRefresh,
           let recent = profiles.first(where: {
            $0.teamIdentifier == team.identifier
                && $0.isWildcard
                && !$0.isExpired
                && $0.importedAt > Date().addingTimeInterval(-3600)
                && ($0.expirationDate ?? .distantPast) > Date().addingTimeInterval(86_400)
        }) {
            return (recent, true)
        }

        if !shouldRefresh,
           let existing = profiles.first(where: {
               $0.teamIdentifier == team.identifier
                   && $0.isWildcard
                   && !$0.isExpired
                   && ($0.expirationDate ?? .distantPast) > Date().addingTimeInterval(86_400)
           }) {
            return (existing, true)
        }

        let appIDs = try await AppleSignInBridge.fetchAppIDs(team: team, session: session)
        let wildcardIdentifier = "\(team.identifier).*"
        var wildcard = appIDs.first {
            $0.bundleIdentifier == "*" || $0.bundleIdentifier == wildcardIdentifier
        }

        if wildcard == nil {
            wildcard = try? await AppleSignInBridge.addAppID(
                name: "Black Bundle Wildcard",
                bundleIdentifier: "*",
                team: team,
                session: session
            )
        }

        if let wildcard {
            do {
                let profile = try await AppleSignInBridge.fetchFreshProfile(
                    appID: wildcard,
                    deviceType: .iphone,
                    team: team,
                    session: session,
                    deleteExisting: shouldRefresh
                )
                let record = try await storeGeneratedProfile(
                    data: profile.data,
                    name: profile.name,
                    teamIdentifier: team.identifier
                )
                appleProfileNeedsRefresh = false
                return (record, true)
            } catch {
                // Fall through to an explicit App ID profile if the account
                // does not support wildcard profiles.
            }
        }

        let explicitIdentifier = "\(team.identifier).\(BundleIdentifier.normalized(bundleIdentifier))"
        var explicit = appIDs.first {
            $0.bundleIdentifier == explicitIdentifier || $0.bundleIdentifier == bundleIdentifier
        }
        if explicit == nil {
            explicit = try await AppleSignInBridge.addAppID(
                name: "Black Bundle \(bundleIdentifier)",
                bundleIdentifier: BundleIdentifier.normalized(bundleIdentifier),
                team: team,
                session: session
            )
        }
        guard let explicit else {
            throw AppleAccountError.appID("Apple did not return an App ID for \(bundleIdentifier).")
        }
        let profile = try await AppleSignInBridge.fetchFreshProfile(
            appID: explicit,
            deviceType: .iphone,
            team: team,
            session: session,
            deleteExisting: shouldRefresh
        )
        let record = try await storeGeneratedProfile(
            data: profile.data,
            name: profile.name,
            teamIdentifier: team.identifier
        )
        appleProfileNeedsRefresh = false
        return (record, false)
    }

    func prepareAppleSigning() async {
        guard !appleBusy, appleAccount != nil else {
            showAppleAccount = true
            return
        }
        appleBusy = true
        appleAuthMessage = "Creating an Apple signing certificate and wildcard profile…"
        defer { appleBusy = false }

        do {
            let assets = try await ensureAppleSigningAssets(bundleIdentifier: "com.blackbundle.bootstrap")
            appleAuthState = .ready
            appleAuthMessage = assets.usedWildcardProfile
                ? "Ready. A wildcard development profile covers every app bundle."
                : "Ready. Profiles are created per app bundle."
        } catch {
            appleAuthState = .failed(error.localizedDescription)
            appleAuthMessage = error.localizedDescription
        }
    }

    func resetAppleCertificate() async {
        guard !appleBusy, appleAccount != nil else { return }
        appleBusy = true
        appleAuthMessage = "Revoking the existing development certificate…"
        defer { appleBusy = false }

        do {
            let session = try await ensureAppleSession()
            let team = try await currentAppleTeam(session: session)
            let certificates = try await AppleSignInBridge.fetchCertificates(team: team, session: session)
            for certificate in certificates {
                try await AppleSignInBridge.revokeCertificate(certificate, team: team, session: session)
            }

            for credential in credentials where credential.generatedByAppleAccount && credential.teamIdentifier == team.identifier {
                try? AppPaths.fileManager.removeItem(at: AppPaths.p12URL(fileName: credential.fileName))
                KeychainStore.deletePassword(for: credential.id)
                credentials.removeAll { $0.id == credential.id }
            }
            appleCertificateSerial = nil
            appleAuthState = .ready
            appleAuthMessage = "Certificate reset. The next install creates a new one."
            saveState()
        } catch {
            appleAuthState = .failed(error.localizedDescription)
            appleAuthMessage = error.localizedDescription
        }
    }

    private func storeGeneratedCredential(
        data: Data,
        password: String,
        teamIdentifier: String,
        serialNumber: String?
    ) async throws -> SigningCredential {
        let report = try await Task.detached(priority: .userInitiated) {
            try RorkSigner.checkPKCS12Identity(data, password: password)
        }.value

        let leaf = report.leafCertificate
        let id = UUID()
        let fileName = "\(id.uuidString).p12"
        do {
            try data.write(to: AppPaths.p12URL(fileName: fileName), options: .atomic)
            try KeychainStore.setPassword(password, for: id)
        } catch {
            try? AppPaths.fileManager.removeItem(at: AppPaths.p12URL(fileName: fileName))
            KeychainStore.deletePassword(for: id)
            throw error
        }

        let record = SigningCredential(
            id: id,
            fileName: fileName,
            subjectCommonName: leaf.subjectCommonName,
            organizationName: leaf.subjectOrganizationName.isEmpty ? nil : leaf.subjectOrganizationName,
            keyAlgorithm: leaf.keyAlgorithm,
            expirationDate: leaf.expirationDate,
            importedAt: Date(),
            serialNumber: serialNumber,
            teamIdentifier: teamIdentifier,
            generatedByAppleAccount: true
        )
        credentials.insert(record, at: 0)
        saveState()
        return record
    }

    private func storeGeneratedProfile(
        data: Data,
        name: String,
        teamIdentifier: String
    ) async throws -> ProvisioningProfileRecord {
        let decoded = try await Task.detached(priority: .userInitiated) {
            try RorkSigner.decodeProvisioningProfile(data)
        }.value
        let details = ProfileInspector.details(from: data)

        let id = UUID()
        let fileName = "\(id.uuidString).mobileprovision"
        try data.write(to: AppPaths.profileURL(fileName: fileName), options: .atomic)

        let record = ProvisioningProfileRecord(
            id: id,
            fileName: fileName,
            name: name.isEmpty ? "Apple Account profile" : name,
            teamIdentifier: decoded.teamIdentifier.isEmpty ? teamIdentifier : decoded.teamIdentifier,
            teamName: details.teamName,
            applicationIdentifier: decoded.applicationIdentifier,
            profileUUID: details.uuid,
            expirationDate: decoded.expirationDate ?? details.expirationDate,
            deviceCount: details.deviceCount,
            developerCertificateCount: decoded.developerCertificatesDER.count,
            importedAt: Date()
        )
        profiles.insert(record, at: 0)
        saveState()
        return record
    }

    // MARK: IPA import

    @discardableResult
    func importIPA(from source: URL) async -> UUID? {
        guard !importing else { return nil }
        guard source.pathExtension.lowercased() == "ipa" else {
            presentError("Import failed", "Choose a file with the .ipa extension.")
            return nil
        }

        importing = true
        importProgress = "Copying \(source.lastPathComponent)…"
        defer {
            importing = false
            importProgress = nil
        }

        do {
            let id = UUID()
            let fallbackName = (source.lastPathComponent as NSString).deletingPathExtension
            let fileName = "\(Self.safeFileName(fallbackName))-\(id.uuidString.prefix(8)).ipa"
            let destination = AppPaths.importURL(fileName: fileName)

            let size = try await Task.detached(priority: .userInitiated) {
                let fileManager = FileManager.default
                let accessed = source.startAccessingSecurityScopedResource()
                defer {
                    if accessed { source.stopAccessingSecurityScopedResource() }
                }

                try fileManager.createDirectory(
                    at: AppPaths.imports,
                    withIntermediateDirectories: true
                )
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.removeItem(at: destination)
                }
                try fileManager.copyItem(at: source, to: destination)

                let attributes = try? fileManager.attributesOfItem(atPath: destination.path)
                return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            }.value

            let app = LibraryApp(
                id: id,
                fileName: source.lastPathComponent,
                name: fallbackName,
                sizeBytes: size,
                ipaFileName: fileName
            )
            apps.insert(app, at: 0)
            saveState()

            importProgress = "Reading app info…"
            await refreshMetadata(appID: id)
            return id
        } catch {
            presentError("Import failed", error.localizedDescription)
            return nil
        }
    }

    func refreshMetadata(appID: UUID) async {
        guard !metadataLoading.contains(appID),
              let app = apps.first(where: { $0.id == appID }) else {
            return
        }

        metadataLoading.insert(appID)
        defer { metadataLoading.remove(appID) }

        let ipaURL = AppPaths.importURL(fileName: app.ipaFileName)
        let iconURL = AppPaths.iconURL(for: app.id)

        do {
            let metadata = try await Task.detached(priority: .utility) {
                try MetadataService.extract(ipaURL: ipaURL, iconDestination: iconURL)
            }.value

            guard let index = apps.firstIndex(where: { $0.id == appID }) else { return }
            if !metadata.name.isEmpty {
                apps[index].name = metadata.name
            }
            if !metadata.bundleIdentifier.isEmpty {
                apps[index].bundleIdentifier = metadata.bundleIdentifier
            }
            if !metadata.version.isEmpty {
                apps[index].version = metadata.version
            }
            apps[index].iconFileName = AppPaths.fileManager.fileExists(atPath: iconURL.path)
                ? iconURL.lastPathComponent
                : nil
            IconImageCache.shared.remove(at: iconURL)
            apps[index].metadataError = nil
            saveState()
        } catch {
            guard let index = apps.firstIndex(where: { $0.id == appID }) else { return }
            apps[index].metadataError = error.localizedDescription
            saveState()
        }
    }

    func deleteApp(_ app: LibraryApp) {
        if signingSession?.appID == app.id, signingSession?.isRunning == true {
            presentError("Signing in progress", "Wait for the current signing run to finish before deleting this app.")
            return
        }
        if installingAppID == app.id {
            presentError("Installing in progress", "Wait for the current install to finish before deleting this app.")
            return
        }
        if refreshingAppIDs.contains(app.id) {
            presentError("Refresh in progress", "Wait for the current refresh to finish before deleting this app.")
            return
        }

        try? AppPaths.fileManager.removeItem(at: AppPaths.importURL(fileName: app.ipaFileName))
        if let signedName = app.signedFileName {
            try? AppPaths.fileManager.removeItem(at: AppPaths.signedURL(fileName: signedName))
        }
        try? AppPaths.fileManager.removeItem(at: AppPaths.iconURL(for: app.id))
        IconImageCache.shared.remove(at: AppPaths.iconURL(for: app.id))

        apps.removeAll { $0.id == app.id }
        if signingSession?.appID == app.id {
            signingSession = nil
        }
        RefreshNotifications.cancel(appID: app.id)
        saveState()
        Task { await rescheduleRefreshNotifications() }
    }

    // MARK: Credentials

    func importCredential(from url: URL, password: String) async throws -> SigningCredential {
        let data = try await Task.detached(priority: .userInitiated) {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            return try Data(contentsOf: url)
        }.value

        let report = try await Task.detached(priority: .userInitiated) {
            try RorkSigner.checkPKCS12Identity(data, password: password)
        }.value

        let leaf = report.leafCertificate
        guard !leaf.isNotYetValid() else {
            throw SigningError.certificateNotYetValid
        }
        guard !leaf.isExpired() else {
            throw SigningError.certificateExpired
        }

        let id = UUID()
        let fileName = "\(id.uuidString).p12"
        do {
            try data.write(to: AppPaths.p12URL(fileName: fileName), options: .atomic)
            try KeychainStore.setPassword(password, for: id)
        } catch {
            try? AppPaths.fileManager.removeItem(at: AppPaths.p12URL(fileName: fileName))
            KeychainStore.deletePassword(for: id)
            throw error
        }

        let record = SigningCredential(
            id: id,
            fileName: fileName,
            subjectCommonName: leaf.subjectCommonName,
            organizationName: leaf.subjectOrganizationName.isEmpty ? nil : leaf.subjectOrganizationName,
            keyAlgorithm: leaf.keyAlgorithm,
            expirationDate: leaf.expirationDate,
            importedAt: Date()
        )
        credentials.insert(record, at: 0)
        saveState()
        return record
    }

    func importProfile(from url: URL) async throws -> ProvisioningProfileRecord {
        let data = try await Task.detached(priority: .userInitiated) {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            return try Data(contentsOf: url)
        }.value

        let decoded = try await Task.detached(priority: .userInitiated) {
            try RorkSigner.decodeProvisioningProfile(data)
        }.value
        let details = ProfileInspector.details(from: data)

        let id = UUID()
        let fileName = "\(id.uuidString).mobileprovision"
        try data.write(to: AppPaths.profileURL(fileName: fileName), options: .atomic)

        let record = ProvisioningProfileRecord(
            id: id,
            fileName: fileName,
            name: details.name ?? (url.lastPathComponent as NSString).deletingPathExtension,
            teamIdentifier: decoded.teamIdentifier,
            teamName: details.teamName,
            applicationIdentifier: decoded.applicationIdentifier,
            profileUUID: details.uuid,
            expirationDate: decoded.expirationDate ?? details.expirationDate,
            deviceCount: details.deviceCount,
            developerCertificateCount: decoded.developerCertificatesDER.count,
            importedAt: Date()
        )
        profiles.insert(record, at: 0)
        saveState()
        return record
    }

    func deleteCredential(_ credential: SigningCredential) {
        guard signingSession?.isRunning != true else {
            presentError("Signing in progress", "Wait for the current signing run to finish before deleting a certificate.")
            return
        }
        guard !autoRefreshRunning, refreshingAppIDs.isEmpty else {
            presentError("Refresh in progress", "Wait for the current refresh to finish before deleting a certificate.")
            return
        }
        try? AppPaths.fileManager.removeItem(at: AppPaths.p12URL(fileName: credential.fileName))
        KeychainStore.deletePassword(for: credential.id)
        credentials.removeAll { $0.id == credential.id }
        saveState()
    }

    func deleteProfile(_ profile: ProvisioningProfileRecord) {
        guard signingSession?.isRunning != true else {
            presentError("Signing in progress", "Wait for the current signing run to finish before deleting a profile.")
            return
        }
        guard !autoRefreshRunning, refreshingAppIDs.isEmpty else {
            presentError("Refresh in progress", "Wait for the current refresh to finish before deleting a profile.")
            return
        }
        try? AppPaths.fileManager.removeItem(at: AppPaths.profileURL(fileName: profile.fileName))
        profiles.removeAll { $0.id == profile.id }
        saveState()
    }

    // MARK: Preflight

    func preflight(
        credentialID: UUID,
        profileID: UUID,
        bundleIdentifier: String
    ) async -> SignPreflight {
        let bundleID = BundleIdentifier.normalized(bundleIdentifier)
        guard !bundleID.isEmpty else {
            return .blocked("Enter a bundle identifier.")
        }
        guard BundleIdentifier.isValid(bundleID) else {
            return .blocked("That bundle identifier contains invalid characters.")
        }
        guard let credential = credentials.first(where: { $0.id == credentialID }) else {
            return .blocked("Choose a signing certificate.")
        }
        guard let profileRecord = profiles.first(where: { $0.id == profileID }) else {
            return .blocked("Choose a provisioning profile.")
        }
        if credential.isExpired {
            return .blocked("The selected signing certificate has expired.")
        }
        if profileRecord.isExpired {
            return .blocked("The selected provisioning profile has expired.")
        }

        do {
            let password = try KeychainStore.password(for: credential.id)
            let p12URL = AppPaths.p12URL(fileName: credential.fileName)
            let profileURL = AppPaths.profileURL(fileName: profileRecord.fileName)

            return try await Task.detached(priority: .userInitiated) {
                let credentialData = try Data(contentsOf: p12URL)
                let profileData = try Data(contentsOf: profileURL)
                let profile = try RorkSigner.decodeProvisioningProfile(profileData)

                if profile.isExpired() {
                    return SignPreflight.blocked("The selected provisioning profile has expired.")
                }
                guard profile.supportsBundleIdentifier(bundleID) else {
                    return SignPreflight.blocked(
                        "This profile authorizes “\(profile.authorizedBundleIdentifier ?? profile.applicationIdentifier ?? "an unknown App ID")”, not “\(bundleID)”."
                    )
                }

                let report = try RorkSigner.checkProfileCredential(
                    provisioningProfileData: profileData,
                    credentialData: credentialData,
                    password: password
                )
                let leaf = report.signingCredential.leafCertificate
                guard !leaf.isNotYetValid() else {
                    return SignPreflight.blocked("The selected signing certificate is not valid yet.")
                }
                guard !leaf.isExpired() else {
                    return SignPreflight.blocked("The selected signing certificate has expired.")
                }

                var warnings: [String] = []
                if !profile.usesWildcardBundleIdentifier {
                    warnings.append("Explicit App ID: if this IPA has app extensions or a Watch app, enable Remove all extensions / Remove Watch app, or use a profile that covers those identifiers.")
                }
                if let expiration = profile.expirationDate {
                    let days = Calendar.current.dateComponents([.day], from: Date(), to: expiration).day ?? 0
                    if days <= 7 {
                        warnings.append("The profile expires in \(max(days, 0)) day(s).")
                    }
                }
                let certDays = Calendar.current.dateComponents(
                    [.day],
                    from: Date(),
                    to: leaf.expirationDate
                ).day ?? 0
                if certDays <= 7 {
                    warnings.append("The certificate expires in \(max(certDays, 0)) day(s).")
                }
                if profileRecord.deviceCount == nil {
                    warnings.append("This profile does not list specific devices. It may be a distribution profile.")
                }

                return SignPreflight(
                    isReady: true,
                    message: "Ready · Team \(profile.teamIdentifier)",
                    warnings: warnings
                )
            }.value
        } catch {
            return .blocked(error.localizedDescription)
        }
    }

    // MARK: Signing

    func startSigning(
        appID: UUID,
        credentialID: UUID,
        profileID: UUID,
        options: SignOptions
    ) {
        guard signingSession?.isRunning != true,
              !autoRefreshRunning,
              refreshingAppIDs.isEmpty,
              installingAppID == nil,
              let app = apps.first(where: { $0.id == appID }) else {
            return
        }

        if signingSession != nil {
            signingSession = nil
        }

        let session = SigningSession(appID: appID, appName: app.displayName)
        signingSession = session
        Task {
            await runSigning(
                app: app,
                credentialID: credentialID,
                profileID: profileID,
                options: options,
                session: session
            )
        }
    }

    private func runSigning(
        app: LibraryApp,
        credentialID: UUID,
        profileID: UUID,
        options: SignOptions,
        session: SigningSession
    ) async {
        guard let credential = credentials.first(where: { $0.id == credentialID }),
              let profile = profiles.first(where: { $0.id == profileID }) else {
            session.fail("The selected certificate or profile is no longer available.")
            return
        }

        let ipaURL = AppPaths.importURL(fileName: app.ipaFileName)
        let outputURL = signedOutputURL(for: app, displayName: options.displayName)
        let p12URL = AppPaths.p12URL(fileName: credential.fileName)
        let profileURL = AppPaths.profileURL(fileName: profile.fileName)

        let password: String
        do {
            password = try KeychainStore.password(for: credential.id)
        } catch {
            session.fail(error.localizedDescription)
            return
        }

        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Black Bundle signing"
        ) {
            Task { @MainActor in
                session.record("Background time expired. Keep Black Bundle open while signing.")
            }
        }
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }
        }

        session.setPhase("Signing")
        let progress: @Sendable (String) -> Void = { message in
            Task { @MainActor in
                session.record(message)
            }
        }

        do {
            let outcome = try await Task.detached(priority: .userInitiated) {
                try SigningService.sign(
                    ipaURL: ipaURL,
                    outputURL: outputURL,
                    p12URL: p12URL,
                    profileURL: profileURL,
                    password: password,
                    currentDisplayName: app.displayName,
                    currentVersion: app.version,
                    options: options,
                    cacheURL: AppPaths.signingCache,
                    progress: progress
                )
            }.value

            if let index = apps.firstIndex(where: { $0.id == app.id }) {
                if let oldName = apps[index].signedFileName, oldName != outputURL.lastPathComponent {
                    try? AppPaths.fileManager.removeItem(at: AppPaths.signedURL(fileName: oldName))
                }
                apps[index].signedFileName = outcome.outputURL.lastPathComponent
                apps[index].signedAt = Date()
                apps[index].signedBundleIdentifier = BundleIdentifier.normalized(options.bundleIdentifier)
                let outputVersion = options.version.trimmingCharacters(in: .whitespacesAndNewlines)
                apps[index].signedVersion = outputVersion.isEmpty ? app.version : outputVersion
                if app.bundleIdentifier.isEmpty {
                    apps[index].bundleIdentifier = BundleIdentifier.normalized(options.bundleIdentifier)
                }
                if app.version.isEmpty, !outputVersion.isEmpty {
                    apps[index].version = outputVersion
                }
                apps[index].signedCredentialName = credential.displayName
                apps[index].signedProfileName = profile.displayName
                apps[index].signedCredentialID = credential.id
                apps[index].signedProfileID = profile.id
                apps[index].signedProfileExpiration = profile.expirationDate
                apps[index].refreshOptions = options
                apps[index].lastRefreshedAt = Date()
                apps[index].lastError = nil
                saveState()
            }
            session.complete(outcome)
            await rescheduleRefreshNotifications()

            if autoInstallAfterSigning == app.id {
                autoInstallAfterSigning = nil
                storeActionStatus = "Installing \(app.displayName)…"
                try? await Task.sleep(for: .milliseconds(300))
                install(appID: app.id)
            }
        } catch {
            if autoInstallAfterSigning == app.id {
                autoInstallAfterSigning = nil
                storeActionStatus = nil
            }
            if let index = apps.firstIndex(where: { $0.id == app.id }) {
                apps[index].lastError = error.localizedDescription
                saveState()
            }
            session.fail(error.localizedDescription)
        }
    }

    func clearSigningSession() {
        guard signingSession?.isRunning != true else { return }
        signingSession = nil
    }

    // MARK: Install

    func install(appID: UUID) {
        guard installingAppID == nil,
              signingSession?.isRunning != true,
              !autoRefreshRunning,
              refreshingAppIDs.isEmpty else {
            storeActionStatus = nil
            return
        }
        guard let app = apps.first(where: { $0.id == appID }),
              let signedURL = signedURL(for: app) else {
            storeActionStatus = nil
            presentError("No signed IPA", "Sign this app before installing it.")
            return
        }

        let usePairing = PairingInstaller.hasPairingFile
        guard usePairing || directInstallEnabled else {
            storeActionStatus = nil
            presentError(
                "Device install not set up",
                "Set up pairing install in Settings → Device install, or enable the advanced direct installer in Settings if this build has the mobile installation entitlement. You can also share the signed IPA."
            )
            return
        }

        installingAppID = app.id
        installUsesPairing = usePairing
        installUploadProgress = 0
        installDeviceProgress = 0
        installPhase = usePairing ? "Connecting to the device…" : "Requesting install…"
        UIApplication.shared.isIdleTimerDisabled = true

        Task {
            var backgroundTask = UIBackgroundTaskIdentifier.invalid
            backgroundTask = UIApplication.shared.beginBackgroundTask(
                withName: "Black Bundle install"
            ) {}

            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                if backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                }
                installingAppID = nil
            }

            do {
                if usePairing {
                    let progress: @Sendable (PairingInstallEvent) -> Void = { [weak self] event in
                        Task { @MainActor in
                            self?.handlePairingInstallEvent(event)
                        }
                    }
                    try await PairingInstaller.install(ipaURL: signedURL, progress: progress)
                    installDeviceProgress = 1
                    installPhase = "Installed"
                } else {
                    try await Task.detached(priority: .userInitiated) {
                        try InstallationService.install(ipaURL: signedURL)
                    }.value
                    installPhase = "Install requested"
                }

                if usePairing, let index = apps.firstIndex(where: { $0.id == appID }) {
                    apps[index].installedAt = Date()
                    saveState()
                }

                alert = UserAlert(
                    title: usePairing ? "Installed" : "Install requested",
                    message: usePairing
                        ? "\(app.displayName) was installed on this device."
                        : "iOS accepted the install request. The app should appear on your Home Screen shortly."
                )
                storeActionStatus = usePairing ? "Installed \(app.displayName)." : "Install requested."
            } catch {
                if usePairing,
                   directInstallEnabled,
                   let pairingError = error as? PairingInstallError,
                   pairingError.allowsDirectFallback {
                    do {
                        installPhase = "Pairing unavailable — trying direct install…"
                        try await Task.detached(priority: .userInitiated) {
                            try InstallationService.install(ipaURL: signedURL)
                        }.value
                        installPhase = "Install requested"
                        alert = UserAlert(
                            title: "Install requested",
                            message: "The built-in tunnel was not available, so Black Bundle used the direct installer. iOS accepted the request; the app should appear shortly."
                        )
                    } catch let directError {
                        installPhase = nil
                        storeActionStatus = nil
                        storeLastError = directError.localizedDescription
                        alert = UserAlert(
                            title: "Install failed",
                            message: "Pairing install failed: \(pairingError.localizedDescription)\n\nDirect install failed: \(directError.localizedDescription)\n\nSet up Device install, start the built-in tunnel, or share the signed IPA and use a companion tool."
                        )
                    }
                    return
                }

                installPhase = nil
                storeActionStatus = nil
                storeLastError = error.localizedDescription
                alert = UserAlert(
                    title: "Install failed",
                    message: "\(error.localizedDescription)\n\nIf this is a normal iOS device, set up Device install in Settings or in the app details. You can also share the signed IPA and install it with a companion tool."
                )
            }
        }
    }

    private func handlePairingInstallEvent(_ event: PairingInstallEvent) {
        switch event {
        case .phase(let phase):
            installPhase = phase
        case .upload(let value):
            installUploadProgress = value
            if value > 0 {
                installPhase = "Uploading signed IPA…"
            }
        case .install(let value):
            installDeviceProgress = value
            if value > 0 {
                installPhase = "Installing on device…"
            }
        case .completed:
            installDeviceProgress = 1
            installPhase = "Installed"
        case .failed(let message):
            installPhase = message
        }
    }

    func signedURL(for app: LibraryApp) -> URL? {
        guard let fileName = app.signedFileName else { return nil }
        let url = AppPaths.signedURL(fileName: fileName)
        guard AppPaths.fileManager.fileExists(atPath: url.path) else { return nil }
        return url
    }

    // MARK: Refresh

    var appsNeedingRefresh: [LibraryApp] {
        apps.filter { isRefreshDue($0) || isProfileExpired($0) }
    }

    var refreshableApps: [LibraryApp] {
        apps.filter { isRefreshDue($0) && (hasNewerProfile(for: $0) || appleAccount != nil) }
    }

    func newestAvailableProfile(for app: LibraryApp) -> ProvisioningProfileRecord? {
        guard let options = app.refreshOptions else { return nil }
        let bundleID = BundleIdentifier.normalized(options.bundleIdentifier)
        return profiles
            .filter { !$0.isExpired && $0.supports(bundleIdentifier: bundleID) }
            .max(by: {
                ($0.expirationDate ?? .distantPast) < ($1.expirationDate ?? .distantPast)
            })
    }

    func hasNewerProfile(for app: LibraryApp) -> Bool {
        let newestExpiration = newestAvailableProfile(for: app)?.expirationDate ?? .distantPast
        return newestExpiration > (app.signedProfileExpiration ?? .distantPast)
    }

    func isRefreshDue(_ app: LibraryApp) -> Bool {
        guard app.signedFileName != nil,
              app.refreshOptions != nil,
              let expiration = app.signedProfileExpiration else {
            return false
        }
        let now = Date()
        let windowEnd = now.addingTimeInterval(TimeInterval(max(1, refreshLeadDays) * 86_400))
        return expiration <= windowEnd
    }

    func isProfileExpired(_ app: LibraryApp) -> Bool {
        guard app.signedFileName != nil,
              let expiration = app.signedProfileExpiration else {
            return false
        }
        return expiration <= Date()
    }

    func refreshStatusText(for app: LibraryApp) -> String? {
        guard let expiration = app.signedProfileExpiration else { return nil }
        if expiration <= Date() {
            return "Profile expired \(Formatters.day(expiration))"
        }
        let days = Calendar.current.dateComponents([.day], from: Date(), to: expiration).day ?? 0
        if isRefreshDue(app) {
            if days <= 0 {
                return "Refresh due today"
            }
            return "Refresh due in \(days) day\(days == 1 ? "" : "s")"
        }
        return "Profile expires \(Formatters.day(expiration))"
    }

    func prepareRefreshFeatures() async {
        await updateRefreshNotificationAuthorization()
        await rescheduleRefreshNotifications()
        await autoRefreshIfNeeded()
    }

    func setRefreshRemindersEnabled(_ enabled: Bool) async {
        if enabled {
            var authorized = refreshNotificationsAuthorized
            if !authorized {
                authorized = await RefreshNotifications.requestAuthorization()
            }
            refreshNotificationsAuthorized = authorized
            guard authorized else {
                refreshRemindersEnabled = false
                presentError(
                    "Notifications are off",
                    "Enable notifications for Black Bundle in iOS Settings to receive refresh reminders."
                )
                return
            }
        }

        refreshRemindersEnabled = enabled
        if enabled {
            await rescheduleRefreshNotifications()
        } else {
            await RefreshNotifications.cancelAll()
        }
    }

    func setRefreshLeadDays(_ days: Int) {
        refreshLeadDays = max(1, min(days, 3))
        Task { await rescheduleRefreshNotifications() }
    }

    func setAutoRefreshEnabled(_ enabled: Bool) {
        autoRefreshEnabled = enabled
        if enabled {
            Task { await autoRefreshIfNeeded() }
        }
    }

    func updateRefreshNotificationAuthorization() async {
        refreshNotificationsAuthorized = await RefreshNotifications.isAuthorized()
    }

    func rescheduleRefreshNotifications() async {
        await RefreshNotifications.cancelAll()
        guard refreshRemindersEnabled, refreshNotificationsAuthorized else { return }

        for app in apps where app.signedFileName != nil && app.signedProfileExpiration != nil {
            await RefreshNotifications.schedule(app: app, leadDays: refreshLeadDays)
        }
    }

    func autoRefreshIfNeeded() async {
        guard autoRefreshEnabled else { return }
        await autoRefreshDueApps(force: false)
    }

    func refreshAllDue() {
        Task { await autoRefreshDueApps(force: true) }
    }

    func refreshNow(appID: UUID) {
        guard !autoRefreshRunning,
              refreshingAppIDs.isEmpty,
              signingSession?.isRunning != true,
              installingAppID == nil else {
            presentError("Busy", "Wait for the current signing or installation to finish.")
            return
        }
        refreshingAppIDs.insert(appID)
        Task {
            UIApplication.shared.isIdleTimerDisabled = true
            var backgroundTask = UIBackgroundTaskIdentifier.invalid
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Black Bundle refresh") {}
            defer {
                refreshingAppIDs.remove(appID)
                UIApplication.shared.isIdleTimerDisabled = false
                if backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                }
            }

            await performRefresh(
                appID: appID,
                install: true,
                requireNewerProfile: false
            )
        }
    }

    private func autoRefreshDueApps(force: Bool) async {
        guard !autoRefreshRunning,
              signingSession?.isRunning != true,
              installingAppID == nil,
              refreshingAppIDs.isEmpty else {
            return
        }

        let due = apps.filter { isRefreshDue($0) && (hasNewerProfile(for: $0) || appleAccount != nil) }
        let anyDue = apps.contains(where: { isRefreshDue($0) })
        guard !due.isEmpty else {
            if force || anyDue {
                autoRefreshStatus = anyDue
                    ? "Import a fresh provisioning profile before refreshing."
                    : "No apps need a refresh right now."
            }
            return
        }

        autoRefreshRunning = true
        autoRefreshStatus = "Refreshing \(due.count) app\(due.count == 1 ? "" : "s")…"
        lastAutoRefreshAt = Date()
        UserDefaults.standard.set(lastAutoRefreshAt, forKey: "blackbundle.lastAutoRefresh")
        UIApplication.shared.isIdleTimerDisabled = true

        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Black Bundle refresh") {}

        defer {
            autoRefreshRunning = false
            UIApplication.shared.isIdleTimerDisabled = false
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }
        }

        for app in due {
            await performRefresh(
                appID: app.id,
                install: true,
                requireNewerProfile: true
            )
        }

        await rescheduleRefreshNotifications()
    }

    private func performRefresh(
        appID: UUID,
        install: Bool,
        requireNewerProfile: Bool
    ) async {
        guard let app = apps.first(where: { $0.id == appID }),
              let options = app.refreshOptions,
              let credentialID = app.signedCredentialID,
              let credential = credentials.first(where: { $0.id == credentialID }) else {
            autoRefreshStatus = "This app needs to be signed again before it can be refreshed."
            return
        }

        let bundleID = BundleIdentifier.normalized(options.bundleIdentifier)
        let newest = newestAvailableProfile(for: app)
        let savedProfile = profiles.first(where: { $0.id == app.signedProfileID })
        var activeCredential = credential
        var selectedProfile: ProvisioningProfileRecord?

        if let newest,
           (newest.expirationDate ?? .distantPast) > (app.signedProfileExpiration ?? .distantPast) {
            selectedProfile = newest
        } else if appleAccount != nil {
            autoRefreshStatus = "Requesting a fresh Apple Account profile for \(app.displayName)…"
            do {
                let assets = try await ensureAppleSigningAssets(
                    bundleIdentifier: bundleID,
                    forceProfileRefresh: true
                )
                activeCredential = assets.credential
                selectedProfile = assets.profile
            } catch {
                if !requireNewerProfile {
                    selectedProfile = newest ?? savedProfile
                } else {
                    autoRefreshStatus = "Could not create a fresh Apple profile for \(app.displayName): \(error.localizedDescription)"
                    return
                }
            }
        } else {
            selectedProfile = newest ?? savedProfile
        }

        if requireNewerProfile,
           (selectedProfile?.expirationDate ?? .distantPast) <= (app.signedProfileExpiration ?? .distantPast) {
            autoRefreshStatus = appleAccount == nil
                ? "Import a fresh provisioning profile to refresh \(app.displayName)."
                : "Apple did not return a newer profile for \(app.displayName). Try again later."
            return
        }

        guard let profile = selectedProfile else {
            autoRefreshStatus = "No matching provisioning profile is available for \(app.displayName)."
            return
        }

        var activeOptions = options
        if !profile.isWildcard {
            activeOptions.removeExtensions = true
            activeOptions.removeWatchApps = true
        }

        refreshingAppIDs.insert(app.id)
        autoRefreshStatus = "Refreshing \(app.displayName)…"
        defer { refreshingAppIDs.remove(app.id) }

        let ipaURL = AppPaths.importURL(fileName: app.ipaFileName)
        let outputURL = signedOutputURL(for: app, displayName: options.displayName)
        let p12URL = AppPaths.p12URL(fileName: activeCredential.fileName)
        let profileURL = AppPaths.profileURL(fileName: profile.fileName)

        do {
            let password = try KeychainStore.password(for: activeCredential.id)
            let outcome = try await Task.detached(priority: .userInitiated) {
                try SigningService.sign(
                    ipaURL: ipaURL,
                    outputURL: outputURL,
                    p12URL: p12URL,
                    profileURL: profileURL,
                    password: password,
                    currentDisplayName: app.displayName,
                    currentVersion: app.version,
                    options: activeOptions,
                    cacheURL: AppPaths.signingCache,
                    progress: { _ in }
                )
            }.value

            if let index = apps.firstIndex(where: { $0.id == appID }) {
                if let oldName = apps[index].signedFileName, oldName != outcome.outputURL.lastPathComponent {
                    try? AppPaths.fileManager.removeItem(at: AppPaths.signedURL(fileName: oldName))
                }

                let outputVersion = activeOptions.version.trimmingCharacters(in: .whitespacesAndNewlines)
                apps[index].signedFileName = outcome.outputURL.lastPathComponent
                apps[index].signedAt = Date()
                apps[index].lastRefreshedAt = Date()
                apps[index].signedBundleIdentifier = bundleID
                apps[index].signedVersion = outputVersion.isEmpty ? app.version : outputVersion
                apps[index].signedCredentialName = activeCredential.displayName
                apps[index].signedProfileName = profile.displayName
                apps[index].signedCredentialID = activeCredential.id
                apps[index].signedProfileID = profile.id
                apps[index].signedProfileExpiration = profile.expirationDate
                apps[index].refreshOptions = activeOptions
                apps[index].lastError = nil
                if apps[index].bundleIdentifier.isEmpty {
                    apps[index].bundleIdentifier = bundleID
                }
                if apps[index].version.isEmpty, !outputVersion.isEmpty {
                    apps[index].version = outputVersion
                }
                saveState()
            }

            autoRefreshStatus = "Refreshed \(app.displayName)."
            await rescheduleRefreshNotifications()

            guard install else { return }

            if PairingInstaller.hasPairingFile {
                do {
                    try await LoopbackTunnel.shared.startAndWait()
                    try await PairingInstaller.install(ipaURL: outputURL, progress: { _ in })
                    if let index = apps.firstIndex(where: { $0.id == appID }) {
                        apps[index].installedAt = Date()
                        saveState()
                    }
                    autoRefreshStatus = "Refreshed and installed \(app.displayName)."
                } catch {
                    if let index = apps.firstIndex(where: { $0.id == appID }) {
                        apps[index].lastError = "Refreshed, but installation failed: \(error.localizedDescription)"
                        saveState()
                    }
                    autoRefreshStatus = "Refreshed \(app.displayName), but installation failed."
                }
            } else if directInstallEnabled {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try InstallationService.install(ipaURL: outputURL)
                    }.value
                    autoRefreshStatus = "Refreshed \(app.displayName); direct install requested."
                } catch {
                    autoRefreshStatus = "Refreshed \(app.displayName), but direct install failed."
                }
            } else {
                autoRefreshStatus = "Refreshed \(app.displayName). Install it manually or set up Device install."
            }
        } catch {
            if let index = apps.firstIndex(where: { $0.id == appID }) {
                apps[index].lastError = error.localizedDescription
                saveState()
            }
            autoRefreshStatus = "Could not refresh \(app.displayName): \(error.localizedDescription)"
        }
    }

    private func signedOutputURL(for app: LibraryApp, displayName: String) -> URL {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = Self.safeFileName(trimmed.isEmpty ? app.displayName : trimmed)
        let outputName = "\(baseName)-\(app.id.uuidString.prefix(8)).ipa"
        return AppPaths.signedURL(fileName: outputName)
    }

    // MARK: Storage

    func storageUsage() async -> StorageUsage {
        await Task.detached(priority: .utility) {
            StorageUsage(
                importedBytes: AppPaths.size(of: AppPaths.imports),
                signedBytes: AppPaths.size(of: AppPaths.signed),
                cacheBytes: AppPaths.size(of: AppPaths.signingCache)
            )
        }.value
    }

    func clearSigningCache() {
        guard signingSession?.isRunning != true,
              installingAppID == nil,
              !autoRefreshRunning,
              refreshingAppIDs.isEmpty else {
            presentError("Operation in progress", "Wait for signing, refreshing, or installation to finish before clearing the cache.")
            return
        }
        Task {
            try? await Task.detached(priority: .utility) {
                let fileManager = FileManager.default
                try? fileManager.removeItem(at: AppPaths.signingCache)
                try fileManager.createDirectory(
                    at: AppPaths.signingCache,
                    withIntermediateDirectories: true
                )
            }.value
        }
    }

    func clearSignedOutputs() {
        guard signingSession?.isRunning != true else {
            presentError("Signing in progress", "Wait for the current signing run to finish.")
            return
        }
        guard installingAppID == nil else {
            presentError("Installing in progress", "Wait for the current install to finish before deleting signed IPAs.")
            return
        }
        guard !autoRefreshRunning, refreshingAppIDs.isEmpty else {
            presentError("Refresh in progress", "Wait for the current refresh to finish before deleting signed IPAs.")
            return
        }

        for app in apps {
            if let signedName = app.signedFileName {
                try? AppPaths.fileManager.removeItem(at: AppPaths.signedURL(fileName: signedName))
            }
        }
        for index in apps.indices {
            apps[index].signedFileName = nil
            apps[index].signedAt = nil
            apps[index].signedBundleIdentifier = nil
            apps[index].signedVersion = nil
            apps[index].signedCredentialName = nil
            apps[index].signedProfileName = nil
            apps[index].signedCredentialID = nil
            apps[index].signedProfileID = nil
            apps[index].signedProfileExpiration = nil
            apps[index].refreshOptions = nil
            apps[index].lastRefreshedAt = nil
            apps[index].installedAt = nil
        }
        saveState()
        Task { await rescheduleRefreshNotifications() }
    }

    // MARK: Helpers

    func presentError(_ title: String, _ message: String) {
        alert = UserAlert(title: title, message: message)
    }

    private static func safeFileName(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let cleaned = value
            .components(separatedBy: allowed.inverted)
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -_"))
        let limited = String(cleaned.prefix(64))
        return limited.isEmpty ? "App" : limited
    }

    func handleOpenURL(_ url: URL) {
        if url.scheme?.lowercased() == "blackbundle" {
            return
        }
        if url.pathExtension.lowercased() == "ipa" {
            Task { await importIPA(from: url) }
        } else {
            presentError(
                "Unsupported file",
                "Open an .ipa from Files to add it to Black Bundle. Apple Account signing is in Store; manual certificates and profiles are in Settings → Manual signing files."
            )
        }
    }
}
