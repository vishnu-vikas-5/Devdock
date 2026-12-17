import Foundation

/// One process listening on one TCP port, as reported by lsof.
public struct ListeningSocket: Hashable, Sendable, Identifiable {
    public var id: String { "\(pid):\(port)" }

    public let command: String
    public let pid: Int32
    public let user: String
    public let port: Int
    /// Addresses the port is bound to, e.g. ["*", "127.0.0.1", "[::1]"].
    public var addresses: [String]

    public init(command: String, pid: Int32, user: String, port: Int, addresses: [String]) {
        self.command = command
        self.pid = pid
        self.user = user
        self.port = port
        self.addresses = addresses
    }

    /// True when the port is reachable only from this Mac.
    public var isLoopbackOnly: Bool {
        !addresses.isEmpty && addresses.allSatisfy { $0 == "127.0.0.1" || $0 == "[::1]" || $0 == "localhost" }
    }
}

/// A row in the Ports tab: the socket plus what we learnt about its process.
public struct PortEntry: Hashable, Sendable, Identifiable {
    public var id: String { socket.id }

    public let socket: ListeningSocket
    /// The process's current working directory, when lsof can read it.
    public var workingDirectory: String?
    /// Seconds since the process started.
    public var uptime: TimeInterval?
    /// Project name detected from the working directory.
    public var detectedProjectName: String?

    public init(socket: ListeningSocket, workingDirectory: String? = nil,
                uptime: TimeInterval? = nil, detectedProjectName: String? = nil) {
        self.socket = socket
        self.workingDirectory = workingDirectory
        self.uptime = uptime
        self.detectedProjectName = detectedProjectName
    }

    public var port: Int { socket.port }
    public var pid: Int32 { socket.pid }
    public var processName: String { socket.command }

    public var localURL: URL { URL(string: "http://localhost:\(socket.port)")! }
}

public enum UptimeFormatter {
    /// "45s", "12m", "3h 05m", "2d 4h".
    public static func string(from seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        let days = s / 86_400, hours = (s % 86_400) / 3_600, minutes = (s % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return String(format: "%dh %02dm", hours, minutes) }
        if minutes > 0 { return "\(minutes)m" }
        return "\(s)s"
    }
}
