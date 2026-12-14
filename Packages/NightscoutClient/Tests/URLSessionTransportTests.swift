#if !canImport(FoundationNetworking)
import Foundation
import Testing
@testable import NightscoutClient

/// Thread-safe log of every URL the stub protocol was asked to load.
private final class StubLog: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func append(_ url: URL) { lock.lock(); urls.append(url); lock.unlock() }
    var all: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
}

/// Answers requests to example.test with a redirect named by the path; records everything.
private final class RedirectingProtocol: URLProtocol {
    static let log = StubLog()

    static let targets: [String: String] = [
        "/to-other-host": "https://evil.test/api/v3/entries",
        "/to-http": "http://example.test/api/v3/entries",
        "/to-same-origin": "https://example.test/api/v3/entries",
    ]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.log.append(url)
        if url.host == "example.test", let target = Self.targets[url.path], let targetURL = URL(string: target) {
            let response = HTTPURLResponse(
                url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target]
            )!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: targetURL), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        } else {
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("[]".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

@Suite("URLSession transport refuses redirects (S03)", .serialized)
struct URLSessionTransportTests {
    private func makeTransport() -> URLSessionTransport {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RedirectingProtocol.self]
        let transport = URLSessionTransport(configuration: config)
        return transport
    }

    @Test(arguments: ["/to-other-host", "/to-http", "/to-same-origin"])
    func doesNotFollowRedirects(path: String) async throws {
        let transport = makeTransport()
        let start = URL(string: "https://example.test\(path)")!
        await #expect(throws: (any Error).self) {
            _ = try await transport.send(URLRequest(url: start))
        }
        let followed = RedirectingProtocol.log.all.filter { $0.path == "/api/v3/entries" }
        #expect(followed.isEmpty, "a redirect was followed")
    }

    @Test func plainResponsePassesThrough() async throws {
        let transport = makeTransport()
        let (data, response) = try await transport.send(URLRequest(url: URL(string: "https://example.test/ok")!))
        #expect(response.statusCode == 200)
        #expect(data == Data("[]".utf8))
    }

    @Test func sameOriginComparison() {
        let a = URL(string: "https://Example.test/ns/x")!
        #expect(URLSessionTransport.sameOrigin(a, URL(string: "https://example.test/other")!))
        #expect(!URLSessionTransport.sameOrigin(a, URL(string: "https://evil.test/ns/x")!))
        #expect(!URLSessionTransport.sameOrigin(a, URL(string: "http://example.test/ns/x")!))
        #expect(!URLSessionTransport.sameOrigin(a, URL(string: "https://example.test:8443/ns/x")!))
        #expect(!URLSessionTransport.sameOrigin(a, nil))
    }
}
#endif
