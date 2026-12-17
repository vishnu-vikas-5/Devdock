import Foundation

/// Reads and writes the encrypted vault and applies profiles to projects.
///
/// Rules this type follows:
/// - Plaintext values exist only in memory, as `SecretValue`, and on disk
///   only in the project's own env file (when a profile is applied) or a file
///   the user exports to.
/// - Errors and log messages name keys and files, never values.
public final class VaultStore: @unchecked Sendable {
    public static let managedHeaderMarker = "Managed by Devdock"

    private let paths: AppPaths
    private let crypto: VaultCrypto
    private let lock = NSLock()
    private var document: VaultDocument

    public enum VaultError: Error, LocalizedError, Equatable {
        case projectNotFound
        case profileNotFound(String)
        case profileExists(String)
        case invalidKey(String)
        case unreadableFile(String)

        public var errorDescription: String? {
            switch self {
            case .projectNotFound: return "That project is no longer in the vault."
            case .profileNotFound(let name): return "There is no profile named \(name)."
            case .profileExists(let name): return "A profile named \(name) already exists."
            case .invalidKey(let key): return "\(key) is not a valid variable name."
            case .unreadableFile(let path): return "Couldn't read \(path)."
            }
        }
    }

    public init(paths: AppPaths = AppPaths(), keyProvider: VaultKeyProvider) {
        self.paths = paths
        self.crypto = VaultCrypto(keyProvider: keyProvider)
        if let data = try? Data(contentsOf: paths.vaultFile),
           let decoded = try? JSONDecoder().decode(VaultDocument.self, from: data) {
            document = decoded
        } else {
            document = VaultDocument()
        }
    }

    // MARK: Reading

    public var projects: [VaultProject] { lock.locked { document.projects } }

    public func project(id: UUID) -> VaultProject? {
        lock.locked { document.projects.first { $0.id == id } }
    }

    /// Decrypts one profile. Call only when values are needed (writing the
    /// env file, revealing after authentication, comparing for a diff).
    public func values(projectID: UUID, profile: String) throws -> [String: SecretValue] {
        let entries = try lock.locked { () throws -> [VaultEntry] in
            guard let project = document.projects.first(where: { $0.id == projectID }) else {
                throw VaultError.projectNotFound
            }
            guard let p = project.profile(named: profile) else { throw VaultError.profileNotFound(profile) }
            return p.entries
        }
        var result: [String: SecretValue] = [:]
        for entry in entries { result[entry.key] = try crypto.open(entry.sealed) }
        return result
    }

    public func value(projectID: UUID, profile: String, key: String) throws -> SecretValue? {
        try values(projectID: projectID, profile: profile)[key]
    }

    public func diff(projectID: UUID, left: String, right: String) throws -> EnvDiff {
        EnvDiff(left: try values(projectID: projectID, profile: left),
                right: try values(projectID: projectID, profile: right))
    }

    // MARK: Projects and profiles

    @discardableResult
    public func addProject(path: String, name: String? = nil) throws -> VaultProject {
        let standardized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
        if let existing = projects.first(where: { $0.path == standardized }) { return existing }
        let detected = name ?? ProjectNameDetector(maxParentLevels: 0).projectName(forDirectory: standardized)
            ?? URL(fileURLWithPath: standardized).lastPathComponent
        let project = VaultProject(name: detected, path: standardized)
        try mutate { $0.projects.append(project) }
        return project
    }

    public func removeProject(id: UUID) throws {
        try mutate { $0.projects.removeAll { $0.id == id } }
    }

    public func addProfile(projectID: UUID, name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try mutateProject(projectID) { project in
            guard !trimmed.isEmpty else { throw VaultError.profileNotFound(name) }
            guard project.profile(named: trimmed) == nil else { throw VaultError.profileExists(trimmed) }
            project.profiles.append(VaultProfile(name: trimmed))
        }
    }

    public func removeProfile(projectID: UUID, name: String) throws {
        try mutateProject(projectID) { project in
            project.profiles.removeAll { $0.name == name }
            if project.activeProfileName == name { project.activeProfileName = nil }
        }
    }

    // MARK: Values

