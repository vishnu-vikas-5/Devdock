import Foundation
import CryptoKit

/// A value encrypted with AES-256-GCM. Stored as base64 of
/// nonce (12 bytes) || ciphertext || tag (16 bytes).
public struct SealedValue: Codable, Equatable, Hashable, Sendable {
    public let combined: String

    public init(combined: String) {
        self.combined = combined
    }
}

/// Supplies the vault's 256-bit key. The app uses `KeychainKeyProvider`;
/// tests use an in-memory key.
public protocol VaultKeyProvider: Sendable {
    func vaultKey() throws -> SymmetricKey
}

public struct InMemoryKeyProvider: VaultKeyProvider {
    private let key: SymmetricKey
    public init(key: SymmetricKey = SymmetricKey(size: .bits256)) { self.key = key }
    public func vaultKey() throws -> SymmetricKey { key }
}

public enum VaultCryptoError: Error, LocalizedError {
    case corruptValue
    case keyUnavailable(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .corruptValue:
            return "A vault value could not be decrypted. The vault key may have changed."
        case .keyUnavailable(let status):
            return "The vault key could not be read from the Keychain (status \(status))."
        }
    }
}

public struct VaultCrypto: Sendable {
    private let keyProvider: VaultKeyProvider

    public init(keyProvider: VaultKeyProvider) {
        self.keyProvider = keyProvider
    }

    public func seal(_ value: SecretValue) throws -> SealedValue {
        let key = try keyProvider.vaultKey()
        let box = try AES.GCM.seal(Data(value.reveal().utf8), using: key)
        guard let combined = box.combined else { throw VaultCryptoError.corruptValue }
        return SealedValue(combined: combined.base64EncodedString())
    }

    public func open(_ sealed: SealedValue) throws -> SecretValue {
        let key = try keyProvider.vaultKey()
        guard let data = Data(base64Encoded: sealed.combined),
              let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: key) else {
            throw VaultCryptoError.corruptValue
        }
        return SecretValue(String(decoding: plain, as: UTF8.self))
    }
}
