import Domain
import Foundation
import GRDB
import NightscoutClient
import Testing
@testable import Persistence

/// Synthetic fixtures from `Tests/Fixtures` at the repository root.
private enum Fixture {
    static func records(_ name: String, _ collection: NightscoutCollection) throws -> [NightscoutRecord] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Persistence
            .deletingLastPathComponent() // repository
        let data = try Data(contentsOf: root.appendingPathComponent("Tests/Fixtures/\(name).json"))
        let json = try JSONValue.parse(data)
        let array = try #require(json["result"]?.arrayValue)
        return array.map { NightscoutRecord(collection: collection, json: $0) }
    }
}

private let siteA = SiteID(baseURL: URL(string: "https://example.test/ns")!)
private let siteB = SiteID(baseURL: URL(string: "https://other.example.test")!)
private let received = Date(timeIntervalSince1970: 1_767_300_000)
private let dayStart = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z

private func entry(_ id: String, minute: Int, sgv: Double, modified: Double? = nil, valid: Bool? = nil) -> NightscoutRecord {
    var o: [String: JSONValue] = [
        "identifier": .string(id),
        "date": .number((dayStart.timeIntervalSince1970 + Double(minute) * 60) * 1000),
        "type": .string("sgv"),
        "sgv": .number(sgv),
    ]
    if let modified { o["srvModified"] = .number(modified) }
    if let valid { o["isValid"] = .bool(valid) }
    return NightscoutRecord(collection: .entries, json: .object(o))
}

@Suite("Local cache (GRDB)")
struct LoopusDatabaseTests {
    @Test func loopActivityListsLoopStatusesWithTheSuspendedFlag() throws {
        let db = try LoopusDatabase.inMemory()
        func status(_ id: String, _ minute: Int, loop: Bool, suspended: Bool?) -> NightscoutRecord {
            var o: [String: JSONValue] = [
                "identifier": .string(id),
                "created_at": .string(ISO8601DateFormatter().string(from: dayStart.addingTimeInterval(Double(minute) * 60))),
            ]
            if loop { o["loop"] = .object(["iob": .object(["iob": .number(-0.2)])]) }
            if let suspended { o["pump"] = .object(["suspended": .bool(suspended)]) }
            return NightscoutRecord(collection: .devicestatus, json: .object(o))
        }
        try db.ingest(site: siteA, collection: .devicestatus, records: [
            status("b", 5, loop: true, suspended: true), status("a", 0, loop: true, suspended: nil),
            status("c", 10, loop: false, suspended: false), status("d", 15, loop: true, suspended: false),
        ], receivedAt: received)
        let activity = try db.loopActivity(site: siteA, from: dayStart, to: dayStart.addingTimeInterval(900))
        #expect(activity == [LoopActivity(at: dayStart), LoopActivity(at: dayStart.addingTimeInterval(300), isSuspended: true)])
        #expect(try db.loopActivity(site: siteB, from: dayStart, to: .distantFuture).isEmpty)
    }

    @Test func ingestsEntriesPage() throws {
        let db = try LoopusDatabase.inMemory()
        let summary = try db.ingest(
            site: siteA, collection: .entries,
            records: Fixture.records("nightscout-v3-entries-page", .entries), receivedAt: received
        )
        #expect(summary.stored == 10)
        // The record without identifier or _id is keyed by a fingerprint and still usable.
        #expect(summary.warnings == 5)
        #expect(summary.fingerprinted == 2)
        #expect(try db.rawRecordCount(site: siteA, collection: .entries) == 10)

        let samples = try db.glucoseSamples(site: siteA, from: dayStart, to: dayStart.addingTimeInterval(86_400))
        #expect(samples.count == 5)
        #expect(samples.prefix(4).map(\.id) == ["syn-e-001", "syn-e-002", "syn-e-003", "syn-oid-004"])
        #expect(samples[4].id.hasPrefix("fp:"))
        #expect(samples[0].glucose.mgdL == 120)
        #expect(samples[0].trend == .flat)
        #expect(samples[2].trend == .unknown)
        #expect(try db.latestGlucoseSample(site: siteA)?.id.hasPrefix("fp:") == true)
    }

