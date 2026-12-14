import Foundation

/// Transport failures. Descriptions never contain a URL, a header or a credential.
public enum TransportError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The server answered with a redirect. Loopus never follows redirects (handover §3 invariant 3).
    case redirectRefused(status: Int)
    /// The response came from a different origin than the request.
    case responseFromOtherOrigin
    case invalidResponse
    /// A network-level failure, with the `URLError.Code` raw value.
    case network(code: Int)

    public var description: String {
        switch self {
        case .redirectRefused(let status): "The server redirected the request (HTTP \(status)); Loopus does not follow redirects."
        case .responseFromOtherOrigin: "The response came from another site."
        case .invalidResponse: "The server response was not HTTP."
        case .network(let code): "Network error (\(code))."
        }
    }
}

#if !canImport(FoundationNetworking)

/// The real transport (Apple platforms). Wrap it in `PolicyEnforcingTransport`; never use it directly.
/// Ephemeral session: no cookies, no URL cache, no credential storage. Redirects are always refused.
public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession

    public convenience init() {
        self.init(configuration: .ephemeral)
    }

    /// `configuration` is injectable so tests can install a stub `URLProtocol`.
    init(configuration base: URLSessionConfiguration) {
        let config = base
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        session = URLSession(configuration: config, delegate: RedirectGuard(), delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw TransportError.network(code: error.code.rawValue)
        }
        guard let http = response as? HTTPURLResponse else { throw TransportError.invalidResponse }
        if (300..<400).contains(http.statusCode) {
            throw TransportError.redirectRefused(status: http.statusCode)
        }
        guard Self.sameOrigin(request.url, http.url) else { throw TransportError.responseFromOtherOrigin }
        return (data, http)
    }

    static func sameOrigin(_ a: URL?, _ b: URL?) -> Bool {
        guard let a, let b,
              let ca = URLComponents(url: a, resolvingAgainstBaseURL: false),
              let cb = URLComponents(url: b, resolvingAgainstBaseURL: false) else { return false }
        return ca.scheme?.lowercased() == cb.scheme?.lowercased()
            && ca.host?.lowercased() == cb.host?.lowercased()
            && ca.port == cb.port
    }
}

/// Refuses every HTTP redirect, so no request (and no credential) is ever re-sent to a new location.
final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    @objc(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

#endif
