import Foundation

/// A plaintext secret held in memory.
///
/// Every textual representation (`description`, `debugDescription`,
/// string interpolation, `dump`, `print`, `Mirror`) is redacted, so a secret
/// cannot end up in a log line, a crash report or a test failure message by
/// accident. Read the real value only through `reveal()`, and only at the
/// point where it is shown to the user or written to the project's `.env`.
public struct SecretValue: Equatable, Hashable, Sendable {
    private let storage: String

    public init(_ value: String) {
        self.storage = value
    }

    /// The plaintext. Never pass the result to a logger.
    public func reveal() -> String { storage }

    public var isEmpty: Bool { storage.isEmpty }

    /// A fixed-length mask, so the UI does not leak the value's length.
    public static let mask = "••••••••"
}

extension SecretValue: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "<redacted>" }
    public var debugDescription: String { "SecretValue(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

extension SecretValue: Codable {
    // Deliberately NOT Codable by default: plaintext secrets must never be
    // serialised. The vault encrypts values into `SealedValue` instead.
    // This conformance exists only to give a clear error if someone tries.
    public init(from decoder: Decoder) throws {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
            debugDescription: "SecretValue cannot be decoded; use SealedValue"))
    }

    public func encode(to encoder: Encoder) throws {
        throw EncodingError.invalidValue("<redacted>", .init(codingPath: encoder.codingPath,
            debugDescription: "SecretValue cannot be encoded; use SealedValue"))
    }
}
