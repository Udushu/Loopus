import Domain
import Foundation
import Testing
@testable import NightscoutClient

// The widget's one request (ADR 0018). Synthetic fixtures and credentials only.

@Suite struct RecentGlucoseTests {
    @Test func queryIsTheLastWindowNewestFirst() {
        let now = Synthetic.issuedAt
        let q = RecentGlucose.query(window: 3 * 3600, now: now)
        let items = Dictionary(uniqueKeysWithValues: q.queryItems.map { ($0.name, $0.value ?? "") })
        #expect(items["date$gte"] == "1767214800000")
        #expect(items["date$lt"] == "1767225900000")
        #expect(items["sort$desc"] == "date")
        #expect(items["limit"] == String(RecentGlucose.pageLimit))
    }

    @Test func fetchSendsOneGETAndDecodesOldestFirst() async throws {
        let transport = ScriptedTransport(exchange: [.fixture("nightscout-token-exchange")],
                                          data: [.fixture("nightscout-v3-entries-page")])
        let api = try NightscoutAPI(baseURL: Synthetic.base, accessToken: FixedAccessToken(Synthetic.accessToken),
                                    transport: transport, clock: MutableClock(Synthetic.issuedAt))

        let samples = try await RecentGlucose.fetch(from: api, window: 3 * 3600, now: Synthetic.issuedAt)

        // Invalid records (no ID, not sgv, zero, no value, no date) are left out, never shown as zero.
        #expect(samples.map(\.id) == ["syn-e-001", "syn-e-002", "syn-e-003", "syn-oid-004"])
        #expect(samples.allSatisfy { $0.glucose.mgdL > 0 })
        let reads = await transport.state.dataRequests
        #expect(reads.count == 1)
        #expect(reads[0].httpMethod == "GET")
        #expect(reads[0].httpBody == nil)
        #expect(reads[0].url?.path == "/ns/api/v3/entries")
        #expect(reads[0].url?.absoluteString.contains(Synthetic.accessToken) == false)
    }

    @Test func decodeDropsRepeatedIDs() {
        let record = NightscoutRecord(collection: .entries, json: .object([
            "identifier": .string("syn-dup"), "date": .number(1_767_225_600_000), "type": .string("sgv"), "sgv": .number(110),
        ]))
        #expect(RecentGlucose.decode([record, record]).map(\.id) == ["syn-dup"])
    }
}
