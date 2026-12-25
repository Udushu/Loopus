import Domain
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import NightscoutClient

@Suite("Record decoding (tolerant, missing is never zero)")
struct DTOTests {
    private func records(_ fixture: String, _ collection: NightscoutCollection) throws -> [NightscoutRecord] {
        try NightscoutAPI.resultArray(Fixture.json(fixture)).map { NightscoutRecord(collection: collection, json: $0) }
    }

    @Test func entriesPage() throws {
        let recs = try records("nightscout-v3-entries-page", .entries)
        let results = recs.map(EntryDTO.decode)
        let ok = results.compactMap { try? $0.get() }
        #expect(ok.map(\.sourceID) == ["syn-e-001", "syn-e-002", "syn-e-003", "syn-oid-004"])

        #expect(ok[0].glucose.mgdL == 120)
        #expect(ok[0].trend == .flat)
        #expect(ok[0].measuredAt == Date(timeIntervalSince1970: 1_767_225_600))
        #expect(ok[0].sample.source == "synthetic-cgm")
        #expect(abs(ok[1].glucose.mgdL - 7.2 * GlucoseConversion.mgdLPerMmolL) < 1e-9)
        #expect(ok[1].trend == .fortyFiveUp)
        #expect(ok[2].trend == .unknown)
        #expect(ok[3].trend == .singleUp)
        #expect(ok[3].sample.source == "Nightscout")

        let failures: [ParseWarning] = results.compactMap {
            if case .failure(let w) = $0 { return w } else { return nil }
        }
        #expect(failures == [
            .notGlucose(type: "mbg"), .invalidGlucose, .missingGlucose, .missingDate, .missingIdentifier, .notAnObject,
        ])
    }

    @Test func unknownFieldsAndServerTimesArePreserved() throws {
        let first = try records("nightscout-v3-entries-page", .entries)[0]
        #expect(first.json.value(at: "customField.kept") == .bool(true))
        #expect(first.serverModified == Date(timeIntervalSince1970: 1_767_225_610))
        #expect(!first.isDeleted)
        let decoded = try JSONValue.parse(first.json.encoded())
        #expect(decoded == first.json)
    }

    @Test func deletionFlag() {
        let r = NightscoutRecord(collection: .entries, json: .object(["identifier": .string("x"), "isValid": .bool(false)]))
        #expect(r.isDeleted)
    }

    @Test func unknownUnitsAreRejected() {
        let r = NightscoutRecord(collection: .entries, json: .object([
            "identifier": .string("x"), "date": .number(1_767_225_600_000), "sgv": .number(100), "units": .string("furlongs"),
        ]))
        #expect(throws: ParseWarning.unknownUnits) { try EntryDTO.decode(r).get() }
    }

    @Test func implausibleGlucoseIsRejectedNotClamped() {
        for v in [-5.0, 0, 1000.5] {
            let r = NightscoutRecord(collection: .entries, json: .object([
                "identifier": .string("x"), "date": .number(1_767_225_600_000), "sgv": .number(v),
            ]))
            #expect(throws: ParseWarning.invalidGlucose) { try EntryDTO.decode(r).get() }
        }
    }

    /// RP06 (ADR 0017): dropping a bad element would move every later value 5 minutes earlier.
    @Test func forecastWithABadElementIsRejectedWhole() throws {
        let recs = try records("nightscout-v3-devicestatus-replay", .devicestatus)
        let ds = try recs.map { try DeviceStatusDTO.decode($0).get() }
        let bad = try #require(ds.first { $0.sourceID == "syn-rp-009" }?.loop)
        #expect(bad.predictedValues.isEmpty)
        #expect(bad.predictedValuesRejected)
        #expect(bad.eventualGlucose == nil)
        #expect(bad.predictedStart != nil) // the start is still read; the values are not used
        let good = try #require(ds.first { $0.sourceID == "syn-rp-011" }?.loop)
        #expect(good.predictedValues == [150, 152, 155, 157, 158])
        #expect(!good.predictedValuesRejected)
        let none = try #require(ds.first { $0.sourceID == "syn-rp-007" }?.loop)
        #expect(none.predictedValues.isEmpty && !none.predictedValuesRejected)
        #expect(none.timestamp == nil)
    }

    @Test func deviceStatusPage() throws {
        let recs = try records("nightscout-v3-devicestatus-page", .devicestatus)
        let ds = try recs.map { try DeviceStatusDTO.decode($0).get() }
        #expect(ds.count == 3)

        let full = ds[0]
        let loop = try #require(full.loop)
        #expect(loop.iob == -0.35) // negative IOB is valid
        #expect(loop.cob == 12.5)
        #expect(loop.predictedValues == [120, 118, 116, 115, 114, 112])
        #expect(!loop.predictedValuesRejected)
        #expect(loop.eventualGlucose == GlucoseValue(mgdL: 112))
        #expect(loop.predictedStart == ISO8601.parse("2026-01-01T00:05:00Z"))
        #expect(loop.enactedRate == 0.4)
        #expect(loop.enactedReceived == true)
        #expect(loop.version == "0.0.0-synthetic")
        #expect(full.createdAt == ISO8601.parse("2026-01-01T00:05:00Z"))
        let pump = try #require(full.pump)
        #expect(pump.reservoir == 85.5)
        #expect(pump.batteryPercent == 60)
        #expect(pump.batteryVoltage == nil)
        #expect(pump.suspended == false)

        let failed = try #require(ds[1].loop)
        #expect(failed.iob == nil) // not reported, not zero
        #expect(failed.cob == nil)
        #expect(failed.eventualGlucose == nil)
        #expect(failed.failureReason == "Synthetic failure")
        #expect(ds[1].pump == nil)

        #expect(ds[2].loop == nil)
        #expect(ds[2].pump == nil)
        #expect(ds[2].device == "synthetic-uploader")
    }

    /// An Omnipod above 50 U: Loop sends no reservoir. The message is a separate field.
    @Test func pumpWithoutReservoirKeepsItMissing() throws {
        func pump(_ json: String) throws -> DeviceStatusDTO.PumpStatus? {
            let record = NightscoutRecord(collection: .devicestatus, json: try JSONValue.parse(Data(json.utf8)))
            return try DeviceStatusDTO.decode(record).get().pump
        }
        let full = try #require(try pump(#"{"identifier":"a","created_at":"2026-01-01T00:00:00Z","pump":{"manufacturer":"Insulet","model":"Omnipod 5"}}"#))
        #expect(full.reservoir == nil)
        #expect(full.message == nil)
        let lost = try #require(try pump(#"{"identifier":"b","created_at":"2026-01-01T00:00:00Z","pump":{"manufacturer":"Insulet","reservoir_display_override":"Signal Loss","reservoir_level_override":2}}"#))
        #expect(lost.message == "Signal Loss")
        #expect(lost.reservoir == nil)
    }

    @Test func jsonValueKeepsBoolsAndNumbersApart() throws {
        let v = try JSONValue.parse(Data(#"{"a":1,"b":true,"c":0,"d":null,"e":"x","f":[1.5,false]}"#.utf8))
        #expect(v["a"] == .number(1))
        #expect(v["b"] == .bool(true))
        #expect(v["c"] == .number(0))
        #expect(v["d"] == .null)
        #expect(v["e"] == .string("x"))
        #expect(v["f"] == .array([.number(1.5), .bool(false)]))
        #expect(v["a"]?.boolValue == nil)
        #expect(v["b"]?.doubleValue == nil)
    }

    @Test func dateValues() {
        #expect(JSONValue.number(1_767_225_600_000).dateValue == Date(timeIntervalSince1970: 1_767_225_600))
        let fractional = JSONValue.string("2026-01-01T00:00:00.250Z").dateValue?.timeIntervalSince1970 ?? 0
        #expect(abs(fractional - 1_767_225_600.25) < 0.001)
        #expect(JSONValue.string("2026-01-01T01:00:00+01:00").dateValue == Date(timeIntervalSince1970: 1_767_225_600))
        #expect(JSONValue.string("yesterday").dateValue == nil)
        #expect(JSONValue.number(-1).dateValue == nil)
    }

    @Test func retryAfterParsing() {
        let now = Synthetic.issuedAt
        #expect(RetryAfter.parse("30", now: now) == 30)
        #expect(RetryAfter.parse("Thu, 01 Jan 2026 00:01:00 GMT", now: now) == 60)
        #expect(RetryAfter.parse("Wed, 31 Dec 2025 23:00:00 GMT", now: now) == 0)
        #expect(RetryAfter.parse("soon", now: now) == nil)
        #expect(RetryAfter.parse(nil, now: now) == nil)
    }

    @Test func bearerUsability() {
        let t = BearerToken(value: "x", refreshAfter: Synthetic.issuedAt)
        #expect(t.isUsable(at: Synthetic.issuedAt.addingTimeInterval(-1)))
        #expect(!t.isUsable(at: Synthetic.issuedAt))
        #expect(BearerToken(value: "x", refreshAfter: nil).isUsable(at: .distantFuture))
    }

    @Test func newEndpointsAreAllowlisted() throws {
        let policy = try ReadOnlyRequestPolicy(baseURL: Synthetic.base)
        for e in [AllowlistedEndpoint.v3Version, .v3Status, .lastModified] {
            try policy.validate(policy.makeRequest(e))
        }
        #expect(throws: ReadOnlyPolicyError.self) {
            try policy.validate(URLRequest(url: URL(string: "https://example.test/ns/api/v3/entries/history/0")!))
        }
    }
}
