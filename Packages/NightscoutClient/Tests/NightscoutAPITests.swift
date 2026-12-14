import Domain
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import NightscoutClient

/// S02: auth expiry, 401/403/429/5xx, network failure and malformed JSON against a scripted transport.
/// No credential may leak into an error, and nothing is sent but allowlisted GETs.
@Suite("Nightscout API v3 client (S02)")
struct NightscoutAPITests {
    private func makeAPI(
        exchange: [Result<Reply, any Error>] = [.fixture("nightscout-token-exchange")],
        data: [Result<Reply, any Error>],
        clock: MutableClock = MutableClock(Synthetic.issuedAt),
        token: (any AccessTokenSource)? = nil
    ) throws -> (NightscoutAPI, ScriptedTransport) {
        let transport = ScriptedTransport(exchange: exchange, data: data)
        let api = try NightscoutAPI(
            baseURL: Synthetic.base,
            accessToken: token ?? FixedAccessToken(Synthetic.accessToken),
            transport: transport,
            clock: clock
        )
        return (api, transport)
    }

    private func expectError(_ expected: NightscoutError, _ body: () async throws -> Void) async {
        do {
            try await body()
            Issue.record("expected \(expected), got success")
        } catch let error as NightscoutError {
            #expect(error == expected)
            #expect(!error.description.contains(Synthetic.accessToken))
            #expect(!error.description.contains(Synthetic.jwt))
        } catch {
            Issue.record("expected NightscoutError, got \(type(of: error))")
        }
    }

    @Test func searchUsesBearerAndReusesIt() async throws {
        let page: Result<Reply, any Error> = .fixture("nightscout-v3-entries-page")
        let (api, transport) = try makeAPI(data: [page, page])
        let query = SearchQuery(limit: 10, sort: .descending("date"))

        let records = try await api.search(.entries, query)
        _ = try await api.search(.entries, query)

        #expect(records.count == 10)
        let exchanges = await transport.state.exchangeRequests
        let reads = await transport.state.dataRequests
        #expect(exchanges.count == 1)
        #expect(reads.count == 2)
        #expect(exchanges[0].value(forHTTPHeaderField: "Authorization") == nil)
        for r in reads {
            #expect(r.httpMethod == "GET")
            #expect(r.httpBody == nil)
            #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer \(Synthetic.jwt)")
            #expect(r.url?.path == "/ns/api/v3/entries")
            #expect(r.url?.absoluteString.contains(Synthetic.accessToken) == false)
        }
    }

    @Test func concurrentCallsShareOneExchange() async throws {
        let page: Result<Reply, any Error> = .fixture("nightscout-v3-entries-page")
        let (api, transport) = try makeAPI(data: [page])
        async let a = api.search(.entries, SearchQuery(limit: 1))
        async let b = api.search(.devicestatus, SearchQuery(limit: 1))
        async let c = api.search(.treatments, SearchQuery(limit: 1))
        _ = try await (a, b, c)
        #expect(await transport.state.exchangeRequests.count == 1)
    }

    @Test func refreshesShortlyBeforeExpiry() async throws {
        let clock = MutableClock(Synthetic.issuedAt)
        let page: Result<Reply, any Error> = .fixture("nightscout-v3-entries-page")
        let (api, transport) = try makeAPI(data: [page], clock: clock)

        _ = try await api.search(.entries, SearchQuery())
        clock.set(Synthetic.expiresAt.addingTimeInterval(-TokenProvider.refreshMargin - 1))
        _ = try await api.search(.entries, SearchQuery())
        #expect(await transport.state.exchangeRequests.count == 1)

        clock.set(Synthetic.expiresAt.addingTimeInterval(-TokenProvider.refreshMargin))
        _ = try await api.search(.entries, SearchQuery())
        #expect(await transport.state.exchangeRequests.count == 2)
    }

    @Test func retriesOnceAfter401() async throws {
        let (api, transport) = try makeAPI(data: [.success(.status(401)), .fixture("nightscout-v3-entries-page")])
        let records = try await api.search(.entries, SearchQuery())
        #expect(records.count == 10)
        #expect(await transport.state.exchangeRequests.count == 2)
        #expect(await transport.state.dataRequests.count == 2)
    }

    @Test func secondUnauthorizedIsAnError() async throws {
        let (api, transport) = try makeAPI(data: [.success(.status(401))])
        await expectError(.unauthorized) { _ = try await api.search(.entries, SearchQuery()) }
        #expect(await transport.state.exchangeRequests.count == 2)
        #expect(await transport.state.dataRequests.count == 2)
    }

    @Test func refusedAccessTokenStopsBeforeReading() async throws {
        let (api, transport) = try makeAPI(exchange: [.success(.status(401))], data: [.fixture("nightscout-v3-entries-page")])
        await expectError(.unauthorized) { _ = try await api.search(.entries, SearchQuery()) }
        #expect(await transport.state.dataRequests.isEmpty)
    }

    @Test func missingAccessTokenSendsNothing() async throws {
        struct NoToken: AccessTokenSource { func accessToken() async throws -> String? { nil } }
        let (api, transport) = try makeAPI(data: [.fixture("nightscout-v3-entries-page")], token: NoToken())
        await expectError(.missingAccessToken) { _ = try await api.search(.entries, SearchQuery()) }
        #expect(await transport.state.requests.isEmpty)
    }

