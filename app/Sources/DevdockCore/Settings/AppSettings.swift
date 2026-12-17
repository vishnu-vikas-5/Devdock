import Foundation

/// Non-secret preferences, saved as plain JSON in
/// ~/Library/Application Support/Devdock/settings.json.
/// Nothing in here is secret: secrets live in the encrypted vault.
public struct AppSettings: Codable, Equatable, Sendable {
    public var launchAtLogin: Bool
    /// Seconds between port scans.
    public var refreshInterval: TimeInterval
    public var proxyEnabled: Bool
    /// The port the *.localhost proxy listens on. 80 gives clean URLs
    /// (http://api.localhost); any port above 1023 also works
    /// (http://api.localhost:8080).
    public var proxyPort: Int
    public var portNames: [PortName]
    /// Extra folders the Databases tab searches for SQLite files, besides
    /// Vault projects and the folders of running servers.
    public var databaseFolders: [String]

    public static let `default` = AppSettings(launchAtLogin: false,
                                              refreshInterval: 2,
                                              proxyEnabled: true,
                                              proxyPort: 80,
                                              portNames: [],
                                              databaseFolders: [])

    public static let refreshIntervalRange: ClosedRange<TimeInterval> = 1...30

    public init(launchAtLogin: Bool, refreshInterval: TimeInterval, proxyEnabled: Bool,
                proxyPort: Int, portNames: [PortName], databaseFolders: [String] = []) {
        self.launchAtLogin = launchAtLogin
        self.refreshInterval = refreshInterval
        self.proxyEnabled = proxyEnabled
        self.proxyPort = proxyPort
        self.portNames = portNames
        self.databaseFolders = databaseFolders
    }

    // Tolerate files written by older versions with missing keys.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings.default
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        refreshInterval = try c.decodeIfPresent(TimeInterval.self, forKey: .refreshInterval) ?? d.refreshInterval
        proxyEnabled = try c.decodeIfPresent(Bool.self, forKey: .proxyEnabled) ?? d.proxyEnabled
        proxyPort = try c.decodeIfPresent(Int.self, forKey: .proxyPort) ?? d.proxyPort
        portNames = try c.decodeIfPresent([PortName].self, forKey: .portNames) ?? d.portNames
        databaseFolders = try c.decodeIfPresent([String].self, forKey: .databaseFolders) ?? d.databaseFolders
        refreshInterval = min(max(refreshInterval, Self.refreshIntervalRange.lowerBound),
                              Self.refreshIntervalRange.upperBound)
        if !(1...65_535).contains(proxyPort) { proxyPort = d.proxyPort }
    }

    /// The URL for a named server, given the proxy port.
    public func url(forName name: String) -> URL? {
        let suffix = proxyPort == 80 ? "" : ":\(proxyPort)"
        return URL(string: "http://\(name).localhost\(suffix)")
    }
}

/// Loads and saves `AppSettings`.
public final class SettingsStore: @unchecked Sendable {
    private let paths: AppPaths
    private let lock = NSLock()

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func load() -> AppSettings {
        lock.locked {
            guard let data = try? Data(contentsOf: paths.settingsFile),
                  let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
                return .default
            }
            return settings
        }
    }

    public func save(_ settings: AppSettings) throws {
        try lock.locked {
            try paths.ensureDirectory()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try data.writeOwnerOnly(to: paths.settingsFile)
        }
    }
}
