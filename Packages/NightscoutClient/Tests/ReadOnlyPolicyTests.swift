import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import NightscoutClient

/// Records requests that reach it. A policy failure must mean nothing was recorded.
private actor RecordingTransportState {
    var requests: [URLRequest] = []
    func record(_ r: URLRequest) { requests.append(r) }
}

private struct RecordingTransport: HTTPTransport {
    let state = RecordingTransportState()
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await state.record(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data("[]".utf8), response)
    }
}

@Suite("Read-only request policy (S03)")
struct ReadOnlyPolicyTests {
    let base = URL(string: "https://example.test/ns/")!

    @Test func rejectsPlainHTTP() {
        #expect(throws: ReadOnlyPolicyError.notHTTPS) {
            try ReadOnlyRequestPolicy(baseURL: URL(string: "http://example.test")!)
        }
    }

    @Test func preservesBasePath() throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        let r = policy.makeRequest(.entries, query: [URLQueryItem(name: "limit", value: "10")])
        #expect(r.url?.absoluteString == "https://example.test/ns/api/v3/entries?limit=10")
        #expect(r.httpMethod == "GET")
        try policy.validate(r)
    }

    @Test func everyAllowlistedEndpointValidates() throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        for e in AllowlistedEndpoint.allCases {
            try policy.validate(policy.makeRequest(e))
        }
    }

    @Test(arguments: ["POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"])
    func rejectsNonGET(method: String) throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        var r = policy.makeRequest(.treatments)
        r.httpMethod = method
        #expect(throws: ReadOnlyPolicyError.methodNotAllowed(method)) { try policy.validate(r) }
    }

    @Test func rejectsBody() throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        var r = policy.makeRequest(.entries)
        r.httpBody = Data("{}".utf8)
        #expect(throws: ReadOnlyPolicyError.bodyNotAllowed) { try policy.validate(r) }
    }

    @Test(arguments: [
        "https://evil.test/ns/api/v3/entries",
        "https://example.test:8443/ns/api/v3/entries",
        "http://example.test/ns/api/v3/entries",
    ])
    func rejectsOtherOrigins(url: String) throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        #expect(throws: ReadOnlyPolicyError.self) { try policy.validate(URLRequest(url: URL(string: url)!)) }
    }

    @Test(arguments: [
        "https://example.test/api/v3/entries",          // base path dropped
        "https://example.test/ns/api/v1/treatments",    // v1 write-capable collection
        "https://example.test/ns/api/v2/authorization/request/x", // token exchange not allowlisted in Phase 0
        "https://example.test/ns/api/v3/entries/../../admin",
    ])
    func rejectsNonAllowlistedPaths(url: String) throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        #expect(throws: ReadOnlyPolicyError.self) { try policy.validate(URLRequest(url: URL(string: url)!)) }
    }

    @Test func enforcingTransportBlocksBeforeSending() async throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        let inner = RecordingTransport()
        let transport = PolicyEnforcingTransport(policy: policy, inner: inner)

        var bad = policy.makeRequest(.treatments)
        bad.httpMethod = "POST"
        await #expect(throws: ReadOnlyPolicyError.self) { _ = try await transport.send(bad) }
        #expect(await inner.state.requests.isEmpty)

        _ = try await transport.send(policy.makeRequest(.status))
        #expect(await inner.state.requests.count == 1)
    }
}