    @Test func replayIsIdempotent() throws {
        let db = try LoopusDatabase.inMemory()
        let page = try Fixture.records("nightscout-v3-entries-page", .entries)
        try db.ingest(site: siteA, collection: .entries, records: page, receivedAt: received)
        let first = try db.glucoseSamples(site: siteA, from: .distantPast, to: .distantFuture)
        try db.ingest(site: siteA, collection: .entries, records: page, receivedAt: received.addingTimeInterval(60))
        try db.ingest(site: siteA, collection: .entries, records: Array(page.reversed()), receivedAt: received.addingTimeInterval(120))
        #expect(try db.glucoseSamples(site: siteA, from: .distantPast, to: .distantFuture) == first)
        #expect(try db.rawRecordCount(site: siteA, collection: .entries) == 10)
    }

    @Test func newerEditReplacesOlderEditIsIgnored() throws {
        let db = try LoopusDatabase.inMemory()
        try db.ingest(site: siteA, collection: .entries, records: [entry("e1", minute: 0, sgv: 100, modified: 2000)], receivedAt: received)
        let older = try db.ingest(site: siteA, collection: .entries, records: [entry("e1", minute: 0, sgv: 90, modified: 1000)], receivedAt: received)
        #expect(older.skippedOlder == 1)
        #expect(try db.latestGlucoseSample(site: siteA)?.glucose.mgdL == 100)

        try db.ingest(site: siteA, collection: .entries, records: [entry("e1", minute: 0, sgv: 110, modified: 3000)], receivedAt: received)
        #expect(try db.latestGlucoseSample(site: siteA)?.glucose.mgdL == 110)
    }

    @Test func editToInvalidRemovesDerivedRow() throws {
        let db = try LoopusDatabase.inMemory()
        try db.ingest(site: siteA, collection: .entries, records: [entry("e1", minute: 0, sgv: 100)], receivedAt: received)
        try db.ingest(site: siteA, collection: .entries, records: [entry("e1", minute: 0, sgv: 0)], receivedAt: received)
        #expect(try db.latestGlucoseSample(site: siteA) == nil)
        #expect(try db.rawRecordCount(site: siteA, collection: .entries) == 1)
    }

    @Test func onlyExplicitDeletionRemovesData() throws {
        let db = try LoopusDatabase.inMemory()
        try db.ingest(site: siteA, collection: .entries, records: [entry("e1", minute: 0, sgv: 100), entry("e2", minute: 5, sgv: 105)], receivedAt: received)
        // A short or empty page is not evidence of deletion.
        try db.ingest(site: siteA, collection: .entries, records: [], receivedAt: received)
        #expect(try db.glucoseSamples(site: siteA, from: .distantPast, to: .distantFuture).count == 2)

        let summary = try db.ingest(site: siteA, collection: .entries, records: [entry("e1", minute: 0, sgv: 100, modified: 5000, valid: false)], receivedAt: received)
        #expect(summary.deleted == 1)
        #expect(try db.glucoseSamples(site: siteA, from: .distantPast, to: .distantFuture).map(\.id) == ["e2"])
        #expect(try db.rawRecordCount(site: siteA, collection: .entries) == 2)
    }

    @Test func queriesAreHalfOpen() throws {
        let db = try LoopusDatabase.inMemory()
        try db.ingest(site: siteA, collection: .entries, records: [entry("a", minute: 0, sgv: 100), entry("b", minute: 5, sgv: 100)], receivedAt: received)
        let s = try db.glucoseSamples(site: siteA, from: dayStart, to: dayStart.addingTimeInterval(300))
        #expect(s.map(\.id) == ["a"])
    }

