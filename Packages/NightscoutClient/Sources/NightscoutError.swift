import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Errors from talking to Nightscout. Descriptions never contain a URL, a header or a credential,
/// so they are safe to show in the UI and in diagnostics.
public enum NightscoutError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The access token or the bearer token was refused (401), also after the one allowed retry.
    case unauthorized
    /// The token is valid but lacks the permission (403).
    case forbidden
    case notFound
    /// 429. `retryAfter` is in seconds when the server sent `Retry-After`.
    case rateLimited(retryAfter: TimeInterval?)
    /// 5xx. `retryAfter` is in seconds when the server sent `Retry-After`.
    case server(status: Int, retryAfter: TimeInterval?)
    /// Any other non-2xx status.
    case unexpectedStatus(Int)
    /// The body was not the JSON shape the API documents.
    case malformedResponse
    case transport(TransportError)
    case policy(ReadOnlyPolicyError)
    /// The connection has no access token stored.
    case missingAccessToken
    /// The task was cancelled (e.g. the app left the foreground).
    case cancelled

    public var description: String {
        switch self {
        case .unauthorized: "Nightscout did not accept the access token."
        case .forbidden: "The access token does not allow reading this data."
        case .notFound: "Nightscout does not offer this data (404)."
        case .rateLimited(let after): "Nightscout asked to slow down" + Self.retryText(after)
        case .server(let status, let after): "Nightscout had a server error (HTTP \(status))" + Self.retryText(after)
        case .unexpectedStatus(let status): "Nightscout answered with HTTP \(status)."
        case .malformedResponse: "Nightscout sent data in an unexpected format."
        case .transport(let e): e.description
        case .policy(let e): e.description
        case .missingAccessToken: "No access token is saved for this site."
        case .cancelled: "Cancelled."
        }
    }

    /// True when a later retry with backoff may succeed.
    public var isTransient: Bool {
        switch self {
        case .rateLimited, .server, .transport: true
        default: false
        }
    }

    /// Server-requested delay, if any.
    public var retryAfter: TimeInterval? {
        switch self {
        case .rateLimited(let after), .server(_, let after): after
        default: nil
        }
    }

    private static func retryText(_ after: TimeInterval?) -> String {
        guard let after else { return "." }
        return "; retry after \(Int(after.rounded(.up))) s."
    }

    /// Maps any error thrown below the client to a `NightscoutError` without carrying its text along.
    static func wrap(_ error: any Error) -> NightscoutError {
        switch error {
        case let e as NightscoutError: e
        case is CancellationError: .cancelled
        case let e as URLError where e.code == .cancelled: .cancelled
        case let e as ReadOnlyPolicyError: .policy(e)
        case let e as TransportError: .transport(e)
        case let e as URLError: .transport(.network(code: e.code.rawValue))
        default: .transport(.network(code: -1))
        }
    }

    /// Maps a non-2xx response. Returns nil for 2xx.
    static func from(_ response: HTTPURLResponse, now: Date) -> NightscoutError? {
        let status = response.statusCode
        guard !(200..<300).contains(status) else { return nil }
        let retry = RetryAfter.parse(response.value(forHTTPHeaderField: "Retry-After"), now: now)
        switch status {
        case 401: return .unauthorized
        case 403: return .forbidden
        case 404: return .notFound
        case 429: return .rateLimited(retryAfter: retry)
        case 500..<600: return .server(status: status, retryAfter: retry)
        default: return .unexpectedStatus(status)
        }
    }
}

/// `Retry-After` is either delay seconds or an HTTP date (RFC 9110 §10.2.3).
enum RetryAfter {
    static func parse(_ value: String?, now: Date) -> TimeInterval? {
        guard let raw = value?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if let seconds = Double(raw), seconds.isFinite, seconds >= 0 { return seconds }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = f.date(from: raw) else { return nil }
        return max(0, date.timeIntervalSince(now))
    }
}
