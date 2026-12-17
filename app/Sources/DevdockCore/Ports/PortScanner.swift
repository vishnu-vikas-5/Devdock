import Foundation

/// Collects the listening ports and the details of each owning process.
///
/// Runs three short commands per refresh: one `lsof` for listening sockets,
/// one batched `lsof -d cwd` for working directories and one batched `ps`
/// for uptimes. Working directories and project names are cached per PID,
/// because they rarely change while a process lives.
public final class PortScanner: @unchecked Sendable {
    public static let lsofPath = "/usr/sbin/lsof"
    public static let psPath = "/bin/ps"

    private let lock = NSLock()
    private var cwdCache: [Int32: String] = [:]
    private var nameCache: [String: String] = [:]
    private let nameDetector: ProjectNameDetector

    public init(nameDetector: ProjectNameDetector = ProjectNameDetector()) {
        self.nameDetector = nameDetector
    }

    public enum ScanError: Error, LocalizedError {
        case lsofFailed(String)
        public var errorDescription: String? {
            switch self {
            case .lsofFailed(let message): return "lsof failed: \(message)"
            }
        }
    }

    /// Blocking. Call from a background queue or task.
    public func scan() throws -> [PortEntry] {
        // The command from the spec, plus `+c 0` for untruncated command names.
        let result = try Shell.run(Self.lsofPath, ["+c", "0", "-iTCP", "-sTCP:LISTEN", "-n", "-P"], timeout: 8)
        // lsof exits 1 when nothing matches; that just means no listeners.
        guard result.succeeded || result.stdout.isEmpty else {
            throw ScanError.lsofFailed(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let sockets = LsofParser.parseListening(result.stdout)
        let pids = Array(Set(sockets.map(\.pid))).sorted()
        guard !pids.isEmpty else {
            lock.locked { cwdCache.removeAll() }
            return []
        }

        let cwds = workingDirectories(for: pids)
        let uptimes = elapsedTimes(for: pids)

        return sockets.map { socket in
            let cwd = cwds[socket.pid]
            return PortEntry(socket: socket,
                             workingDirectory: cwd,
                             uptime: uptimes[socket.pid],
                             detectedProjectName: cwd.flatMap(projectName(for:)))
        }
    }

    private func workingDirectories(for pids: [Int32]) -> [Int32: String] {
        let (cached, missing): ([Int32: String], [Int32]) = lock.locked {
            // Forget processes that are gone, so a reused PID is looked up again.
            cwdCache = cwdCache.filter { pids.contains($0.key) }
            return (cwdCache, pids.filter { cwdCache[$0] == nil })
        }
        guard !missing.isEmpty else { return cached }

        let list = missing.map(String.init).joined(separator: ",")
        // lsof exits non-zero if any one PID can't be read (e.g. another
        // user's process); the readable ones are still printed.
        let output = (try? Shell.run(Self.lsofPath, ["-a", "-p", list, "-d", "cwd", "-Fpn"], timeout: 8))?.stdout ?? ""
        let found = LsofParser.parseWorkingDirectories(output)
        return lock.locked {
            cwdCache.merge(found) { _, new in new }
            return cwdCache
        }
    }

    private func elapsedTimes(for pids: [Int32]) -> [Int32: TimeInterval] {
        let list = pids.map(String.init).joined(separator: ",")
        let output = (try? Shell.run(Self.psPath, ["-o", "pid=,etime=", "-p", list], timeout: 5))?.stdout ?? ""
        return LsofParser.parseElapsed(output)
    }

    private func projectName(for directory: String) -> String? {
        if let cached = lock.locked({ nameCache[directory] }) { return cached }
        let name = nameDetector.projectName(forDirectory: directory)
        if let name { lock.locked { nameCache[directory] = name } }
        return name
    }
}
