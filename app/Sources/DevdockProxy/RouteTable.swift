import Foundation

/// The live name -> port map the proxy reads on every new connection.
/// The app updates it after each port scan.
public final class RouteTable: @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [String: Int] = [:]

    public init(routes: [String: Int] = [:]) {
        self.routes = routes
    }

    public func replace(with newRoutes: [String: Int]) {
        lock.lock(); defer { lock.unlock() }
        routes = newRoutes
    }

    public var snapshot: [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return routes
    }

    public func port(forName name: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return routes[name]
    }
}

/// Finds the target of an HTTP request from its Host header.
public enum HostRouting {
    /// Index just past the "\r\n\r\n" that ends the request head, if present.
    public static func endOfHead(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        for i in 0...(bytes.count - 4)
        where bytes[i] == 13 && bytes[i + 1] == 10 && bytes[i + 2] == 13 && bytes[i + 3] == 10 {
            return i + 4
        }
        return nil
    }

    /// The Host header's value from a request head, lowercased, without port.
    public static func host(inHead head: [UInt8]) -> String? {
        let text = String(decoding: head, as: UTF8.self)
        for line in text.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard name.caseInsensitiveCompare("host") == .orderedSame else { continue }
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces).lowercased()
            if value.hasPrefix("[") {
                // IPv6 literal such as "[::1]:80".
                if let close = value.firstIndex(of: "]") { value = String(value[...close]) }
            } else if let portColon = value.lastIndex(of: ":") {
                value = String(value[..<portColon])
            }
            if value.hasSuffix(".") { value.removeLast() } // "api.localhost."
            return value
        }
        return nil
    }

    /// "api.localhost" -> "api"; "admin.api.localhost" -> "api";
    /// "localhost" or any other host -> nil.
    public static func routeName(forHost host: String) -> String? {
        let suffix = ".localhost"
        guard host.hasSuffix(suffix) else { return nil }
        let prefix = host.dropLast(suffix.count)
        guard let label = prefix.split(separator: ".").last, !label.isEmpty else { return nil }
        return String(label)
    }
}
