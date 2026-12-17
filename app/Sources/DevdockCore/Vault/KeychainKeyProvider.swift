import Foundation
import CryptoKit
import Security

/// Keeps the vault key in the login Keychain as a generic password that is
/// readable only while the Mac is unlocked and never syncs to iCloud.
/// The key is created on first use.
public final class KeychainKeyProvider: VaultKeyProvider, @unchecked Sendable {
    public static let service = "dev.devdock.vault"
    public static let account = "vault-key-v1"

    private let lock = NSLock()
    private var cached: SymmetricKey?

    public init() {}

    public func vaultKey() throws -> SymmetricKey {
        try lock.locked {
            if let cached { return cached }
            if let existing = try readKey() {
                cached = existing
                return existing
            }
            let key = SymmetricKey(size: .bits256)
            try storeKey(key)
            cached = key
            return key
        }
    }

    private func baseQuery(useDataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
        ]
        // The data protection keychain needs a signed app with a team ID.
        // Unsigned development builds fall back to the file-based keychain.
        if useDataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    private func readKey() throws -> SymmetricKey? {
        for useDataProtection in [true, false] {
            var query = baseQuery(useDataProtection: useDataProtection)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            switch status {
            case errSecSuccess:
                guard let data = item as? Data, data.count == 32 else {
                    throw VaultCryptoError.keyUnavailable(status)
                }
                return SymmetricKey(data: data)
            case errSecItemNotFound, errSecMissingEntitlement:
                continue
            default:
                throw VaultCryptoError.keyUnavailable(status)
            }
        }
        return nil
    }

    private func storeKey(_ key: SymmetricKey) throws {
        let keyData = key.withUnsafeBytes { Data($0) }
        var lastStatus: OSStatus = errSecSuccess
        for useDataProtection in [true, false] {
            var query = baseQuery(useDataProtection: useDataProtection)
            query[kSecValueData as String] = keyData
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            query[kSecAttrSynchronizable as String] = false
            query[kSecAttrLabel as String] = "Devdock vault key"
            lastStatus = SecItemAdd(query as CFDictionary, nil)
            if lastStatus == errSecSuccess { return }
            if lastStatus != errSecMissingEntitlement { break }
        }
        throw VaultCryptoError.keyUnavailable(lastStatus)
    }
}