    public func setValue(_ value: SecretValue, forKey key: String, projectID: UUID, profile: String) throws {
        guard EnvFile.isValidKey(key) else { throw VaultError.invalidKey(key) }
        let sealed = try crypto.seal(value)
        try mutateProfile(projectID, profile) { p in
            if let i = p.entries.firstIndex(where: { $0.key == key }) {
                p.entries[i].sealed = sealed
            } else {
                p.entries.append(VaultEntry(key: key, sealed: sealed))
            }
        }
    }

    public func removeKey(_ key: String, projectID: UUID, profile: String) throws {
        try mutateProfile(projectID, profile) { p in p.entries.removeAll { $0.key == key } }
    }

    // MARK: Import / export / apply

    /// Imports a dotenv file into a profile, replacing values of keys that
    /// already exist and keeping the others.
    /// - Returns: how many variables were imported, and parse issues by line.
    @discardableResult
    public func importEnvFile(at url: URL, projectID: UUID, profile: String) throws -> (count: Int, issues: [EnvFile.ParseIssue]) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw VaultError.unreadableFile(url.path)
        }
        let parsed = EnvFile.parse(text)
        let sealed = try parsed.entries.map { VaultEntry(key: $0.key, sealed: try crypto.seal($0.value)) }
        try mutateProfile(projectID, profile) { p in
            for entry in sealed {
                if let i = p.entries.firstIndex(where: { $0.key == entry.key }) {
                    p.entries[i] = entry
                } else {
                    p.entries.append(entry)
                }
            }
        }
        return (sealed.count, parsed.issues)
    }

    /// The dotenv text for a profile, ready to write.
    public func renderEnv(projectID: UUID, profile: String, managedHeader: Bool) throws -> String {
        guard let project = project(id: projectID),
              let p = project.profile(named: profile) else { throw VaultError.projectNotFound }
        let values = try self.values(projectID: projectID, profile: profile)
        let entries = p.entries.compactMap { e in values[e.key].map { EnvFile.Entry(key: e.key, value: $0) } }
        let header = managedHeader
            ? "\(Self.managedHeaderMarker) (profile: \(profile)). Edits here are overwritten when you switch profiles."
            : nil
        return EnvFile.serialize(entries, header: header)
    }

    /// Writes a profile to the project's env file (owner-only permissions)
    /// and marks it active.
    public func applyProfile(projectID: UUID, profile: String) throws {
        guard let project = project(id: projectID) else { throw VaultError.projectNotFound }
        let text = try renderEnv(projectID: projectID, profile: profile, managedHeader: true)
        try Data(text.utf8).writeOwnerOnly(to: project.envFileURL)
        try mutateProject(projectID) { $0.activeProfileName = profile }
    }

    /// Writes a profile to any file the user chose.
    public func exportProfile(projectID: UUID, profile: String, to url: URL) throws {
        let text = try renderEnv(projectID: projectID, profile: profile, managedHeader: false)
        try Data(text.utf8).writeOwnerOnly(to: url)
    }

    /// True when the project's env file exists and wasn't written by Devdock,
    /// so applying a profile would replace hand-written content.
    public func envFileHasUnmanagedContent(projectID: UUID) -> Bool {
        guard let project = project(id: projectID),
              let text = try? String(contentsOf: project.envFileURL, encoding: .utf8) else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !text.prefix(200).contains(Self.managedHeaderMarker)
    }

    // MARK: Persistence

    private func mutate(_ change: (inout VaultDocument) throws -> Void) throws {
        try lock.locked {
            var copy = document
            try change(&copy)
            try persist(copy)
            document = copy
        }
    }

    private func mutateProject(_ id: UUID, _ change: (inout VaultProject) throws -> Void) throws {
        try mutate { doc in
            guard let i = doc.projects.firstIndex(where: { $0.id == id }) else { throw VaultError.projectNotFound }
            try change(&doc.projects[i])
        }
    }

    private func mutateProfile(_ id: UUID, _ profile: String, _ change: (inout VaultProfile) throws -> Void) throws {
        try mutateProject(id) { project in
            guard let i = project.profiles.firstIndex(where: { $0.name == profile }) else {
                throw VaultError.profileNotFound(profile)
            }
            try change(&project.profiles[i])
        }
    }

    private func persist(_ doc: VaultDocument) throws {
        try paths.ensureDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(doc).writeOwnerOnly(to: paths.vaultFile)
    }
}
