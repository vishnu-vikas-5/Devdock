import Foundation

/// Where Devdock keeps its files:
///
///     ~/Library/Application Support/Devdock/
///         settings.json   non-secret preferences and port names (plain JSON)
///         vault.json      vault projects; every value is AES-GCM encrypted
///         Backups/        copies of databases made before the Databases tab edits them
///
/// The vault's encryption key is not here: it lives in the macOS Keychain.
public struct AppPaths: Sendable {
    public let directory: URL

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                                in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory())
                    .appendingPathComponent("Library/Application Support")
            self.directory = base.appendingPathComponent("Devdock", isDirectory: true)
        }
    }

    public var settingsFile: URL { directory.appendingPathComponent("settings.json") }
    public var vaultFile: URL { directory.appendingPathComponent("vault.json") }
    public var backupsDirectory: URL { directory.appendingPathComponent("Backups", isDirectory: true) }

    /// Creates the directory with owner-only permissions (0700).
    public func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
}

extension Data {
    /// Writes atomically and restricts the file to its owner (0600).
    func writeOwnerOnly(to url: URL) throws {
        try write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
