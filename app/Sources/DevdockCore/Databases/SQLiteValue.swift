import Foundation

/// One value read from or written to a SQLite database.
///
/// Database contents can hold anything, secrets included, so this type
/// never prints its payload: `description`, `debugDescription` and the
/// mirror show only the storage class. Use `displayText` or `editableText`
/// to put a value on screen.
public enum SQLiteValue: Hashable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    /// SQLite's name for the storage class.
    public var typeName: String {
        switch self {
        case .null: return "NULL"
        case .integer: return "INTEGER"
        case .real: return "REAL"
        case .text: return "TEXT"
        case .blob: return "BLOB"
        }
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// Text for a grid cell: one line, cut at `limit` characters. Blobs
    /// show their size, never their bytes.
    public func displayText(limit: Int = 200) -> String {
        switch self {
        case .null:
            return "NULL"
        case .integer(let value):
            return String(value)
        case .real(let value):
            return Self.format(value)
        case .text(let value):
            let oneLine = value.replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
            return oneLine.count > limit ? String(oneLine.prefix(limit)) + "…" : oneLine
        case .blob(let data):
            return "BLOB · \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))"
        }
    }

    /// The full value as text for the editor, or nil for a blob (blobs
    /// can be set to NULL but their bytes aren't edited as text).
    public var editableText: String? {
        switch self {
        case .null: return ""
        case .integer(let value): return String(value)
        case .real(let value): return Self.format(value)
        case .text(let value): return value
        case .blob: return nil
        }
    }

    private static func format(_ value: Double) -> String {
        // Swift prints the shortest text that reads back as the same Double.
        "\(value)"
    }
}

extension SQLiteValue: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "<\(typeName)>" }
    public var debugDescription: String { "SQLiteValue(<\(typeName)>)" }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .enum) }
}
