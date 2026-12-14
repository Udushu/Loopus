import Domain
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NightscoutClient

/// Loads a synthetic fixture from `Tests/Fixtures` at the repository root.
enum Fixture {
    static func data(_ name: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // NightscoutClient
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repository
        return try Data(contentsOf: root.appendingPathComponent("Tests/Fixtures/\(name).json"))
    }

    static func json(_ name: String) throws -> JSONValue {
        try JSONValue.parse(data(name))
    }
}

/// Synthetic credentials. Not real.
enum Synthetic {
    static let base = URL(string: "https://example.test/ns")!
    static let accessToken = "synthetic-0123456789abcdef"
    static let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzeW50aGV0aWMiOnRydWV9.c3ludGhldGljLXNpZ25hdHVyZQ"
    /// `iat` of the token-exchange fixture (2026-01-01T00:00:00Z).
    static let issuedAt = Date(timeIntervalSince1970: 1_767_225_600)
    /// `exp` of the token-exchange fixture (iat + 8 h).
    static let expiresAt = Date(timeIntervalSince1970: 1_767_254_400)
}

final class MutableClock: WallClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { current = start }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func set(_ date: Date) {
        lock.lock()
        current = date
        lock.unlock()
    }
}

struct Reply: Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body: Data

    static func ok(_ body: Data) -> Reply { Reply(status: 200, body: body) }
    static func status(_ code: Int, headers: [String: String] = [:]) -> Reply {
        Reply(status: code, headers: headers, body: Data("{\"status\":\(code)}".utf8))
    }
}

/// Replies from two queues: one for the token exchange, one for everything else.
/// The last reply of each queue repeats. Every request is recorded.
actor ScriptState {
    private(set) var requests: [URLRequest] = []
    private var exchange: [Result<Reply, any Error>]
    private var data: [Result<Reply, any Error>]

    init(exchange: [Result<Reply, any Error>], data: [Result<Reply, any Error>]) {
        self.exchange = exchange
        self.data = data
    }

    func next(for request: URLRequest) -> Result<Reply, any Error> {
        requests.append(request)
        if ScriptedTransport.isExchange(request) {
            return exchange.count > 1 ? exchange.removeFirst() : (exchange.first ?? .success(.status(500)))
        }
        return data.count > 1 ? data.removeFirst() : (data.first ?? .success(.status(500)))
    }

    var exchangeRequests: [URLRequest] { requests.filter(ScriptedTransport.isExchange) }
    var dataRequests: [URLRequest] { requests.filter { !ScriptedTransport.isExchange($0) } }
}

struct ScriptedTransport: HTTPTransport {
    let state: ScriptState

    init(exchange: [Result<Reply, any Error>], data: [Result<Reply, any Error>]) {
        state = ScriptState(exchange: exchange, data: data)
    }

    static func isExchange(_ r: URLRequest) -> Bool {
        r.url?.path.contains("/api/v2/authorization/request/") == true
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        switch await state.next(for: request) {
        case .failure(let error):
            throw error
        case .success(let reply):
            let response = HTTPURLResponse(
                url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers
            )!
            return (reply.body, response)
        }
    }
}

extension Result where Success == Reply, Failure == any Error {
    static func fixture(_ name: String) -> Self {
        Result { try .ok(Fixture.data(name)) }
    }
}
