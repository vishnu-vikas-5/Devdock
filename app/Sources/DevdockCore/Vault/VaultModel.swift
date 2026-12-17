import Foundation

/// One encrypted variable in a profile.
public struct VaultEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: String { key }
    public var key: String
    public var sealed: SealedValue

    public init(key: String, sealed: SealedValue) {
        self.key = key
        self.sealed = sealed
    }
}

/// A named set of variables, such as dev, staging or prod.
public struct VaultProfile: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var entries: [VaultEntry]

    public init(name: String, entries: [VaultEntry] = []) {
        self.name = name
        self.entries = entries
    }

    public var keys: [String] { entries.map(\.key) }
}

/// A project folder linked to the vault.
public struct VaultProject: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// Absolute path of the project folder.
    public var path: String
    /// The file profiles are written to, relative to `path`.
    public var envFileName: String
    public var profiles: [VaultProfile]
    /// The profile most recently written to the env file.
    public var activeProfileName: String?

    public static let defaultProfileNames = ["dev", "staging", "prod"]

    public init(id: UUID = UUID(), name: String, path: String, envFileName: String = ".env",
                profiles: [VaultProfile] = VaultProject.defaultProfileNames.map { VaultProfile(name: $0) },
                activeProfileName: String? = nil) {
        self.id = id
        self.name = name
        self.path = path
        self.envFileName = envFileName
        self.profiles = profiles
        self.activeProfileName = activeProfileName
    }

    public var envFileURL: URL {
        URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(envFileName)
    }

    public func profile(named name: String) -> VaultProfile? {
        profiles.first { $0.name == name }
    }
}

/// The whole vault file. Keys and project paths are plain text; every value
/// is a `SealedValue`.
public struct VaultDocument: Codable, Equatable, Sendable {
    public var version: Int
    public var projects: [VaultProject]

    public static let currentVersion = 1

    public init(version: Int = VaultDocument.currentVersion, projects: [VaultProject] = []) {
        self.version = version
        self.projects = projects
    }
}