    @Test func mapsHTTPStatuses() async throws {
        let cases: [(Reply, NightscoutError)] = [
            (.status(403), .forbidden),
            (.status(404), .notFound),
            (.status(429, headers: ["Retry-After": "120"]), .rateLimited(retryAfter: 120)),
            (.status(429), .rateLimited(retryAfter: nil)),
            (.status(503, headers: ["Retry-After": "Thu, 01 Jan 2026 00:02:00 GMT"]), .server(status: 503, retryAfter: 120)),
            (.status(500), .server(status: 500, retryAfter: nil)),
            (.status(418), .unexpectedStatus(418)),
        ]
        for (reply, expected) in cases {
            let (api, _) = try makeAPI(data: [.success(reply)])
            await expectError(expected) { _ = try await api.search(.entries, SearchQuery()) }
        }
    }

    @Test func malformedBodies() async throws {
        for body in ["{not json", "{\"status\":200}", "{\"status\":200,\"result\":{}}", "42", ""] {
            let (api, _) = try makeAPI(data: [.success(.ok(Data(body.utf8)))])
            await expectError(.malformedResponse) { _ = try await api.search(.entries, SearchQuery()) }
        }
    }

    @Test func malformedExchangeResponse() async throws {
        let (api, transport) = try makeAPI(
            exchange: [.success(.ok(Data("{\"sub\":\"x\"}".utf8)))],
            data: [.fixture("nightscout-v3-entries-page")]
        )
        await expectError(.malformedResponse) { _ = try await api.search(.entries, SearchQuery()) }
        #expect(await transport.state.dataRequests.isEmpty)
    }

    @Test func acceptsBareArray() async throws {
        let (api, _) = try makeAPI(data: [.success(.ok(Data("[{\"identifier\":\"syn-1\"}]".utf8)))])
        let records = try await api.search(.entries, SearchQuery())
        #expect(records.map(\.sourceID) == ["syn-1"])
    }

    @Test func networkLossAndCancellation() async throws {
        let cases: [(any Error, NightscoutError)] = [
            (TransportError.network(code: -1009), .transport(.network(code: -1009))),
            (URLError(.notConnectedToInternet), .transport(.network(code: URLError.Code.notConnectedToInternet.rawValue))),
            (TransportError.redirectRefused(status: 302), .transport(.redirectRefused(status: 302))),
            (CancellationError(), .cancelled),
            (URLError(.cancelled), .cancelled),
        ]
        for (thrown, expected) in cases {
            let (api, _) = try makeAPI(data: [.failure(thrown)])
            await expectError(expected) { _ = try await api.search(.entries, SearchQuery()) }
        }
    }

    @Test func versionNeedsNoAuthentication() async throws {
        let (api, transport) = try makeAPI(data: [.fixture("nightscout-v3-status")])
        let version = try await api.version()
        #expect(version.apiVersion == "3.0.0")
        #expect(await transport.state.exchangeRequests.isEmpty)
        let read = await transport.state.dataRequests
        #expect(read.first?.url?.path == "/ns/api/v3/version")
        #expect(read.first?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func statusReportsPermissions() async throws {
        let (api, _) = try makeAPI(data: [.fixture("nightscout-v3-status")])
        let status = try await api.status()
        #expect(status.version == "0.0.0-synthetic")
        #expect(status.serverDate == Synthetic.issuedAt)
        for c in NightscoutCollection.allCases { #expect(status.canRead(c)) }
        #expect(status.apiPermissions["food"] == "")
    }

    @Test func lastModifiedParsesNulls() async throws {
        let body = """
        {"status":200,"result":{"srvDate":1767225600000,"collections":{"entries":1767225500000,"devicestatus":null}}}
        """
        let (api, _) = try makeAPI(data: [.success(.ok(Data(body.utf8)))])
        let lm = try await api.lastModified()
        #expect(lm.collections[.entries] == Date(timeIntervalSince1970: 1_767_225_500))
        #expect(lm.collections[.devicestatus] == nil)
        #expect(lm.collections[.treatments] == nil)
    }

    @Test func rejectsPlainHTTPSite() {
        #expect(throws: NightscoutError.policy(.notHTTPS)) {
            try NightscoutAPI(
                baseURL: URL(string: "http://example.test")!,
                accessToken: FixedAccessToken(Synthetic.accessToken),
                transport: ScriptedTransport(exchange: [], data: [])
            )
        }
    }

    @Test func windowQueryItems() {
        let start = Synthetic.issuedAt
        let q = SearchQuery.window(.entries, from: start, to: start.addingTimeInterval(3600), limit: 500, skip: 500)
        let items = Dictionary(uniqueKeysWithValues: q.queryItems.map { ($0.name, $0.value ?? "") })
        #expect(items["date$gte"] == "1767225600000")
        #expect(items["date$lt"] == "1767229200000")
        #expect(items["sort"] == "date")
        #expect(items["limit"] == "500")
        #expect(items["skip"] == "500")
        let ds = SearchQuery.window(.devicestatus, from: start, to: start, limit: 10)
        #expect(ds.queryItems.contains { $0.name == "created_at$gte" })
        #expect(!ds.queryItems.contains { $0.name == "skip" })
    }
}
