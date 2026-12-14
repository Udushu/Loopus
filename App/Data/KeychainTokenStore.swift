import Foundation
import NightscoutClient
import Security

/// The Nightscout read-only access token, stored only in the Keychain (AGENTS.md).
/// This device only, available after first unlock (so foreground refresh works after a restart),
/// never synced to iCloud Keychain, never in UserDefaults, files or logs.
struct KeychainTokenStore: AccessTokenSource {
    static let service = "Loopus.Nightscout"
    static let account = "readOnlyAccessToken"

    enum KeychainError: Error, CustomStringConvertible {
        case status(OSStatus)
        var description: String {
            switch self {
            case .status(let s): "The Keychain refused the operation (\(s))."
            }
        }
    }

    func accessToken() async throws -> String? {
        try Self.read()
    }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func save(_ token: String) throws {
        delete()
        var query = baseQuery
        query[kSecValueData as String] = Data(token.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    static func read() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError.status(status) }
        return String(data: data, encoding: .utf8)
    }

    static var hasToken: Bool {
        (try? read()).flatMap { $0 } != nil
    }

    static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
