import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The fixed-path Nightscout endpoints the app may call (spec §4). All are GET.
/// The token exchange has a variable path segment, so it is matched separately
/// (see `ReadOnlyRequestPolicy.tokenExchangePrefix`).
public enum AllowlistedEndpoint: String, CaseIterable, Sendable {
    case entries = "/api/v3/entries"
    case treatments = "/api/v3/treatments"
    case deviceStatus = "/api/v3/devicestatus"
    case profile = "/api/v3/profile"
    case status = "/api/v1/status"
    /// Public version information (no authentication).
    case v3Version = "/api/v3/version"
    /// Version and the token's permissions per collection.
    case v3Status = "/api/v3/status"
    /// Last modification time per collection.
    case lastModified = "/api/v3/lastModified"
}

public enum ReadOnlyPolicyError: Error, Equatable, Sendable, CustomStringConvertible {
    case notHTTPS
    case missingHost
    case methodNotAllowed(String)
    case bodyNotAllowed
    case originNotAllowed
    case pathNotAllowlisted
    case invalidAccessToken

    /// Never contains a URL, a path or a credential.
    public var description: String {
        switch self {
        case .notHTTPS: "Only HTTPS is allowed."
        case .missingHost: "The site address has no host."
        case .methodNotAllowed(let m): "HTTP method \(Redaction.methodName(m)) is not allowed; Loopus only reads."
        case .bodyNotAllowed: "Requests with a body are not allowed."
        case .originNotAllowed: "The request goes to another site."
        case .pathNotAllowlisted: "The request path is not on the read-only allowlist."
        case .invalidAccessToken: "The access token has characters that are not allowed."
        }
    }
}

/// Builds and checks requests so that only allowlisted GET requests to the configured
/// site origin can be sent. A legitimate base URL path (e.g. https://host/ns) is preserved.
public struct ReadOnlyRequestPolicy: Sendable {
    /// Path of the read-only token exchange, `GET /api/v2/authorization/request/{accessToken}`.
    /// The final segment is the access token: never log a URL built from it without `Redaction`.
    public static let tokenExchangePrefix = "/api/v2/authorization/request/"

    /// Characters allowed in the access-token path segment (RFC 3986 unreserved).
    static let tokenCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    public let baseURL: URL
    private let scheme: String
    private let host: String
    private let port: Int?
    private let basePath: String

    public init(baseURL: URL) throws(ReadOnlyPolicyError) {
        guard let comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw .missingHost
        }
        guard comps.scheme?.lowercased() == "https" else { throw .notHTTPS }
        guard let host = comps.host, !host.isEmpty else { throw .missingHost }
        self.baseURL = baseURL
        self.scheme = "https"
        self.host = host.lowercased()
        self.port = comps.port
        var path = comps.path
        while path.hasSuffix("/") { path.removeLast() }
        self.basePath = path
    }

    /// The full path the server sees for an endpoint, including any base path.
    public func path(for endpoint: AllowlistedEndpoint) -> String {
        basePath + endpoint.rawValue
    }

    public func makeRequest(_ endpoint: AllowlistedEndpoint, query: [URLQueryItem] = []) -> URLRequest {
        makeRequest(path: path(for: endpoint), query: query)
    }

    /// The token-exchange request. The token must be a single path segment of unreserved characters.
    public func makeTokenExchangeRequest(accessToken: String) throws(ReadOnlyPolicyError) -> URLRequest {
        guard Self.isValidTokenSegment(accessToken) else { throw .invalidAccessToken }
        return makeRequest(path: basePath + Self.tokenExchangePrefix + accessToken, query: [])
    }

    private func makeRequest(path: String, query: [URLQueryItem]) -> URLRequest {
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = host
        comps.port = port
        comps.path = path
        comps.queryItems = query.isEmpty ? nil : query
        // Components built from validated parts always form a URL.
        var request = URLRequest(url: comps.url!)
        request.httpMethod = "GET"
        return request
    }

    /// Throws unless the request is a body-less GET to an allowlisted path on the configured origin.
    public func validate(_ request: URLRequest) throws(ReadOnlyPolicyError) {
        let method = request.httpMethod ?? "GET"
        guard method == "GET" else { throw .methodNotAllowed(method) }
        guard request.httpBody == nil, request.httpBodyStream == nil else { throw .bodyNotAllowed }
        guard let url = request.url, let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw .originNotAllowed
        }
        guard comps.scheme?.lowercased() == "https" else { throw .notHTTPS }
        guard comps.user == nil, comps.password == nil else { throw .originNotAllowed }
        guard comps.host?.lowercased() == host, comps.port == port else { throw .originNotAllowed }
        if AllowlistedEndpoint.allCases.contains(where: { path(for: $0) == comps.path }) { return }
        if isTokenExchangePath(comps.path), comps.query == nil, comps.fragment == nil { return }
        throw .pathNotAllowlisted
    }

    /// True when `path` (percent-decoded) is the base path, the exchange prefix and exactly one valid segment.
    func isTokenExchangePath(_ path: String) -> Bool {
        let prefix = basePath + Self.tokenExchangePrefix
        guard path.hasPrefix(prefix) else { return false }
        return Self.isValidTokenSegment(String(path.dropFirst(prefix.count)))
    }

    static func isValidTokenSegment(_ segment: String) -> Bool {
        guard !segment.isEmpty, segment != ".", segment != ".." else { return false }
        return segment.unicodeScalars.allSatisfy { tokenCharacters.contains($0) }
    }
}

/// Abstract HTTP transport, injectable for tests.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Wraps a transport and refuses anything the read-only policy does not allow,
/// before the request leaves the process.
public struct PolicyEnforcingTransport: HTTPTransport {
    public let policy: ReadOnlyRequestPolicy
    private let inner: any HTTPTransport

    public init(policy: ReadOnlyRequestPolicy, inner: any HTTPTransport) {
        self.policy = policy
        self.inner = inner
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try policy.validate(request)
        return try await inner.send(request)
    }
}
