import Foundation

/// Parses the output of the commands Devdock runs:
///
///     lsof +c 0 -iTCP -sTCP:LISTEN -n -P       (listening sockets)
///     lsof -a -p <pids> -d cwd -Fpn            (working directories)
///     ps -o pid=,etime= -p <pids>              (uptime)
///
/// `+c 0` asks lsof for full command names instead of the 9-character
/// default; lsof then escapes spaces in names as `\x20`.
public enum LsofParser {

    /// Parses `lsof -iTCP -sTCP:LISTEN -n -P` table output.
    /// IPv4 and IPv6 sockets of the same process and port are merged.
    public static func parseListening(_ output: String) -> [ListeningSocket] {
        var merged: [String: ListeningSocket] = [:]
        var order: [String] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("COMMAND ") { continue }
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            // COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME (LISTEN)
            guard fields.count >= 9, let pid = Int32(fields[1]) else { continue }

            // NAME is the last field, unless lsof appended the TCP state.
            var nameIndex = fields.count - 1
            if fields[nameIndex].hasPrefix("(") { nameIndex -= 1 }
            guard nameIndex > 1 else { continue }
            guard let (address, port) = splitAddress(fields[nameIndex]) else { continue }

            let command = decodeEscapes(fields[0])
            let key = "\(pid):\(port)"
            if var existing = merged[key] {
                if !existing.addresses.contains(address) { existing.addresses.append(address) }
                merged[key] = existing
            } else {
                merged[key] = ListeningSocket(command: command, pid: pid, user: fields[2],
                                              port: port, addresses: [address])
                order.append(key)
            }
        }
        return order.compactMap { merged[$0] }.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    /// Splits "127.0.0.1:3000", "*:8080" or "[::1]:5173" into address and port.
    static func splitAddress(_ name: String) -> (String, Int)? {
        // A connected socket looks like "a:1->b:2"; listening sockets never do.
        let local = name.components(separatedBy: "->").first ?? name
        guard let colon = local.lastIndex(of: ":") else { return nil }
        let address = String(local[..<colon])
        guard let port = Int(local[local.index(after: colon)...]), (1...65_535).contains(port) else { return nil }
        return (address.isEmpty ? "*" : address, port)
    }

    /// Turns lsof's `\xNN` escapes back into characters.
    static func decodeEscapes(_ s: String) -> String {
        guard s.contains("\\x") else { return s }
        var result = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "\\",
               let x = s.index(i, offsetBy: 1, limitedBy: s.endIndex), x < s.endIndex, s[x] == "x",
               let end = s.index(x, offsetBy: 3, limitedBy: s.endIndex),
               let byte = UInt8(s[s.index(after: x)..<end], radix: 16) {
                result.unicodeScalars.append(UnicodeScalar(byte))
                i = end
            } else {
                result.append(s[i])
                i = s.index(after: i)
            }
        }
        return result
    }

    /// Parses `lsof -a -p <pids> -d cwd -Fpn` into pid -> directory.
    /// Field output is one field per line: `p<pid>`, `f<fd>`, `n<name>`.
    public static func parseWorkingDirectories(_ output: String) -> [Int32: String] {
        var result: [Int32: String] = [:]
        var currentPID: Int32?
        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let tag = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())
            switch tag {
            case "p": currentPID = Int32(value)
            case "n": if let pid = currentPID, result[pid] == nil { result[pid] = value }
            default: break
            }
        }
        return result
    }

    /// Parses `ps -o pid=,etime= -p <pids>` into pid -> seconds running.
    public static func parseElapsed(_ output: String) -> [Int32: TimeInterval] {
        var result: [Int32: TimeInterval] = [:]
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let fields = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 2, let pid = Int32(fields[0]),
                  let seconds = parseEtime(String(fields[1])) else { continue }
            result[pid] = seconds
        }
        return result
    }

    /// Parses ps's elapsed time format: `[[dd-]hh:]mm:ss`.
    public static func parseEtime(_ s: String) -> TimeInterval? {
        var days = 0
        var rest = Substring(s)
        if let dash = rest.firstIndex(of: "-") {
            guard let d = Int(rest[..<dash]) else { return nil }
            days = d
            rest = rest[rest.index(after: dash)...]
        }
        let parts = rest.split(separator: ":").map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        let values = parts.compactMap { $0 }
        var seconds = 0
        switch values.count {
        case 3: seconds = values[0] * 3_600 + values[1] * 60 + values[2]
        case 2: seconds = values[0] * 60 + values[1]
        case 1: seconds = values[0]
        default: return nil
        }
        return TimeInterval(days * 86_400 + seconds)
    }
}
