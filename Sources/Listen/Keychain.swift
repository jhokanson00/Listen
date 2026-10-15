import Foundation
import ListenKit
import Security

/// The Anthropic API key for Use Claude for Prompts, kept only in the login keychain as a
/// generic password. It is never written to UserDefaults, the test log or the system log,
/// and never shown again once saved. While Use Claude for Prompts is on, `cache` holds it
/// in memory, so dictations never have to ask the keychain.
enum Keychain {
    /// The key for dictations. Read once, off the main thread, when Use Claude for Prompts
    /// is turned on or Listen starts with it on; replaced on Save, forgotten on Remove or
    /// when it's turned off.
    @MainActor static let cache = ClaudeKeyCache(read: { Keychain.read() })

    private static func query(_ extra: [CFString: Any] = [:]) -> CFDictionary {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.jacobhokanson.Listen.anthropic",
            kSecAttrAccount: "api-key",
        ]
        query.merge(extra) { _, new in new }
        return query as CFDictionary
    }

    /// Whether a key is saved. Reads only the item's attributes, never the key, so macOS
    /// never asks for permission and it's quick enough for building the menu.
    static var hasKey: Bool {
        SecItemCopyMatching(query([kSecReturnAttributes: true]), nil) == errSecSuccess
    }

    /// Reads the key. This can block until you answer a macOS keychain prompt, so it must
    /// never run on the main thread: use `cache`, or a detached task.
    static func read() -> Result<String, ClaudeKeyCache.Problem> {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]), &result)
        guard status != errSecItemNotFound else { return .failure(.missing) }
        guard status == errSecSuccess, let data = result as? Data else {
            return .failure(.unreadable(status == errSecSuccess ? "the keychain returned no data" : message(for: status)))
        }
        guard let key = String(data: data, encoding: .utf8) else { return .failure(.unreadable("the saved key isn't text")) }
        return .success(key)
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
