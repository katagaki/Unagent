import Foundation

struct BackupData: Codable {

    var version: Int = 1
    var timestamp: Date

    var globalUserAgent: String
    var globalViewport: String
    var globalEmulation: String?
    var siteSettings: [SiteSetting]
    var customPresets: [Preset]
    var hiddenPresetNames: [String]
    var builtInPresetOverrides: [String: Preset]
    var cachedUserAgentUpdates: [String: String]
    var autoRefreshEnabled: Bool

    var customIcons: [String: Data]
}

struct BackupFile: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let timestamp: Date
}
