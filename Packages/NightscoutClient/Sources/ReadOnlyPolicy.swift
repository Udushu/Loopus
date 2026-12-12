import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The only Nightscout endpoints the app may ever call (spec §4). All are GET.
/// Phase 0 defines the allowlist and the enforcement; network calls arrive in Phase 1.
public enum AllowlistedEndpoint: String, CaseIterable, Sendable {
    case entries = "/api/v3/entries"
    case treatments = "/api/v3/treatments"
    case deviceStatus = "/api/v3/devicestatus"
    case profile = "/api/v3/profile"
    case status = "/api/v1/status"
}

public enum ReadOnlyPolicyError: Error, Equatable, Sendable {
    case notHTTPS
    case missingHost
    case methodNotAllowed(String)
    case bodyNotAllowed
    case originNotAllowed
    case pathNotAllowlisted
}

/// Builds and checks requests so that only allowlisted GET requests to the configured
/// site origin can be sent. A legitimate base URL path (e.g. https://host/ns) is preserved.
public struct ReadOnlyRequestPolicy: Sendable {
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
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = host
        comps.port = port
        comps.path = path(for: endpoint)
        comps.queryItems = query.isEmpty ? nil : query
        // Components built from validated parts always form a URL.
        var request = URLRequest(url: comps.url!)
        request.httpMethod = "GET"
        return request
    }

    /// Throws unless the request is a body-less GET to an allowlisted path on the configured origin.
    public func validate(_ request: URLRequest) throws(ReadOnlyPolicyError) {
        let method = (request.httpMethod ?? "GET").uppercased()
        guard method == "GET" else { throw .methodNotAllowed(method) }
        guard request.httpBody == nil else { throw .bodyNotAllowed }
        guard let url = request.url, let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw .originNotAllowed
        }
        guard comps.scheme?.lowercased() == "https" else { throw .notHTTPS }
        guard comps.host?.lowercased() == host, comps.port == port else { throw .originNotAllowed }
        let allowed = AllowlistedEndpoint.allCases.map { path(for: $0) }
        guard allowed.contains(comps.path) else { throw .pathNotAllowlisted }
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
