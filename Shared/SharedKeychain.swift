import Foundation
import Security

/// Keychain items that the app and the Home Screen widget both read (ADR 0019).
/// The group is `<team>.loopus.shared`, named in both targets' entitlements and in `LoopusKeychainGroup`
/// of their Info.plist. Every item is this device only, available after first unlock and never synced.
///
/// Unsigned simulator builds have no entitlements, so the group is refused there (errSecMissingEntitlement).
/// Items then go to the app's own group, and the widget sees nothing, as if no site were connected.
enum SharedKeychain {
    static let service = "Loopus.Nightscout"

    enum KeychainError: Error, CustomStringConvertible {
        case status(OSStatus)
        var description: String {
            switch self {
            case .status(let s): "The Keychain refused the operation (\(s))."
            }
        }
    }

    /// `<team>.loopus.shared`, or nil when the build setting was not expanded (no team).
    static let group: String? = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "LoopusKeychainGroup") as? String,
              !value.isEmpty, !value.hasPrefix("."), !value.contains("$(") else { return nil }
        return value
    }()

    private static func query(_ account: String, group: String?) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    /// Replaces the item in every group this process can reach, then adds it to the shared group.
    static func save(_ data: Data, account: String) throws {
        delete(account)
        do {
            try add(data, account: account, group: group)
        } catch KeychainError.status(let status) where status == errSecMissingEntitlement && group != nil {
            try add(data, account: account, group: nil)
        }
    }

    private static func add(_ data: Data, account: String, group: String?) throws {
        var q = query(account, group: group)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        q[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    /// The item from the shared group, or else from any group this process can reach.
    static func read(_ account: String) throws -> Data? {
        if let group, let data = try? read(account, group: group) { return data }
        return try read(account, group: nil)
    }

    private static func read(_ account: String, group: String?) throws -> Data? {
        var q = query(account, group: group)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError.status(status) }
        return data
    }

    /// Deletes the item from every group this process can reach.
    static func delete(_ account: String) {
        SecItemDelete(query(account, group: nil) as CFDictionary)
    }

    /// Moves an item saved before the shared group existed (the app's own group) into the shared group,
    /// so the widget can read it. Does nothing when it is already there, or when the group is refused.
    static func moveToSharedGroup(_ account: String) {
        guard let group, (try? read(account, group: group)) == nil,
              let data = try? read(account, group: nil) else { return }
        guard (try? add(data, account: account, group: group)) != nil else { return }
        // Only now delete the old copies: an item is unique per group, so both exist for a moment.
        var q = query(account, group: nil)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var items: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &items) == errSecSuccess,
              let list = items as? [[String: Any]] else { return }
        for attributes in list {
            guard let other = attributes[kSecAttrAccessGroup as String] as? String, other != group else { continue }
            SecItemDelete(query(account, group: other) as CFDictionary)
        }
    }
}
