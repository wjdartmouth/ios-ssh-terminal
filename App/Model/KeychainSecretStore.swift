import BerthCore
import Foundation
import Security

/// App-private Keychain store. Secrets never go into files or UserDefaults.
final class KeychainSecretStore: SecretStoring, @unchecked Sendable {
    private let service = "dev.berth.terminal.secrets"

    func set(_ data: Data, for account: SecretAccount) throws {
        try remove(account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainStoreError(status: status)
        }
    }

    func data(for account: SecretAccount) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainStoreError(status: status)
        }
        return item as? Data
    }

    func remove(_ account: SecretAccount) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError(status: status)
        }
    }
}

struct KeychainStoreError: Error, LocalizedError, CustomStringConvertible {
    var status: OSStatus
    var description: String { "The Keychain returned status \(status)." }
    var errorDescription: String? { description }
}
