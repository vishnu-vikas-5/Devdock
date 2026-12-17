import Foundation

/// A process that has a database file open.
public struct DatabaseUser: Hashable, Sendable, Identifiable {
    public let pid: Int32
    public let command: String
    public var id: Int32 { pid }

    public init(pid: Int32, command: String) {
        self.pid = pid
        self.command = command
    }
}

/// Finds which of your processes have a database open (for example a dev
/// server), so Devdock can warn before you edit it.
public enum DatabaseUsage {
    /// Runs `lsof -F pc -- <file> [<file>-wal]`.
    public static func users(of path: String) -> [DatabaseUser] {
        var files = [path]
        let wal = path + "-wal"
        if FileManager.default.fileExists(atPath: wal) { files.append(wal) }
        guard let result = try? Shell.run(PortScanner.lsofPath, ["+c", "0", "-F", "pc", "--"] + files, timeout: 5)
        else { return [] }
        // lsof exits 1 when no process has the file open.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return parse(result.stdout).filter { $0.pid != ownPID }
    }

    /// Parses lsof `-F pc` output: `p<pid>` starts a process, `c<command>` names it.
    static func parse(_ output: String) -> [DatabaseUser] {
        var users: [DatabaseUser] = []
        var seen = Set<Int32>()
        var pid: Int32?
        for line in output.split(whereSeparator: \.isNewline) {
            guard let tag = line.first else { continue }
            let rest = String(line.dropFirst())
            switch tag {
            case "p":
                pid = Int32(rest)
            case "c":
                if let current = pid, seen.insert(current).inserted {
                    users.append(DatabaseUser(pid: current, command: rest))
                }
            default:
                break
            }
        }
        return users
    }
}
