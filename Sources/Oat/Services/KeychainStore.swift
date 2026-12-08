import Foundation
import OatCore
import Security

/// Minimal Keychain wrapper for secrets like the Anthropic API key, so they're
/// never written to UserDefaults or the database.
enum KeychainStore {
    private static let service = "com.oat.Oat"

    static func set(_ value: String?, for key: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(base as CFDictionary)

        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

extension KeychainStore {
    /// Every credential Oat uses, read fresh (they can change in Settings).
    static func secrets() -> OatSecrets {
        OatSecrets { get($0.rawValue) }
    }

    static func set(_ value: String?, for key: OatSecrets.Key) {
        set(value, for: key.rawValue)
    }
}
