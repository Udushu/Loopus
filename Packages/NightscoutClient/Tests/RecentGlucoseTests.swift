import Domain
import Foundation
import Testing
@testable import NightscoutClient

// The widget's one request (ADR 0019). Synthetic fixtures and credentials only.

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

// The widget's request for Loop's newest status (ADR 0019). Synthetic fixtures and credentials only.

@Suite struct LatestLoopTests {
    @Test func queryIsNewestFirstAndSmall() {
        let q = LatestLoop.query(window: 3 * 3600, now: Synthetic.issuedAt)
        let items = Dictionary(uniqueKeysWithValues: q.queryItems.map { ($0.name, $0.value ?? "") })
        #expect(items["created_at$gte"] == "1767214800000")
        #expect(items["created_at$lt"] == "1767225900000")
        #expect(items["sort$desc"] == "created_at")
        #expect(items["limit"] == String(LatestLoop.pageLimit))
    }

    @Test func fetchSendsOneGETAndSkipsFailedCyclesAndOtherUploaders() async throws {
        let transport = ScriptedTransport(exchange: [.fixture("nightscout-token-exchange")],
                                          data: [.fixture("nightscout-v3-devicestatus-page")])
        let api = try NightscoutAPI(baseURL: Synthetic.base, accessToken: FixedAccessToken(Synthetic.accessToken),
                                    transport: transport, clock: MutableClock(Synthetic.issuedAt))

        let report = try #require(try await LatestLoop.fetch(from: api, window: 3 * 3600, now: Synthetic.issuedAt))

        // syn-ds-002 is a failed cycle (no IOB, no forecast) and syn-ds-003 has no loop section.
        #expect(report.id == "syn-ds-001")
        #expect(report.iobUnits == -0.35)
        #expect(report.cycleAt == ISO8601.parse("2026-01-01T00:04:30Z"))
        #expect(report.forecastStart == ISO8601.parse("2026-01-01T00:05:00Z"))
        #expect(report.forecastMgdL == [120, 118, 116, 115, 114, 112])
        let reads = await transport.state.dataRequests
        #expect(reads.count == 1)
        #expect(reads[0].httpMethod == "GET")
        #expect(reads[0].httpBody == nil)
        #expect(reads[0].url?.path == "/ns/api/v3/devicestatus")
        #expect(reads[0].url?.absoluteString.contains(Synthetic.accessToken) == false)
    }

    @Test func noLoopRecordGivesNil() {
        let record = NightscoutRecord(collection: .devicestatus, json: .object([
            "identifier": .string("syn-up"), "created_at": .string("2026-01-01T00:00:00Z"),
        ]))
        #expect(LatestLoop.decode([record]) == nil)
    }
}
