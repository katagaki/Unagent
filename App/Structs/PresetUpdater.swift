import CryptoKit
import Foundation

@Observable
class PresetUpdater {

    private static let cachedUpdatesKey = "CachedUserAgentUpdates"
    static let overridesKey = "BuiltInPresetOverrides"

    private struct iOSAppMapping {
        let presetNamePrefix: String
        let appStoreId: String
        let versionPattern: String  // regex to match version in UA string
        let versionPrefix: String   // prefix before version number (e.g. "CriOS/")
    }

    private static let iOSAppMappings: [iOSAppMapping] = [
        .init(presetNamePrefix: "Google Chrome", appStoreId: "535886823",
              versionPattern: #"CriOS/[0-9.]+"#, versionPrefix: "CriOS/"),
        .init(presetNamePrefix: "Microsoft Edge", appStoreId: "1288723196",
              versionPattern: #"EdgiOS/[0-9.]+"#, versionPrefix: "EdgiOS/"),
        .init(presetNamePrefix: "Google App", appStoreId: "284815942",
              versionPattern: #"GSA/[0-9.]+"#, versionPrefix: "GSA/"),
        // In-app browsers — track each app's App Store version
        .init(presetNamePrefix: "Facebook", appStoreId: "284882215",
              versionPattern: #"FBAV/[0-9.]+"#, versionPrefix: "FBAV/"),
        .init(presetNamePrefix: "Instagram", appStoreId: "389801252",
              versionPattern: #"Instagram [0-9.]+"#, versionPrefix: "Instagram "),
        .init(presetNamePrefix: "X", appStoreId: "333903271",
              versionPattern: #"Twitter for iPhone/[0-9.]+"#, versionPrefix: "Twitter for iPhone/"),
        .init(presetNamePrefix: "TikTok", appStoreId: "835599320",
              versionPattern: #"musical_ly_[0-9.]+"#, versionPrefix: "musical_ly_"),
    ]

    // berstend/chrome-versions: Chrome stable release versions per platform
    private static let chromeVersionsURL = URL(
        string: "https://cdn.jsdelivr.net/gh/berstend/chrome-versions/data/stable/all/version/latest.json"
    )!

    private struct ChromeVersionEntry: Codable {
        let version: String
    }

    private static let chromePlatformMappings: [(jsonKey: String, presetPlatform: String)] = [
        ("mac", "(macOS)"),
        ("android", "(Android)"),
    ]

    private static let edgeReleaseNotesURL = URL(
        string: "https://learn.microsoft.com/en-us/deployedge/microsoft-edge-relnote-stable-channel"
    )!
    private static let edgeMobileReleaseNotesURL = URL(
        string: "https://learn.microsoft.com/en-us/deployedge/microsoft-edge-relnote-mobile-stable-channel"
    )!

    var pendingUpdates: [PendingPresetUpdate] = []

    struct PendingPresetUpdate: Identifiable {
        let id: UUID
        let presetName: String
        let currentVersion: String
        let updatedVersion: String
        let updatedUserAgent: String
        let versionPattern: String
        let versionPrefix: String
    }

    // MARK: - Public API

    func checkForUpdatesQuietly() async {
        var allPending: [PendingPresetUpdate] = []

        let iosPending = await computeIOSPendingUpdates()
        allPending.append(contentsOf: iosPending)

        let chromePending = await computeChromePendingUpdates()
        allPending.append(contentsOf: chromePending)

        let edgePending = await computeEdgePendingUpdates()
        allPending.append(contentsOf: edgePending)

        // Deduplicate by preset (later sources take priority)
        var seen: Set<UUID> = []
        pendingUpdates = allPending.reversed().filter { seen.insert($0.id).inserted }.reversed()
    }

    func applyAllPendingUpdates() {
        apply(pendingUpdates)
    }

    func applyUpdate(_ update: PendingPresetUpdate) {
        apply([update])
    }

    private func apply(_ applied: [PendingPresetUpdate]) {
        var updates = Self.loadCachedUpdates() ?? [:]
        var overrides = Self.loadBuiltInOverrides()
        for update in applied {
            updates[update.presetName] = update.updatedUserAgent
            // Only the version changes in an edited preset, so the rest of the edit survives.
            if let userAgent = overrides[update.id.uuidString]?.userAgent {
                overrides[update.id.uuidString]?.userAgent = Self.replacingVersion(
                    in: userAgent, pattern: update.versionPattern,
                    prefix: update.versionPrefix, version: update.updatedVersion
                )
            }
        }
        BackupManager.encodeStringValue(updates, forKey: Self.cachedUpdatesKey)
        BackupManager.encodeStringValue(overrides, forKey: Self.overridesKey)
        let appliedIDs = Set(applied.map(\.id))
        pendingUpdates.removeAll { appliedIDs.contains($0.id) }
    }

    private static func replacingVersion(
        in userAgent: String, pattern: String, prefix: String, version: String
    ) -> String {
        userAgent.replacingOccurrences(of: pattern, with: "\(prefix)\(version)", options: .regularExpression)
    }

    private func pendingUpdate(
        for preset: Preset, cachedUpdates: [String: String], overrides: [String: Preset],
        pattern: String, prefix: String, version: String
    ) -> PendingPresetUpdate? {
        let baseUA = cachedUpdates[preset.name] ?? preset.userAgent
        let currentUA = overrides[preset.id.uuidString]?.userAgent ?? baseUA
        guard currentUA != Self.replacingVersion(
            in: currentUA, pattern: pattern, prefix: prefix, version: version
        ) else { return nil }

        return PendingPresetUpdate(
            id: preset.id,
            presetName: preset.name,
            currentVersion: extractMobileVersion(from: currentUA, prefix: prefix) ?? "?",
            updatedVersion: version,
            updatedUserAgent: Self.replacingVersion(
                in: baseUA, pattern: pattern, prefix: prefix, version: version
            ),
            versionPattern: pattern,
            versionPrefix: prefix
        )
    }

    // MARK: - App Store Lookup

    private struct iTunesLookupResponse: Codable {
        let results: [iTunesLookupResult]
    }

    private struct iTunesLookupResult: Codable {
        let version: String
    }

    private func fetchAppStoreVersion(appId: String) async throws -> String {
        let url = URL(string: "https://itunes.apple.com/lookup?id=\(appId)")!
        let (data, response) = try await URLSession.shared.data(from: url)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        let result = try JSONDecoder().decode(iTunesLookupResponse.self, from: data)
        guard let app = result.results.first else {
            throw URLError(.resourceUnavailable)
        }
        return app.version
    }

    private func fetchAllAppStoreVersions() async -> [String: String] {
        await withTaskGroup(of: (String, String?).self) { group in
            for mapping in Self.iOSAppMappings {
                group.addTask {
                    let version = try? await self.fetchAppStoreVersion(appId: mapping.appStoreId)
                    return (mapping.appStoreId, version)
                }
            }
            var versions: [String: String] = [:]
            for await (appId, version) in group {
                if let version { versions[appId] = version }
            }
            return versions
        }
    }

    // MARK: - Chrome Versions Lookup

    private func fetchChromeVersions() async throws -> [String: ChromeVersionEntry] {
        let (data, response) = try await URLSession.shared.data(from: Self.chromeVersionsURL)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        return try JSONDecoder().decode([String: ChromeVersionEntry].self, from: data)
    }

    // MARK: - Chrome Pending Updates

    private func computeChromePendingUpdates() async -> [PendingPresetUpdate] {
        guard let bundledPresets = Self.loadBundledPresets(),
              let chromeVersions = try? await fetchChromeVersions() else { return [] }
        let cachedUpdates = Self.loadCachedUpdates() ?? [:]
        let overrides = Self.loadBuiltInOverrides()
        var pending: [PendingPresetUpdate] = []

        for (jsonKey, presetPlatform) in Self.chromePlatformMappings {
            guard let entry = chromeVersions[jsonKey] else { continue }

            for preset in bundledPresets where
                preset.name.hasPrefix("Google Chrome") &&
                preset.name.contains(presetPlatform) {
                if let update = pendingUpdate(
                    for: preset, cachedUpdates: cachedUpdates, overrides: overrides,
                    pattern: #"Chrome/[0-9.]+"#, prefix: "Chrome/", version: entry.version
                ) {
                    pending.append(update)
                }
            }
        }

        return pending
    }

    // MARK: - Edge Version Scraping

    private func fetchEdgeVersion(from url: URL) async throws -> String {
        let (data, response) = try await URLSession.shared.data(from: url)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else {
            throw URLError(.badServerResponse)
        }

        // Match: Version 146.0.3856.59: ... (Stable)
        let pattern = #"Version\s+(\d+\.\d+\.\d+\.\d+):[^(]*\(Stable\)"#
        guard let range = html.range(of: pattern, options: .regularExpression),
              let versionRange = html[range].range(
                  of: #"\d+\.\d+\.\d+\.\d+"#, options: .regularExpression
              ) else {
            throw URLError(.resourceUnavailable)
        }

        return String(html[versionRange])
    }

    private func fetchEdgeVersions() async -> (desktop: String?, mobile: String?) {
        async let desktopVersion = try? fetchEdgeVersion(from: Self.edgeReleaseNotesURL)
        async let mobileVersion = try? fetchEdgeVersion(from: Self.edgeMobileReleaseNotesURL)
        return await (desktopVersion, mobileVersion)
    }

    // MARK: - Edge Pending Updates

    private func computeEdgePendingUpdates() async -> [PendingPresetUpdate] {
        guard let bundledPresets = Self.loadBundledPresets() else { return [] }
        let cachedUpdates = Self.loadCachedUpdates() ?? [:]
        let overrides = Self.loadBuiltInOverrides()
        let edgeVersions = await fetchEdgeVersions()
        var pending: [PendingPresetUpdate] = []

        let platforms: [(version: String?, platform: String, versionPattern: String, versionPrefix: String)] = [
            (edgeVersions.desktop, "(macOS)", #"Edg/[0-9.]+"#, "Edg/"),
            (edgeVersions.mobile, "(Android)", #"EdgA/[0-9.]+"#, "EdgA/"),
            (edgeVersions.mobile, "(iOS)", #"EdgiOS/[0-9.]+"#, "EdgiOS/"),
        ]

        for (version, platform, versionPattern, versionPrefix) in platforms {
            guard let version else { continue }

            for preset in bundledPresets where
                preset.name.hasPrefix("Microsoft Edge") &&
                !preset.name.contains("EdgeHTML") &&
                preset.name.contains(platform) {
                if let update = pendingUpdate(
                    for: preset, cachedUpdates: cachedUpdates, overrides: overrides,
                    pattern: versionPattern, prefix: versionPrefix, version: version
                ) {
                    pending.append(update)
                }
            }
        }

        return pending
    }

    // MARK: - iOS Pending Updates

    private func computeIOSPendingUpdates() async -> [PendingPresetUpdate] {
        guard let bundledPresets = Self.loadBundledPresets() else { return [] }
        let cachedUpdates = Self.loadCachedUpdates() ?? [:]
        let overrides = Self.loadBuiltInOverrides()
        let appStoreVersions = await fetchAllAppStoreVersions()
        var pending: [PendingPresetUpdate] = []

        for mapping in Self.iOSAppMappings {
            guard let version = appStoreVersions[mapping.appStoreId] else { continue }

            for preset in bundledPresets where
                preset.name.hasPrefix(mapping.presetNamePrefix) &&
                preset.name.contains("(iOS)") {
                if let update = pendingUpdate(
                    for: preset, cachedUpdates: cachedUpdates, overrides: overrides,
                    pattern: mapping.versionPattern, prefix: mapping.versionPrefix, version: version
                ) {
                    pending.append(update)
                }
            }
        }

        return pending
    }

    // MARK: - Version Extraction Helpers

    private func extractMobileVersion(from userAgent: String, prefix: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: prefix)
        let pattern = "\(escaped)(\\d+(?:\\.\\d+)*)"
        guard let range = userAgent.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        return String(userAgent[range].dropFirst(prefix.count))
    }

    // MARK: - Helpers

    static func loadBundledPresets() -> [Preset]? {
        guard let url = Bundle.main.url(forResource: "Presets", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              var presets = try? JSONDecoder().decode([Preset].self, from: data) else {
            return nil
        }
        // Presets.json has no ids, so derive stable ones that saved edits can be matched to.
        for i in presets.indices {
            presets[i].id = SHA256.hash(data: Data(presets[i].name.utf8)).withUnsafeBytes {
                UUID(uuid: $0.loadUnaligned(as: uuid_t.self))
            }
        }
        return presets
    }

    // MARK: - Cache

    static func loadCachedUpdates() -> [String: String]? {
        BackupManager.decodeStringValue([String: String].self, forKey: cachedUpdatesKey)
    }

    static func loadBuiltInOverrides() -> [String: Preset] {
        BackupManager.decodeStringValue([String: Preset].self, forKey: overridesKey) ?? [:]
    }
}