    @Test func treatmentRecordsReadBackRawAndHalfOpen() throws {
        let db = try LoopusDatabase.inMemory()
        let records = try Fixture.records("nightscout-v3-treatments-page", .treatments)
        try db.ingest(site: siteA, collection: .treatments, records: records, receivedAt: received)
        let morning = try db.records(site: siteA, collection: .treatments,
                                     from: dayStart.addingTimeInterval(7 * 3600), to: dayStart.addingTimeInterval(7 * 3600 + 10 * 60))
        // 07:05 and 07:08 are inside; 07:10 is the excluded end.
        #expect(morning.map(\.sourceID) == ["syn-tx-006", "syn-tx-001"])
        #expect(morning[1].json["insulin"]?.doubleValue == 4.0)
        let newest = try db.latestRecords(site: siteA, collection: .treatments, limit: 2)
        #expect(newest.map(\.sourceID) == ["syn-tx-005", "syn-tx-017"]) // 12:40, then 11:20
        #expect(try db.records(site: siteB, collection: .treatments, from: .distantPast, to: .distantFuture).isEmpty)
    }

    @Test func deviceStatusKeepsMissingAsNil() throws {
        let db = try LoopusDatabase.inMemory()
        try db.ingest(site: siteA, collection: .devicestatus, records: Fixture.records("nightscout-v3-devicestatus-page", .devicestatus), receivedAt: received)

        let latest = try #require(try db.latestDeviceSnapshot(site: siteA))
        #expect(latest.sourceID == "syn-ds-003")
        #expect(!latest.hasLoop)
        #expect(!latest.hasPump)
        #expect(latest.iob == nil)
        #expect(latest.device == "synthetic-uploader")

        let prediction = try #require(try db.prediction(site: siteA, snapshotID: "syn-ds-001"))
        #expect(prediction.valuesMgdL == [120, 118, 116, 115, 114, 112])
        #expect(prediction.interval == 300)
        #expect(prediction.points.last?.at == prediction.startAt.addingTimeInterval(25 * 60))
        #expect(try db.prediction(site: siteA, snapshotID: "syn-ds-002") == nil)
    }

    @Test func forecastsUseTheLoopTimeAndTheWindow() throws {
        let db = try LoopusDatabase.inMemory()
        let iso = ISO8601DateFormatter()
        func status(_ id: String, _ minute: Double, loopMinute: Double?, values: [Double]?) -> NightscoutRecord {
            let at = dayStart.addingTimeInterval(minute * 60)
            var loop: [String: JSONValue] = ["iob": .object(["iob": .number(1)])]
            if let loopMinute { loop["timestamp"] = .string(iso.string(from: dayStart.addingTimeInterval(loopMinute * 60))) }
            if let values {
                loop["predicted"] = .object(["startDate": .string(iso.string(from: at)), "values": .array(values.map { .number($0) })])
            }
            return NightscoutRecord(collection: .devicestatus, json: .object([
                "identifier": .string(id), "created_at": .string(iso.string(from: at)), "loop": .object(loop),
            ]))
        }
        try db.ingest(site: siteA, collection: .devicestatus, records: [
            status("b", 5, loopMinute: 4, values: (0..<72).map { 100 + Double($0) }),
            status("a", 0, loopMinute: nil, values: [120, 118.5]),
            status("none", 10, loopMinute: 10, values: nil),
            status("end", 15, loopMinute: 15, values: [120]),
        ], receivedAt: received)
        let f = try db.forecasts(site: siteA, from: dayStart, to: dayStart.addingTimeInterval(900))
        #expect(f.map(\.id) == ["a", "b"])
        #expect(f[0].issuedAt == dayStart)
        #expect(f[0].valuesMgdL == [120, 118.5])
        #expect(f[1].issuedAt == dayStart.addingTimeInterval(240))
        #expect(f[1].startAt == dayStart.addingTimeInterval(300))
        #expect(f[1].interval == 300)
        #expect(f[1].valuesMgdL == (0..<30).map { 100 + Double($0) })
        #expect(try db.forecasts(site: siteB, from: dayStart, to: .distantFuture).isEmpty)
    }

