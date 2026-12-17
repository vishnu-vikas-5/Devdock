import Foundation

/// Reads and writes dotenv files.
///
/// Supported syntax:
///
///     # comment
///     KEY=value
///     export KEY=value
///     KEY="double quoted, with \n escapes and
///     multiple lines"
///     KEY='single quoted, taken literally'
///     KEY=value # trailing comment (unquoted values only)
///
/// Values are returned as `SecretValue`s so they stay redacted in logs.
public enum EnvFile {
    public struct Entry: Equatable, Sendable {
        public let key: String
        public let value: SecretValue
        public init(key: String, value: SecretValue) {
            self.key = key
            self.value = value
        }
    }

    public struct ParseIssue: Equatable, Sendable {
        public let line: Int
        public let reason: String
    }

    public struct ParseResult: Sendable {
        /// In file order. If a key repeats, the last value wins (as in most loaders).
        public let entries: [Entry]
        /// Lines that were skipped. Reasons never include values.
        public let issues: [ParseIssue]
    }

    public static func parse(_ text: String) -> ParseResult {
        var entries: [Entry] = []
        var positions: [String: Int] = [:]
        var issues: [ParseIssue] = []

        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let lineNumber = index + 1
            var line = Substring(lines[index])
            index += 1

            line = line.drop(while: { $0 == " " || $0 == "\t" })
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") || line.hasPrefix("export\t") {
                line = line.dropFirst(7).drop(while: { $0 == " " || $0 == "\t" })
            }

            guard let eq = line.firstIndex(of: "=") else {
                issues.append(ParseIssue(line: lineNumber, reason: "No '=' on this line"))
                continue
            }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            guard isValidKey(key) else {
                issues.append(ParseIssue(line: lineNumber, reason: "Invalid variable name"))
                continue
            }

            var rest = line[line.index(after: eq)...].drop(while: { $0 == " " || $0 == "\t" })
            let value: String

            if rest.hasPrefix("\"") || rest.hasPrefix("'") {
                let quote = rest.first!
                rest = rest.dropFirst()
                // Collect until the closing quote, possibly across lines.
                var buffer = String(rest)
                var closing = closingQuoteIndex(in: buffer, quote: quote)
                while closing == nil, index < lines.count {
                    buffer += "\n" + lines[index]
                    index += 1
                    closing = closingQuoteIndex(in: buffer, quote: quote)
                }
                guard let close = closing else {
                    issues.append(ParseIssue(line: lineNumber, reason: "Missing closing quote"))
                    continue
                }
                let raw = String(buffer[..<close])
                value = quote == "\"" ? unescapeDoubleQuoted(raw) : raw
            } else {
                // Unquoted: a " #" starts a comment.
                var raw = String(rest)
                if let hash = raw.range(of: " #") ?? raw.range(of: "\t#") {
                    raw = String(raw[..<hash.lowerBound])
                }
                value = raw.trimmingCharacters(in: .whitespaces)
            }

            let entry = Entry(key: key, value: SecretValue(value))
            if let existing = positions[key] {
                entries[existing] = entry
            } else {
                positions[key] = entries.count
                entries.append(entry)
            }
        }
        return ParseResult(entries: entries, issues: issues)
    }

    public static func isValidKey(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first else { return false }
        func isLetter(_ s: Unicode.Scalar) -> Bool {
            switch s {
            case "a"..."z", "A"..."Z", "_": return true
            default: return false
            }
        }
        func isDigitOrDot(_ s: Unicode.Scalar) -> Bool {
            switch s {
            case "0"..."9", ".", "-": return true
            default: return false
            }
        }
        return isLetter(first) && key.unicodeScalars.dropFirst().allSatisfy { isLetter($0) || isDigitOrDot($0) }
    }

    private static func closingQuoteIndex(in s: String, quote: Character) -> String.Index? {
        var escaped = false
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if quote == "\"" && c == "\\" && !escaped {
                escaped = true
            } else {
                if c == quote && !escaped { return i }
                escaped = false
            }
            i = s.index(after: i)
        }
        return nil
    }

    private static func unescapeDoubleQuoted(_ s: String) -> String {
        var out = ""
        var escaped = false
        for c in s {
            if escaped {
                switch c {
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                case "$": out.append("$")
                default: out.append("\\"); out.append(c)
                }
                escaped = false
            } else if c == "\\" {
                escaped = true
            } else {
                out.append(c)
            }
        }
        if escaped { out.append("\\") }
        return out
    }

    /// Writes entries back to dotenv text. Values that need it are double
    /// quoted and escaped, so `parse(serialize(x))` returns the same values.
    public static func serialize(_ entries: [Entry], header: String? = nil) -> String {
        var lines: [String] = []
        if let header {
            lines.append(contentsOf: header.split(separator: "\n", omittingEmptySubsequences: false).map { "# \($0)" })
        }
        for entry in entries {
            lines.append("\(entry.key)=\(quoteIfNeeded(entry.value.reveal()))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func quoteIfNeeded(_ value: String) -> String {
        let needsQuotes = value.isEmpty
            || value.contains(where: { " \t\n\r\"'#\\$`".contains($0) })
            || value != value.trimmingCharacters(in: .whitespaces)
        guard needsQuotes else { return value }
        if value.isEmpty { return "\"\"" }
        var out = "\""
        for c in value {
            switch c {
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "$": out += "\\$"
            default: out.append(c)
            }
        }
        return out + "\""
    }
}
