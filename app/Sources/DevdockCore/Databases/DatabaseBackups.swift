import Foundation
import CryptoKit

/// Backup copies made before Devdock writes to a database, in
/// ~/Library/Application Support/Devdock/Backups/.
///
/// File names are `<name>-<path hash>-<timestamp>.sqlite`, so copies of two
/// `dev.db` files in different projects never mix, and only the newest
/// `keep` copies of each database are kept.
public struct DatabaseBackups: Sendable {
    public let directory: URL
    public let keep: Int

    public init(paths: AppPaths = AppPaths(), keep: Int = 5) {
        self.directory = paths.backupsDirectory
        self.keep = keep
    }

    /// Copies `database` to a new backup file and prunes older copies.
    /// - Returns: the backup's URL.
    @discardableResult
    public func makeBackup(of database: SQLiteDatabase, now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let destination = directory.appendingPathComponent(
            prefix(for: database.url) + formatter.string(from: now) + ".sqlite")
        try database.backup(to: destination)
        prune(for: database.url)
        return destination
    }

    /// Backups of the database at `url`, newest first.
    public func backups(for url: URL) -> [URL] {
        let prefix = prefix(for: url)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names
            .filter { $0.hasPrefix(prefix) && $0.hasSuffix(".sqlite") }
            .sorted(by: >) // the timestamp sorts as text
            .map { directory.appendingPathComponent($0) }
    }

    private func prune(for url: URL) {
        for old in backups(for: url).dropFirst(keep) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    func prefix(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        let digest = SHA256.hash(data: Data(path.utf8))
        let hash = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        let stem = url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
        return "\(stem)-\(hash)-"
    }
}
