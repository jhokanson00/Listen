import Foundation
import Security

/// The Anthropic API key for Use Claude for Prompts, kept only in the login keychain as a
/// generic password. It is never written to UserDefaults, the test log or the system log,
/// never shown again once saved, and read only when a request needs it.
enum Keychain {
    private static func query(_ extra: [CFString: Any] = [:]) -> CFDictionary {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.jacobhokanson.Listen.anthropic",
            kSecAttrAccount: "api-key",
        ]
        query.merge(extra) { _, new in new }
        return query as CFDictionary
    }

    /// Whether a key is saved. Reads only the item's attributes, never the key.
    static var hasKey: Bool {
        SecItemCopyMatching(query([kSecReturnAttributes: true]), nil) == errSecSuccess
    }

    static func read() -> String? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]), &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the key, replacing any saved before.
    @discardableResult
    static func save(_ key: String) -> OSStatus {
        let data = Data(key.utf8)
        let status = SecItemUpdate(query(), [kSecValueData: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        return SecItemAdd(query([kSecValueData: data, kSecAttrLabel: "Listen: Anthropic API key"]), nil)
    }

    @discardableResult
    static func remove() -> OSStatus {
        let status = SecItemDelete(query())
        return status == errSecItemNotFound ? errSecSuccess : status
    }

    /// macOS's own words for a keychain error.
    static func message(for status: OSStatus) -> String {
        SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
    }
}
