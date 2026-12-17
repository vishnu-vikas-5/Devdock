import Foundation

/// A friendly name for a local server, reachable at `http://<name>.localhost`.
///
/// The name is tied to the project folder the server runs from, not to the
/// port number, so the URL keeps working when the dev server comes back on a
/// different port. `lastKnownPort` is the fallback when no process from that
/// folder is listening, or when the server's folder couldn't be read.
public struct PortName: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name }

    public var name: String
    public var projectPath: String?
    public var lastKnownPort: Int

    public init(name: String, projectPath: String?, lastKnownPort: Int) {
        self.name = name
        self.projectPath = projectPath
        self.lastKnownPort = lastKnownPort
    }

    /// Lowercase letters, digits and hyphens, as allowed in a DNS label.
    /// Returns nil when nothing usable is left.
    public static func sanitize(_ raw: String) -> String? {
        let lowered = raw.lowercased()
        var out = ""
        var lastWasHyphen = false
        for scalar in lowered.unicodeScalars {
            let isAllowed: Bool
            switch scalar {
            case "a"..."z", "0"..."9": isAllowed = true
            default: isAllowed = false
            }
            if isAllowed {
                out.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen, !out.isEmpty {
                out.append("-")
                lastWasHyphen = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        if out.count > 63 { out = String(out.prefix(63)) }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? nil : out
    }
}

/// Works out which port each name points at right now.
public enum RouteResolver {
    /// - Returns: name -> port for every name that can be resolved.
    public static func resolve(names: [PortName], entries: [PortEntry]) -> [String: Int] {
        var routes: [String: Int] = [:]
        for portName in names {
            if let path = portName.projectPath,
               let port = bestPort(forProject: path, entries: entries, preferring: portName.lastKnownPort) {
                routes[portName.name] = port
            } else {
                routes[portName.name] = portName.lastKnownPort
            }
        }
        return routes
    }

    /// The port of a process running from `path` (or a subfolder of it).
    /// When the project has several listeners (e.g. a dev server and its
    /// HMR socket), the previously used port wins, then the lowest port.
    static func bestPort(forProject path: String, entries: [PortEntry], preferring preferred: Int) -> Int? {
        let normalized = path.hasSuffix("/") ? String(path.dropLast()) : path
        let ports = entries.compactMap { entry -> Int? in
            guard let cwd = entry.workingDirectory else { return nil }
            return (cwd == normalized || cwd.hasPrefix(normalized + "/")) ? entry.port : nil
        }
        if ports.contains(preferred) { return preferred }
        return ports.min()
    }

    /// The name assigned to an entry, if any: matched by project folder first,
    /// then by port for names without a folder.
    public static func name(for entry: PortEntry, in names: [PortName]) -> PortName? {
        if let cwd = entry.workingDirectory,
           let match = names.first(where: { $0.projectPath == cwd }) {
            return match
        }
        return names.first(where: { $0.projectPath == nil && $0.lastKnownPort == entry.port })
    }
}
