import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Store models

struct StoreAppVersion: Hashable, Sendable {
    var version: String
    var date: Date?
    var downloadURL: String
    var size: Int64?
    var minOSVersion: String?
}

struct StoreApp: Identifiable, Hashable, Sendable {
    var sourceIdentifier: String
    var sourceName: String
    var name: String
    var bundleIdentifier: String
    var developerName: String?
    var subtitle: String?
    var localizedDescription: String?
    var iconURL: String?
    var tintColor: String?
    var latest: StoreAppVersion

    var id: String { "\(sourceIdentifier)::\(bundleIdentifier)" }

    var displayDeveloper: String {
        let value = developerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? sourceName : value
    }

    var sizeText: String {
        guard let size = latest.size, size > 0 else { return "Unknown size" }
        return Formatters.bytes(size)
    }
}

struct StoreSourceDocument: Sendable {
    var name: String
    var identifier: String
    var iconURL: String?
    var apps: [StoreApp]
}

enum StoreServiceError: LocalizedError, Sendable {
    case invalidURL
    case badResponse(Int)
    case invalidDocument
    case emptySource
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "That source URL is not valid."
        case .badResponse(let status):
            return "The source returned HTTP \(status)."
        case .invalidDocument:
            return "The source is not a valid AltStore/SideStore source."
        case .emptySource:
            return "The source does not contain any installable apps."
        case .downloadFailed(let message):
            return "The IPA download failed. \(message)"
        }
    }
}

// MARK: - Store service

enum StoreService {
    static func recommendedSources() -> [StoreSourceRecord] {
        [
            StoreSourceRecord(
                url: "https://apps.sidestore.io",
                name: "SideStore Official",
                identifier: "com.SideStore.SideStore",
                iconURL: nil,
                addedAt: Date(),
                lastFetchedAt: nil,
                appCount: nil
            ),
            StoreSourceRecord(
                url: "https://community-apps.sidestore.io/sidecommunity.json",
                name: "SideStore Community",
                identifier: "com.sidestoreapps.community",
                iconURL: nil,
                addedAt: Date(),
                lastFetchedAt: nil,
                appCount: nil
            )
        ]
    }

    static func fetch(source: StoreSourceRecord) async throws -> StoreSourceDocument {
        guard let url = URL(string: source.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw StoreServiceError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("BlackBundle/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw StoreServiceError.badResponse(http.statusCode)
        }
        guard data.count < 8_000_000 else {
            throw StoreServiceError.invalidDocument
        }
        return try parse(data: data, source: source, baseURL: url)
    }

    static func download(_ app: StoreApp) async throws -> URL {
        guard let url = URL(string: app.latest.downloadURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw StoreServiceError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("BlackBundle/1.0", forHTTPHeaderField: "User-Agent")

        let (temporaryURL, response) = try await URLSession.shared.download(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw StoreServiceError.downloadFailed("HTTP \(http.statusCode).")
        }
        if response.expectedContentLength > 2_000_000_000 {
            throw StoreServiceError.downloadFailed("The IPA is larger than 2 GB.")
        }
        let fileName = "\(UUID().uuidString).ipa"
        let destination = AppPaths.temp.appendingPathComponent(fileName)
        try? AppPaths.fileManager.removeItem(at: destination)
        try AppPaths.fileManager.moveItem(at: temporaryURL, to: destination)
        return destination
    }

    // MARK: Parsing

    private static func parse(
        data: Data,
        source: StoreSourceRecord,
        baseURL: URL
    ) throws -> StoreSourceDocument {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let appsArray = root["apps"] as? [[String: Any]] else {
            throw StoreServiceError.invalidDocument
        }

        let sourceName = (root["name"] as? String) ?? source.name
        let sourceIdentifier = (root["identifier"] as? String) ?? source.identifier ?? source.url
        let sourceIcon = resolve((root["iconURL"] as? String), relativeTo: baseURL)

        var apps: [StoreApp] = []
        for dictionary in appsArray {
            guard let name = dictionary["name"] as? String,
                  let bundleIdentifier = dictionary["bundleIdentifier"] as? String,
                  let latest = latestVersion(in: dictionary, baseURL: baseURL) else {
                continue
            }
            let app = StoreApp(
                sourceIdentifier: sourceIdentifier,
                sourceName: sourceName,
                name: name,
                bundleIdentifier: bundleIdentifier,
                developerName: dictionary["developerName"] as? String,
                subtitle: dictionary["subtitle"] as? String,
                localizedDescription: dictionary["localizedDescription"] as? String
                    ?? dictionary["description"] as? String,
                iconURL: resolve(dictionary["iconURL"] as? String, relativeTo: baseURL),
                tintColor: dictionary["tintColor"] as? String,
                latest: latest
            )
            apps.append(app)
        }

        guard !apps.isEmpty else {
            throw StoreServiceError.emptySource
        }

        return StoreSourceDocument(
            name: sourceName,
            identifier: sourceIdentifier,
            iconURL: sourceIcon,
            apps: apps.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        )
    }

    private static func latestVersion(
        in dictionary: [String: Any],
        baseURL: URL
    ) -> StoreAppVersion? {
        if let versions = dictionary["versions"] as? [[String: Any]], !versions.isEmpty {
            let parsed = versions.compactMap { version -> StoreAppVersion? in
                guard let number = version["version"] as? String,
                      let download = version["downloadURL"] as? String,
                      let resolved = resolve(download, relativeTo: baseURL) else {
                    return nil
                }
                return StoreAppVersion(
                    version: number,
                    date: date(version["date"] ?? version["versionDate"]),
                    downloadURL: resolved,
                    size: integer(version["size"]),
                    minOSVersion: version["minOSVersion"] as? String
                )
            }
            if let newest = parsed.max(by: { lhs, rhs in
                switch (lhs.date, rhs.date) {
                case let (left?, right?): return left < right
                case (nil, _?): return true
                case (_?, nil): return false
                case (nil, nil): return lhs.version.compare(rhs.version, options: .numeric) == .orderedAscending
                }
            }) {
                return newest
            }
        }

        guard let download = dictionary["downloadURL"] as? String,
              let resolved = resolve(download, relativeTo: baseURL) else {
            return nil
        }
        return StoreAppVersion(
            version: (dictionary["version"] as? String) ?? "1.0",
            date: date(dictionary["versionDate"] ?? dictionary["date"]),
            downloadURL: resolved,
            size: integer(dictionary["size"]),
            minOSVersion: dictionary["minOSVersion"] as? String
        )
    }

    private static func resolve(_ value: String?, relativeTo baseURL: URL) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        if let absolute = URL(string: value), absolute.scheme != nil {
            return absolute.absoluteString
        }
        return URL(string: value, relativeTo: baseURL)?.absoluteURL.absoluteString
    }

    private static func integer(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let string = value as? String { return Int64(string) }
        return nil
    }

    private static func date(_ value: Any?) -> Date? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        return ISO8601DateFormatter().date(from: string)
    }
}
