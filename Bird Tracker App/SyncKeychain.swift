import Foundation
import Security

enum SyncKeychain {
    private static func query(_ account: String) -> [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.danielduhon.birdtracker.sync",
        kSecAttrAccount as String: account
    ] }

    static func token(account: String) throws -> String? {
        var attributes = query(account)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = value as? Data,
              let token = String(data: bytes, encoding: .utf8) else {
            throw JournalError.keychain(status)
        }
        return token
    }

    static func save(_ token: String, account: String) throws {
        let data = Data(token.utf8)
        let updated = SecItemUpdate(query(account) as CFDictionary,
                                    [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw JournalError.keychain(updated) }
        var attributes = query(account)
        attributes[kSecValueData as String] = data
        #if os(iOS)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        let added = SecItemAdd(attributes as CFDictionary, nil)
        guard added == errSecSuccess else { throw JournalError.keychain(added) }
    }
}