    @Test func reportedIOBUsesItsOwnTimeAndKeepsNegativeValues() throws {
        let db = try LoopusDatabase.inMemory()
        let iso = ISO8601DateFormatter()
        func status(_ id: String, _ minute: Double, iobMinute: Double?, iob: Double?) -> NightscoutRecord {
            var value: [String: JSONValue] = [:]
            if let iob { value["iob"] = .number(iob) }
            if let iobMinute { value["timestamp"] = .string(iso.string(from: dayStart.addingTimeInterval(iobMinute * 60))) }
            return NightscoutRecord(collection: .devicestatus, json: .object([
                "identifier": .string(id), "created_at": .string(iso.string(from: dayStart.addingTimeInterval(minute * 60))),
                "loop": .object(["iob": .object(value)]),
            ]))
        }
        try db.ingest(site: siteA, collection: .devicestatus, records: [
            status("b", 5, iobMinute: 4, iob: -0.4), status("a", 0, iobMinute: nil, iob: 1.25),
            status("none", 10, iobMinute: 10, iob: nil), status("end", 15, iobMinute: 15, iob: 2),
        ], receivedAt: received)
        let r = try db.reportedIOB(site: siteA, from: dayStart, to: dayStart.addingTimeInterval(900))
        #expect(r.map(\.units) == [1.25, -0.4])
        #expect(r.map(\.at) == [dayStart, dayStart.addingTimeInterval(240)])
        #expect(r.last?.uploadedAt == dayStart.addingTimeInterval(300))
        #expect(try db.reportedIOB(site: siteB, from: dayStart, to: .distantFuture).isEmpty)
    }

    @Test func leadingValuesReadsOnlyNumbers() {
        #expect(LoopusDatabase.leadingValues("[1,2.5,-3]", 30) == [1, 2.5, -3])
        #expect(LoopusDatabase.leadingValues("[1,2.5,-3]", 2) == [1, 2.5])
        #expect(LoopusDatabase.leadingValues("[]", 30).isEmpty)
        #expect(LoopusDatabase.leadingValues("[1,null]", 30).isEmpty)
    }

    @Test func deviceSnapshotRoundTrip() throws {
        let db = try LoopusDatabase.inMemory()
        let records = try Fixture.records("nightscout-v3-devicestatus-page", .devicestatus)
        try db.ingest(site: siteA, collection: .devicestatus, records: [records[0]], receivedAt: received)
        let s = try #require(try db.latestDeviceSnapshot(site: siteA))
        #expect(s.hasLoop && s.hasPump)
        #expect(s.iob == -0.35)
        #expect(s.cob == 12.5)
        #expect(s.eventualGlucose == GlucoseValue(mgdL: 112))
        #expect(s.enactedRate == 0.4)
        #expect(s.enactedReceived == true)
        #expect(s.reservoir == 85.5)
        #expect(s.batteryPercent == 60)
        #expect(s.batteryVoltage == nil)
        #expect(s.suspended == false)
        #expect(s.pumpModel == "S1")

        try db.ingest(site: siteA, collection: .devicestatus, records: [records[1]], receivedAt: received)
        let failed = try #require(try db.latestDeviceSnapshot(site: siteA))
        #expect(failed.hasLoop && !failed.hasPump)
        #expect(failed.iob == nil && failed.cob == nil && failed.eventualGlucose == nil)
        #expect(failed.failureReason == "Synthetic failure")
    }

