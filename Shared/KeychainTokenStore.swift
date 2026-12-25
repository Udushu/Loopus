import Foundation
import NightscoutClient
import Security

/// The Nightscout read-only access token, stored only in the Keychain (AGENTS.md).
/// This device only, available after first unlock (so foreground refresh works after a restart),
/// never synced to iCloud Keychain, never in UserDefaults, files or logs.
/// It is in the Keychain group shared with the Home Screen widget (ADR 0019), which reads it to fetch glucose.
struct KeychainTokenStore: AccessTokenSource {
    static let account = "readOnlyAccessToken"

    typealias KeychainError = SharedKeychain.KeychainError

    func accessToken() async throws -> String? {
        try Self.read()
    }

    static func save(_ token: String) throws {
        try SharedKeychain.save(Data(token.utf8), account: account)
    }

    static func read() throws -> String? {
        try SharedKeychain.read(account).flatMap { String(data: $0, encoding: .utf8) }
    }

    static var hasToken: Bool {
        (try? read()).flatMap { $0 } != nil
    }

    static func delete() {
        SharedKeychain.delete(account)
    }

    /// A token saved by an earlier build is in the app's own group; the widget cannot read it there.
    static func shareWithWidget() {
        SharedKeychain.moveToSharedGroup(account)
    }
}
