import Domain
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Supplies the read-only access token. The app's implementation reads the Keychain;
/// the token is never stored anywhere else (AGENTS.md).
public protocol AccessTokenSource: Sendable {
    /// The stored access token, or nil when none is saved.
    func accessToken() async throws -> String?
}

/// A fixed token, for the connection test before saving and for tests.
public struct FixedAccessToken: AccessTokenSource {
    private let value: String
    public init(_ value: String) { self.value = value }
    public func accessToken() async throws -> String? { value }
}

/// A bearer JWT from the token exchange and the time after which it is refreshed.
struct BearerToken: Sendable, Equatable {
    let value: String
    /// `exp` minus the refresh margin. Nil when the server sent no `exp`: then it is refreshed after a 401.
    let refreshAfter: Date?

    func isUsable(at now: Date) -> Bool {
        refreshAfter.map { now < $0 } ?? true
    }
}

/// Exchanges the access token for a bearer JWT (docs/nightscout-api-mapping.md §1) and caches it.
/// Concurrent callers share one exchange.
actor TokenProvider {
    /// Refresh this long before `exp`.
    static let refreshMargin: TimeInterval = 60

    private let policy: ReadOnlyRequestPolicy
    private let transport: PolicyEnforcingTransport
    private let source: any AccessTokenSource
    private let clock: any WallClock
    private var current: BearerToken?
    private var inFlight: Task<BearerToken, any Error>?

    init(policy: ReadOnlyRequestPolicy, transport: PolicyEnforcingTransport, source: any AccessTokenSource, clock: any WallClock) {
        self.policy = policy
        self.transport = transport
        self.source = source
        self.clock = clock
    }

    /// A usable bearer token, exchanging the access token when needed.
    func bearer() async throws -> String {
        if let current, current.isUsable(at: clock.now) { return current.value }
        if let inFlight { return try await inFlight.value.value }
        let task = Task { try await self.exchange() }
        inFlight = task
        defer { inFlight = nil }
        let token = try await task.value
        current = token
        return token.value
    }

    /// Forgets `bearer` after the server refused it, unless a newer token already replaced it.
    func invalidate(_ bearer: String) {
        if current?.value == bearer { current = nil }
    }

    func invalidateAll() {
        current = nil
    }

    private func exchange() async throws -> BearerToken {
        let stored: String?
        do { stored = try await source.accessToken() } catch { throw NightscoutError.missingAccessToken }
        guard let access = stored, !access.isEmpty else { throw NightscoutError.missingAccessToken }

        var request: URLRequest
        do { request = try policy.makeTokenExchangeRequest(accessToken: access) } catch { throw NightscoutError.wrap(error) }
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: HTTPURLResponse
        do { (data, response) = try await transport.send(request) } catch { throw NightscoutError.wrap(error) }
        if let error = NightscoutError.from(response, now: clock.now) { throw error }

        let json = try JSONValue.parse(data)
        guard let token = json["token"]?.stringValue, !token.isEmpty else { throw NightscoutError.malformedResponse }
        // `exp` is a JWT claim in epoch seconds.
        let refreshAfter = json["exp"]?.doubleValue.map {
            Date(timeIntervalSince1970: $0).addingTimeInterval(-Self.refreshMargin)
        }
        return BearerToken(value: token, refreshAfter: refreshAfter)
    }
}