    /// Loop leaves the reservoir out above 50 U and when its reading is old (ADR 0018).
    @Test func reservoirIsFoundBehindUploadsWithoutIt() throws {
        let db = try LoopusDatabase.inMemory()
        func at(_ minute: Int) -> Date { dayStart.addingTimeInterval(Double(minute) * 60) }
        func status(_ id: String, _ minute: Int, pump: [String: JSONValue]?) -> NightscoutRecord {
            var o: [String: JSONValue] = ["identifier": .string(id), "created_at": .string(ISO8601DateFormatter().string(from: at(minute)))]
            if let pump { o["pump"] = .object(pump) }
            return NightscoutRecord(collection: .devicestatus, json: .object(o))
        }
        try db.ingest(site: siteA, collection: .devicestatus, records: [
            status("a", 0, pump: ["reservoir": .number(14)]),
            status("b", 5, pump: ["reservoir": .number(12)]),
            status("c", 10, pump: ["reservoir_display_override": .string("Signal Loss")]),
            status("d", 15, pump: nil),
        ], receivedAt: received)

        let pump = try #require(try db.latestPumpSnapshot(site: siteA))
        #expect(pump.sourceID == "c")
        #expect(pump.reservoir == nil)
        #expect(try db.latestReservoir(site: siteA, from: at(0)) == ReservoirReading(at: at(5), units: 12))
        #expect(try db.latestReservoir(site: siteA, from: at(6)) == nil)
        #expect(try db.latestReservoir(site: siteB, from: at(0)) == nil)

        let raw = try #require(try db.record(site: siteA, collection: .devicestatus, sourceID: "c"))
        #expect(try DeviceStatusDTO.decode(raw).get().pump?.message == "Signal Loss")
        #expect(try db.record(site: siteB, collection: .devicestatus, sourceID: "c") == nil)
    }

    @Test func sitesAreIsolated() throws {
        let db = try LoopusDatabase.inMemory()
        try db.ingest(site: siteA, collection: .entries, records: [entry("same-id", minute: 0, sgv: 100)], receivedAt: received)
        try db.ingest(site: siteB, collection: .entries, records: [entry("same-id", minute: 0, sgv: 200)], receivedAt: received)
        #expect(try db.latestGlucoseSample(site: siteA)?.glucose.mgdL == 100)
        #expect(try db.latestGlucoseSample(site: siteB)?.glucose.mgdL == 200)

        try db.save(SyncState(site: siteA, collection: .entries))
        try db.deleteAll(site: siteA)
        #expect(try db.latestGlucoseSample(site: siteA) == nil)
        #expect(try db.rawRecordCount(site: siteA, collection: .entries) == 0)
        #expect(try db.syncState(site: siteA, collection: .entries) == nil)
        #expect(try db.latestGlucoseSample(site: siteB)?.glucose.mgdL == 200)
    }

    @Test func checkpointIsSavedWithThePage() throws {
        let db = try LoopusDatabase.inMemory()
        var state = SyncState(site: siteA, collection: .entries)
        state.newestEventAt = dayStart
        state.backfillCursor = dayStart.addingTimeInterval(-86_400)
        state.lastSuccessAt = received
        state.lastError = nil
        try db.ingest(site: siteA, collection: .entries, records: [entry("e1", minute: 0, sgv: 100)], receivedAt: received, checkpoint: state)
        let loaded = try #require(try db.syncState(site: siteA, collection: .entries))
        #expect(loaded == state)
        #expect(try db.syncState(site: siteA, collection: .devicestatus) == nil)
    }

    @Test func siteIDNormalisesTheBaseURL() {
        let a = SiteID(baseURL: URL(string: "https://Example.test/ns/")!)
        #expect(a == siteA)
        #expect(a != SiteID(baseURL: URL(string: "https://example.test/other")!))
        #expect(a != SiteID(baseURL: URL(string: "https://example.test:8443/ns")!))
        #expect(!a.rawValue.contains("example"))
    }

    @Test func onDiskCacheIsExcludedFromBackupAndCanBeEmptied() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loopus-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try LoopusDatabase.open(directory: dir)
        try db.ingest(site: siteA, collection: .entries, records: [entry("e1", minute: 0, sgv: 100)], receivedAt: received)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("cache.sqlite").path))
        let values = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)

        try db.deleteEverything()
        #expect(try db.latestGlucoseSample(site: siteA) == nil)
        #expect(try db.rawRecordCount(site: siteA, collection: .entries) == 0)
    }
}
