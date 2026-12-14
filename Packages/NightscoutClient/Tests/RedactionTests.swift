import Foundation
import Testing
@testable import NightscoutClient

@Suite("Redaction of credentials")
struct RedactionTests {
    /// Synthetic, token-shaped values. Not real credentials.
    let token = "synthetic-0123456789abcdef"
    let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJzeW50aGV0aWMifQ.c3ludGhldGljLXNpZ25hdHVyZQ"

    @Test func exchangeURLHidesToken() {
        let url = URL(string: "https://example.test/ns/api/v2/authorization/request/\(token)")!
        let s = Redaction.url(url)
        #expect(!s.contains(token))
        #expect(s == "https://example.test/ns/api/v2/authorization/request/<redacted>")
    }

    @Test func keepsOrdinaryURLsReadable() {
        let url = URL(string: "https://example.test:8443/ns/api/v3/entries?limit=10&sort$desc=date")!
        #expect(Redaction.url(url) == "https://example.test:8443/ns/api/v3/entries?limit=10&sort$desc=date")
    }

    @Test func stripsUserInfoAndSensitiveQueryValues() {
        let url = URL(string: "https://user:pw@example.test/api/v1/status?token=\(token)&api_secret=abc&limit=1")!
        let s = Redaction.url(url)
        #expect(!s.contains(token))
        #expect(!s.contains("pw"))
        #expect(!s.contains("abc"))
        #expect(s.contains("limit=1"))
    }

    @Test func nilURL() {
        #expect(Redaction.url(nil) == "<no url>")
    }

    @Test func textRemovesKnownSecretsAndShapes() {
        let input = """
        GET https://example.test/api/v2/authorization/request/\(token) failed; \
        Authorization: Bearer \(jwt); raw=\(jwt); query token=\(token)&x=1; again \(token)
        """
        let s = Redaction.text(input, secrets: [token])
        #expect(!s.contains(token))
        #expect(!s.contains(jwt))
        #expect(!s.contains("0123456789abcdef"))
        #expect(s.contains("x=1"))
    }

    @Test func textFindsExchangePathWithoutKnownSecret() {
        let s = Redaction.text("error at /ns/api/v2/authorization/request/\(token)?x")
        #expect(!s.contains(token))
    }

    @Test func textRemovesPercentEncodedSecret() {
        let secret = "a b+c"
        let s = Redaction.text("value=a%20b%2Bc", secrets: [secret])
        #expect(!s.contains("a%20b%2Bc"))
    }

    @Test func transportErrorDescriptionsHaveNoURLs() {
        let errors: [TransportError] = [.redirectRefused(status: 302), .responseFromOtherOrigin, .invalidResponse, .network(code: -1009)]
        for e in errors {
            let d = String(describing: e)
            #expect(!d.contains("://"))
            #expect(!d.contains("/api/"))
        }
    }

    @Test func unusualMethodNamesAreHidden() {
        #expect(Redaction.methodName("POST") == "POST")
        #expect(Redaction.methodName(token) == Redaction.placeholder)
        #expect(Redaction.methodName("") == Redaction.placeholder)
    }
}
