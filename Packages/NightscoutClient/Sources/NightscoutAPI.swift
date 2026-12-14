import Domain
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A v3 SEARCH query (docs/nightscout-api-mapping.md §3). Only read operators; no regex.
public struct SearchQuery: Sendable, Hashable {
    public enum Sort: Sendable, Hashable {
        case ascending(String)
        case descending(String)
    }

    public enum Operator: String, Sendable, Hashable {
        case eq, ne, gt, gte, lt, lte
    }

    public struct Filter: Sendable, Hashable {
        public let field: String
        public let op: Operator
        public let value: String

        public init(_ field: String, _ op: Operator, _ value: String) {
            self.field = field
            self.op = op
            self.value = value
        }

        /// A date filter in epoch milliseconds, which v3 accepts for `date`, `created_at`, `srvModified`.
        public static func date(_ field: String, _ op: Operator, _ date: Date) -> Filter {
            Filter(field, op, String(Int64((date.timeIntervalSince1970 * 1000).rounded())))
        }
    }

    public var limit: Int?
    public var skip: Int?
    public var sort: Sort?
    public var filters: [Filter]
    public var fields: [String]?

    public init(limit: Int? = nil, skip: Int? = nil, sort: Sort? = nil, filters: [Filter] = [], fields: [String]? = nil) {
        self.limit = limit
        self.skip = skip
        self.sort = sort
        self.filters = filters
        self.fields = fields
    }

    /// Records of `collection` with event time in `[start, end)`, oldest first.
    public static func window(_ collection: NightscoutCollection, from start: Date, to end: Date, limit: Int, skip: Int = 0) -> SearchQuery {
        SearchQuery(
            limit: limit,
            skip: skip > 0 ? skip : nil,
            sort: .ascending(collection.dateField),
            filters: [.date(collection.dateField, .gte, start), .date(collection.dateField, .lt, end)]
        )
    }

    public var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        for f in filters { items.append(URLQueryItem(name: "\(f.field)$\(f.op.rawValue)", value: f.value)) }
        switch sort {
        case .ascending(let field): items.append(URLQueryItem(name: "sort", value: field))
        case .descending(let field): items.append(URLQueryItem(name: "sort$desc", value: field))
        case nil: break
        }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(limit))) }
        if let skip { items.append(URLQueryItem(name: "skip", value: String(skip))) }
        if let fields, !fields.isEmpty { items.append(URLQueryItem(name: "fields", value: fields.joined(separator: ","))) }
        return items
    }
}

/// Anything that can serve v3 SEARCH pages: `NightscoutAPI`, or a fake server in tests.
public protocol NightscoutReading: Sendable {
    func search(_ collection: NightscoutCollection, _ query: SearchQuery) async throws -> [NightscoutRecord]
}

extension NightscoutAPI: NightscoutReading {}

/// Read-only Nightscout API v3 client. Every request goes through `PolicyEnforcingTransport`;
/// authenticated requests carry the bearer from the token exchange, with one retry after a 401.
/// All thrown errors are `NightscoutError`.
public struct NightscoutAPI: Sendable {
    public let policy: ReadOnlyRequestPolicy
    private let transport: PolicyEnforcingTransport
    private let tokens: TokenProvider
    private let clock: any WallClock

    /// `transport` is the raw transport (`URLSessionTransport` in the app, a mock in tests).
    /// The client wraps it in `PolicyEnforcingTransport` itself, so it cannot be bypassed.
    public init(
        baseURL: URL,
        accessToken: any AccessTokenSource,
        transport: any HTTPTransport,
        clock: any WallClock = SystemWallClock()
    ) throws {
        let policy: ReadOnlyRequestPolicy
        do {
            policy = try ReadOnlyRequestPolicy(baseURL: baseURL)
        } catch {
            throw NightscoutError.wrap(error)
        }
        let enforcing = PolicyEnforcingTransport(policy: policy, inner: transport)
        self.policy = policy
        self.transport = enforcing
        self.clock = clock
        self.tokens = TokenProvider(policy: policy, transport: enforcing, source: accessToken, clock: clock)
    }

    /// Public version information; no authentication.
    public func version() async throws -> ServerStatus {
        do {
            let json = try await get(.v3Version, query: [], authorized: false)
            return ServerStatus(result: try Self.resultObject(json))
        } catch {
            throw NightscoutError.wrap(error)
        }
    }

    /// Version and the token's permissions per collection.
    public func status() async throws -> ServerStatus {
        do {
            let json = try await get(.v3Status, query: [], authorized: true)
            return ServerStatus(result: try Self.resultObject(json))
        } catch {
            throw NightscoutError.wrap(error)
        }
    }

    public func lastModified() async throws -> LastModified {
        do {
            let json = try await get(.lastModified, query: [], authorized: true)
            return LastModified(result: try Self.resultObject(json))
        } catch {
            throw NightscoutError.wrap(error)
        }
    }

    /// One page of records. Records that are not JSON objects are still returned (and later flagged).
    public func search(_ collection: NightscoutCollection, _ query: SearchQuery) async throws -> [NightscoutRecord] {
        do {
            let json = try await get(collection.endpoint, query: query.queryItems, authorized: true)
            return try Self.resultArray(json).map { NightscoutRecord(collection: collection, json: $0) }
        } catch {
            throw NightscoutError.wrap(error)
        }
    }

    /// Drops the cached bearer, e.g. after the access token changed.
    public func resetAuthentication() async {
        await tokens.invalidateAll()
    }

    // MARK: Internals

    private func get(_ endpoint: AllowlistedEndpoint, query: [URLQueryItem], authorized: Bool) async throws -> JSONValue {
        var retriedAfter401 = false
        while true {
            var request = policy.makeRequest(endpoint, query: query)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            var bearer: String?
            if authorized {
                let token = try await tokens.bearer()
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                bearer = token
            }
            let data: Data
            let response: HTTPURLResponse
            do { (data, response) = try await transport.send(request) } catch { throw NightscoutError.wrap(error) }

            if response.statusCode == 401, let bearer, !retriedAfter401 {
                // Retry a failed authentication at most once (spec §4).
                retriedAfter401 = true
                await tokens.invalidate(bearer)
                continue
            }
            if let error = NightscoutError.from(response, now: clock.now) { throw error }
            return try JSONValue.parse(data)
        }
    }

    /// `{ status, result: [...] }`, or a bare array from servers that omit the envelope.
    static func resultArray(_ json: JSONValue) throws -> [JSONValue] {
        if let array = json["result"]?.arrayValue { return array }
        if let array = json.arrayValue { return array }
        throw NightscoutError.malformedResponse
    }

    static func resultObject(_ json: JSONValue) throws -> JSONValue {
        if let result = json["result"], result.objectValue != nil { return result }
        throw NightscoutError.malformedResponse
    }
}
