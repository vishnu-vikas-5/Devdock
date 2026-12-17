import Foundation

/// Git checks for a project's env file, and the pre-commit hook installer.
public struct GitSafetyReport: Equatable, Sendable {
    public enum Issue: Equatable, Hashable, Sendable {
        /// The env file is committed: its values are in git history.
        case envFileTracked
        /// The env file is staged and would be in the next commit.
        case envFileStaged
        /// The env file is not covered by .gitignore.
        case envFileNotIgnored
    }

    /// False when the folder is not inside a git work tree (nothing to check).
    public let isGitRepository: Bool
    public let issues: [Issue]
    public let hookInstalled: Bool

    public init(isGitRepository: Bool, issues: [Issue], hookInstalled: Bool) {
        self.isGitRepository = isGitRepository
        self.issues = issues
        self.hookInstalled = hookInstalled
    }

    public var hasWarnings: Bool { !issues.isEmpty }

    public static let notARepository = GitSafetyReport(isGitRepository: false, issues: [], hookInstalled: false)
}

extension GitSafetyReport.Issue {
    public var message: String {
        switch self {
        case .envFileTracked:
            return "The env file is committed to git. Remove it with `git rm --cached` and rotate its secrets."
        case .envFileStaged:
            return "The env file is staged for the next commit."
        case .envFileNotIgnored:
            return "The env file is not in .gitignore."
        }
    }
}

public enum GitSafety {
    public static let gitPath = "/usr/bin/git"
    public static let hookMarker = "devdock-pre-commit"
    static let chainedHookName = "pre-commit.devdock-chained"

    /// Checks the env file `envFileName` inside `projectPath`. Blocking.
    public static func check(projectPath: String, envFileName: String = ".env") -> GitSafetyReport {
        let dir = URL(fileURLWithPath: projectPath, isDirectory: true)
        guard let root = repositoryRoot(containing: dir) else { return .notARepository }
        let relative = relativePath(of: dir.appendingPathComponent(envFileName), to: root)

        var issues: [GitSafetyReport.Issue] = []

        if let tracked = try? git(["ls-files", "--error-unmatch", "--", relative], in: root), tracked.succeeded {
            issues.append(.envFileTracked)
        }
        if let staged = try? git(["diff", "--cached", "--name-only", "--", relative], in: root),
           staged.stdout.split(whereSeparator: \.isNewline).contains(where: { String($0) == relative }) {
            issues.append(.envFileStaged)
        }
        // --no-index: judge .gitignore patterns even if the file is tracked.
        // Exit 0 = ignored, 1 = not ignored, 128 = error.
        if let ignored = try? git(["check-ignore", "-q", "--no-index", "--", relative], in: root),
           ignored.status == 1 {
            issues.append(.envFileNotIgnored)
        }

        return GitSafetyReport(isGitRepository: true, issues: issues,
                               hookInstalled: isHookInstalled(repositoryRoot: root))
    }

    /// Appends the env file's name to the repository's .gitignore.
    public static func addToGitignore(projectPath: String, envFileName: String = ".env") throws {
        let dir = URL(fileURLWithPath: projectPath, isDirectory: true)
        guard let root = repositoryRoot(containing: dir) else { throw InstallError.notARepository }
        let relative = relativePath(of: dir.appendingPathComponent(envFileName), to: root)
        let gitignore = root.appendingPathComponent(".gitignore")
        var text = (try? String(contentsOf: gitignore, encoding: .utf8)) ?? ""
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
        text += "# Added by Devdock: keep secrets out of git\n/\(relative)\n"
        try Data(text.utf8).write(to: gitignore, options: .atomic)
    }

    // MARK: Hook

    /// The hook script shipped with Devdock.
    public static func hookScript() throws -> String {
        guard let url = Bundle.module.url(forResource: "devdock-pre-commit", withExtension: "sh") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Where git looks for hooks: `core.hooksPath` if set (e.g. Husky),
    /// otherwise the repository's hooks folder.
    public static func hooksDirectory(repositoryRoot root: URL) -> URL? {
        if let configured = try? git(["config", "--get", "core.hooksPath"], in: root), configured.succeeded {
            let value = configured.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                let expanded = (value as NSString).expandingTildeInPath
                return expanded.hasPrefix("/")
                    ? URL(fileURLWithPath: expanded, isDirectory: true)
                    : root.appendingPathComponent(expanded, isDirectory: true)
            }
        }
        guard let path = try? git(["rev-parse", "--git-path", "hooks"], in: root), path.succeeded else { return nil }
        let value = path.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.hasPrefix("/")
            ? URL(fileURLWithPath: value, isDirectory: true)
            : root.appendingPathComponent(value, isDirectory: true)
    }

    public static func isHookInstalled(repositoryRoot root: URL) -> Bool {
        guard let dir = hooksDirectory(repositoryRoot: root),
              let text = try? String(contentsOf: dir.appendingPathComponent("pre-commit"), encoding: .utf8) else {
            return false
        }
        return text.contains(hookMarker)
    }

    public enum InstallResult: Equatable, Sendable {
        case installed
        case updated
        /// An existing hook was kept and is now run before Devdock's checks.
        case installedAndChainedExisting
    }

    public enum InstallError: Error, LocalizedError {
        case notARepository
        case chainSlotTaken

        public var errorDescription: String? {
            switch self {
            case .notARepository:
                return "This folder isn't in a git repository."
            case .chainSlotTaken:
                return "There's already a pre-commit hook and a saved older hook. Merge them by hand first."
            }
        }
    }

    /// Installs (or updates) Devdock's pre-commit hook for the repository
    /// containing `projectPath`. An unrelated existing hook is never deleted:
    /// it is renamed and run first by Devdock's hook.
    @discardableResult
    public static func installHook(projectPath: String) throws -> InstallResult {
        let dir = URL(fileURLWithPath: projectPath, isDirectory: true)
        guard let root = repositoryRoot(containing: dir),
              let hooks = hooksDirectory(repositoryRoot: root) else {
            throw InstallError.notARepository
        }

        let fm = FileManager.default
        try fm.createDirectory(at: hooks, withIntermediateDirectories: true)
        let hook = hooks.appendingPathComponent("pre-commit")
        var result = InstallResult.installed

        if let existing = try? String(contentsOf: hook, encoding: .utf8) {
            if existing.contains(hookMarker) {
                result = .updated
            } else {
                let chained = hooks.appendingPathComponent(chainedHookName)
                guard !fm.fileExists(atPath: chained.path) else { throw InstallError.chainSlotTaken }
                try fm.moveItem(at: hook, to: chained)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: chained.path)
                result = .installedAndChainedExisting
            }
        }

        try Data(try hookScript().utf8).write(to: hook, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        return result
    }

    // MARK: Helpers

    static func repositoryRoot(containing dir: URL) -> URL? {
        guard let top = try? git(["rev-parse", "--show-toplevel"], in: dir), top.succeeded else { return nil }
        let path = top.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }

    static func git(_ args: [String], in directory: URL) throws -> Shell.Result {
        try Shell.run(gitPath, ["-C", directory.path] + args, timeout: 10)
    }

    static func relativePath(of file: URL, to root: URL) -> String {
        // Resolve the folder, which exists, rather than the file, which may
        // not: macOS only resolves symlinks (like /var -> /private/var) for
        // paths that exist.
        let folder = file.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let filePath = folder.appendingPathComponent(file.lastPathComponent).path
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        if filePath.hasPrefix(rootPath + "/") {
            return String(filePath.dropFirst(rootPath.count + 1))
        }
        return file.lastPathComponent
    }
}
