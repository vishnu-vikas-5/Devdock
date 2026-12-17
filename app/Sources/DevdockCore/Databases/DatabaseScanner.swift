import Foundation

/// A SQLite file found on disk.
public struct DatabaseFile: Hashable, Sendable, Identifiable {
    public let path: String
    public let size: Int64
    public let modified: Date?
    /// A `-wal` file sits next to it: the database is in WAL mode and may
    /// have changes not yet copied into the main file.
    public let hasWAL: Bool

    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { (path as NSString).lastPathComponent }
    public var folder: String { (path as NSString).deletingLastPathComponent }

    public init(path: String, size: Int64, modified: Date?, hasWAL: Bool) {
        self.path = path
        self.size = size
        self.modified = modified
        self.hasWAL = hasWAL
    }
}

/// The databases found directly inside one folder.
public struct DatabaseFolder: Hashable, Sendable, Identifiable {
    public let path: String
    public let files: [DatabaseFile]
    public var id: String { path }

    public init(path: String, files: [DatabaseFile]) {
        self.path = path
        self.files = files
    }
}

public struct DatabaseScanResult: Sendable {
    public let folders: [DatabaseFolder]
    /// Folders that were searched.
    public let roots: [String]
    /// Roots where the search stopped early because they hold too many files.
    public let truncatedRoots: [String]

    public var fileCount: Int { folders.reduce(0) { $0 + $1.files.count } }
}

/// Finds SQLite databases under a set of folders.
///
/// A file counts when its extension is a usual SQLite one *and* it starts
/// with the 16-byte SQLite header, so `.db` files that are something else
/// are skipped. Dependency, build and VCS folders are not entered, symlinks
/// are not followed, app bundles are not opened, and each root is searched
/// to a fixed depth with a cap on entries, so adding a big folder can't
/// hang the scan.
public struct DatabaseScanner: Sendable {
    public static let fileExtensions: Set<String> = ["sqlite", "sqlite3", "db", "db3", "s3db", "sl3", "sqlitedb"]

    public static let skippedDirectories: Set<String> = [
        ".git", ".hg", ".svn", "node_modules", "bower_components", ".pnpm-store",
        ".build", "build", "DerivedData", "Pods", "Carthage", "vendor",
        ".venv", "venv", "env", "__pycache__", ".mypy_cache", ".pytest_cache", ".tox",
        ".next", ".nuxt", ".svelte-kit", ".turbo", ".parcel-cache", "dist", "out", "target",
        ".gradle", ".idea", ".vscode", ".cache", ".Trash", "Library",
    ]

    /// "SQLite format 3" followed by a NUL byte.
    static let header = Data("SQLite format 3\u{0}".utf8)

    public var maxDepth: Int
    public var maxEntriesPerRoot: Int

    public init(maxDepth: Int = 8, maxEntriesPerRoot: Int = 100_000) {
        self.maxDepth = maxDepth
        self.maxEntriesPerRoot = maxEntriesPerRoot
    }

    public func scan(roots: [String]) -> DatabaseScanResult {
        var seen = Set<String>()
        var files: [DatabaseFile] = []
        var truncated: [String] = []
        for root in roots {
            let (found, complete) = scan(root: root)
            if !complete { truncated.append(root) }
            for file in found where seen.insert(file.path).inserted {
                files.append(file)
            }
        }
        return DatabaseScanResult(folders: Self.group(files), roots: roots, truncatedRoots: truncated)
    }

    /// - Returns: the files found, and false when the entry cap was hit.
    private func scan(root: String) -> ([DatabaseFile], Bool) {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(at: rootURL,
                                             includingPropertiesForKeys: keys,
                                             options: [.skipsPackageDescendants],
                                             errorHandler: { _, _ in true }) else {
            return ([], true)
        }
        var found: [DatabaseFile] = []
        var entries = 0
        for case let url as URL in enumerator {
            entries += 1
            if entries > maxEntriesPerRoot { return (found, false) }

            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                if Self.skippedDirectories.contains(url.lastPathComponent) || enumerator.level >= maxDepth {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values.isRegularFile == true,
                  Self.fileExtensions.contains(url.pathExtension.lowercased()),
                  Self.hasSQLiteHeader(url) else { continue }
            let path = url.standardizedFileURL.path
            found.append(DatabaseFile(path: path,
                                      size: Int64(values.fileSize ?? 0),
                                      modified: values.contentModificationDate,
                                      hasWAL: fm.fileExists(atPath: path + "-wal")))
        }
        return (found, true)
    }

    /// True when the file starts with the SQLite 3 header.
    public static func hasSQLiteHeader(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: header.count) else { return false }
        return prefix == header
    }

    /// Groups files by their folder, folders and files sorted by name.
    public static func group(_ files: [DatabaseFile]) -> [DatabaseFolder] {
        Dictionary(grouping: files, by: \.folder)
            .map { folder, files in
                DatabaseFolder(path: folder, files: files.sorted {
                    $0.name.localizedStandardCompare($1.name) == .orderedAscending
                })
            }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// The folders to search: ones the user added, plus project folders
    /// Devdock already knows (Vault projects, working directories of
    /// listening servers). Known project folders are used only when they're
    /// inside the home folder and aren't the home folder itself, so a
    /// server running from `/` or `~` doesn't trigger a scan of everything.
    public static func searchRoots(userFolders: [String], projectFolders: [String],
                                   home: String = NSHomeDirectory()) -> [String] {
        let homePath = URL(fileURLWithPath: home).standardizedFileURL.path
        var seen = Set<String>()
        var roots: [String] = []
        func add(_ raw: String) {
            let path = URL(fileURLWithPath: raw).standardizedFileURL.path
            guard path != "/", seen.insert(path).inserted else { return }
            roots.append(path)
        }
        userFolders.forEach(add)
        for folder in projectFolders {
            let path = URL(fileURLWithPath: folder).standardizedFileURL.path
            guard path.hasPrefix(homePath + "/") else { continue }
            add(path)
        }
        return roots
    }
}
