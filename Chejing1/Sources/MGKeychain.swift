import Foundation
import CryptoKit
import Security
import UIKit

// Credentials stay in the Keychain. Status snapshots and logs contain no tokens or VIN.
final class MGKeychain {
    private let service = "app.chejing.native.mgsession.v1"
    private let name = "current"
    private func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: name]
    }
    func save(_ session: MGSession) throws {
        let data = try JSONEncoder().encode(session)
        let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let s = SecItemUpdate(query() as CFDictionary, attrs as CFDictionary)
        if s == errSecItemNotFound {
            var item = query(); for (k, v) in attrs { item[k] = v }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw MGError.storage }
        } else if s != errSecSuccess { throw MGError.storage }
        guard try load() == session else { throw MGError.storage }
    }
    func load() throws -> MGSession? {
        var q = query(); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let value = try? JSONDecoder().decode(MGSession.self, from: data) else { throw MGError.storage }
        return value
    }
    func delete() throws {
        let s = SecItemDelete(query() as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw MGError.storage }
    }
}

