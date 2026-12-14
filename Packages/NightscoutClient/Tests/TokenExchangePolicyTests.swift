import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import NightscoutClient

/// S03 for the token-exchange path, which has one variable segment (the access token).
@Suite("Token exchange allowlist (S03)")
struct TokenExchangePolicyTests {
    let base = URL(string: "https://example.test/ns/")!
    /// Synthetic, token-shaped value. Not a real credential.
    let token = "synthetic-0123456789abcdef"

    @Test func buildsExchangeRequestUnderBasePath() throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        let r = try policy.makeTokenExchangeRequest(accessToken: token)
        #expect(r.url?.absoluteString == "https://example.test/ns/api/v2/authorization/request/\(token)")
        #expect(r.httpMethod == "GET")
        #expect(r.httpBody == nil)
        try policy.validate(r)
    }

    @Test(arguments: ["", ".", "..", "a/b", "a?b", "a#b", "a b", "a%2Fb", "tök", "a\nb"])
    func rejectsInvalidTokenSegments(bad: String) throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        #expect(throws: ReadOnlyPolicyError.invalidAccessToken) {
            try policy.makeTokenExchangeRequest(accessToken: bad)
        }
    }

    @Test(arguments: [
        "https://example.test/ns/api/v2/authorization/request/",            // no token
        "https://example.test/ns/api/v2/authorization/request/abc/def",     // extra segment
        "https://example.test/ns/api/v2/authorization/request/abc/",        // trailing slash
        "https://example.test/ns/api/v2/authorization/request/..",          // traversal
        "https://example.test/ns/api/v2/authorization/request/a%2Fb",       // encoded slash
        "https://example.test/ns/api/v2/authorization/request/abc?x=1",     // query
        "https://example.test/api/v2/authorization/request/abc",            // base path dropped
        "https://example.test/ns/api/v2/authorization/requestabc",          // no separator
        "https://example.test/ns/api/v2/authorization/subjects",            // admin path
        "https://evil.test/ns/api/v2/authorization/request/abc",            // other host
        "http://example.test/ns/api/v2/authorization/request/abc",          // not HTTPS
    ])
    func rejectsMalformedExchangeRequests(url: String) throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        #expect(throws: ReadOnlyPolicyError.self) { try policy.validate(URLRequest(url: URL(string: url)!)) }
    }

    @Test(arguments: ["POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"])
    // URLRequest normalises "get" to "GET" itself, so lowercase spellings cannot reach the wire.
    func exchangeIsGETOnly(method: String) throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        var r = try policy.makeTokenExchangeRequest(accessToken: token)
        r.httpMethod = method
        #expect(throws: ReadOnlyPolicyError.methodNotAllowed(method)) { try policy.validate(r) }
    }

    @Test func rejectsUserInfo() throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: base)
        let r = URLRequest(url: URL(string: "https://user:pw@example.test/ns/api/v3/entries")!)
        #expect(throws: ReadOnlyPolicyError.originNotAllowed) { try policy.validate(r) }
    }

    @Test func worksWithoutBasePath() throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: URL(string: "https://example.test")!)
        let r = try policy.makeTokenExchangeRequest(accessToken: token)
        #expect(r.url?.path == "/api/v2/authorization/request/\(token)")
        try policy.validate(r)
    }

    @Test func policyErrorDescriptionsNeverEchoTheToken() {
        let errors: [ReadOnlyPolicyError] = [
            .notHTTPS, .missingHost, .methodNotAllowed(token), .bodyNotAllowed,
            .originNotAllowed, .pathNotAllowlisted, .invalidAccessToken,
        ]
        for e in errors {
            #expect(!String(describing: e).contains(token))
            #expect(!String(describing: e).contains("0123456789abcdef"))
        }
    }
}
