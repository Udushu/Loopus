import AnalyticsCore
import Domain
import Foundation
import GRDB
import NightscoutClient
import Testing
@testable import Persistence

// Cycle replay reads (ADR 0017). Synthetic fixture `nightscout-v3-devicestatus-replay` only.

private func replayRecords() throws -> [NightscoutRecord] {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // Persistence
        .deletingLastPathComponent() // repository
    let data = try Data(contentsOf: root.appendingPathComponent("Tests/Fixtures/nightscout-v3-devicestatus-replay.json"))
    let array = try #require(try JSONValue.parse(data)["result"]?.arrayValue)
    return array.map { NightscoutRecord(collection: .devicestatus, json: $0) }
}

private let siteA = SiteID(baseURL: URL(string: "https://example.test/ns")!)
private let siteB = SiteID(baseURL: URL(string: "https://other.example.test")!)
private let received = Date(timeIntervalSince1970: 1_767_300_000)
private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
private func sec(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }
private let hour = HalfOpenDateInterval(start: t0, end: at(60))!

@Suite("Cycle replay reads (GRDB)")
struct ReplayTelemetryTests {
    private func loaded() throws -> LoopusDatabase {
        let db = try LoopusDatabase.inMemory()
        try db.ingest(site: siteA, collection: .devicestatus, records: replayRecords(), receivedAt: received)
        return db
    }

    private func window(_ db: LoopusDatabase, site: SiteID = siteA) throws -> ReplayWindow {
        let read = ReplayBuilder.uploadInterval(for: hour)
        let page = try db.replayTelemetry(site: site, uploadedFrom: read.start, to: read.end)
        #expect(!page.isTruncated)
        return ReplayBuilder.window(uploads: page.telemetry, in: hour)
    }

    @Test func everyUploadIsReadInUploadOrderWithoutForecastValues() throws {
        let page = try loaded().replayTelemetry(site: siteA, uploadedFrom: t0, to: at(60))
        #expect(page.telemetry.map(\.sourceID) == [
            "syn-rp-001", "syn-rp-004", "syn-rp-002", "syn-rp-003", "syn-rp-005", "syn-rp-006",
            "syn-rp-007", "syn-rp-008", "syn-rp-009", "syn-rp-010", "syn-rp-011",
        ])
        let byID = Dictionary(uniqueKeysWithValues: page.telemetry.map { ($0.sourceID, $0) })
        #expect(byID["syn-rp-001"]?.forecast == .stored(spacingChecked: true))
        #expect(byID["syn-rp-007"]?.forecast == .notStored) // failure without forecast
        #expect(byID["syn-rp-010"]?.hasLoop == false) // device-only record kept
    }

    @Test func fixtureGivesTheExpectedAnchors() throws {
        let w = try window(loaded())
        #expect(w.cycles.map(\.anchor.sourceID) == [
            "syn-rp-001", "syn-rp-004", "syn-rp-005", "syn-rp-006", "syn-rp-007", "syn-rp-008", "syn-rp-009", "syn-rp-011",
        ])
        #expect(w.reportedCycleCount == 6)
        #expect(w.deviceOnly.map(\.sourceID) == ["syn-rp-010"])

        // RP01: one cycle, three uploads, the earliest is the original.
        let first = w.cycles[0]
        #expect(first.anchor.kind == .reportedCycle && first.anchor.anchorAt == at(5))
        #expect(first.alternates.map(\.sourceID) == ["syn-rp-002", "syn-rp-003"])
        #expect(first.flags == [.timestampSharedWithOtherSource])
        // RP02: the other device at the same time, and two uploads without a device.
        #expect(w.cycles[1].anchor.sourceDiscriminator == "loop://synthetic-phone-b")
        #expect(w.cycles[2].flags.contains(.sourceNotReported) && w.cycles[3].flags.contains(.sourceNotReported))
        // RP03: no cycle time.
        #expect(w.cycles[4].anchor.kind == .uploadOnly && w.cycles[4].anchor.anchorAt == sec(910))
        // Stale repeat with a new failure: at its upload time.
        #expect(w.cycles[5].flags == [.repeatsEarlierCycleTime] && w.cycles[5].repeatedCycleAt == at(5))
        // COB timed after the cycle.
        let last = w.cycles[7]
        #expect(last.original.cobTime == ReplayFieldTime(at: at(31.5), basis: .reported))
        #expect(last.original.cobTime?.isAfter(last.anchor.anchorAt) == true)
    }

    @Test func rp04MissingStaysMissingAndNegativeStaysNegative() throws {
        let w = try window(loaded())
        let first = w.cycles[0].original
        #expect(first.iob == -0.4)
        #expect(first.cob == nil)
        #expect(first.suspended == false)
        #expect(first.enactedRate == 0.6)
        #expect(first.enactedDurationAsUploaded == 30) // never converted
        #expect(first.enactedReceived == true)
        #expect(first.enactedBolusVolume == 0.2)
        let noSuspendFlag = try #require(w.cycles.first { $0.id == "syn-rp-009" }?.original)
        #expect(noSuspendFlag.hasPump && noSuspendFlag.suspended == nil && noSuspendFlag.bolusing == nil)
        #expect(w.cycles[2].original.iobTime?.basis == .uploadTimeFallback)
    }

    @Test func rp06RejectedForecastIsNotStoredAndAStoredOneKeepsItsStart() throws {
        let db = try loaded()
        let w = try window(db)
        #expect(w.cycles.first { $0.id == "syn-rp-009" }?.original.forecast == .notStored)
        #expect(try db.prediction(site: siteA, snapshotID: "syn-rp-009") == nil)
        #expect(try db.latestDeviceSnapshot(site: siteA)?.sourceID == "syn-rp-011")

        // RP05: the forecast starts a minute after the cycle and is read from its own start.
        let stored = try #require(try db.prediction(site: siteA, snapshotID: "syn-rp-011"))
        let f = try ReplayBuilder.forecast(sourceID: stored.snapshotID, startAt: stored.startAt, interval: stored.interval,
                                           valuesMgdL: stored.valuesMgdL, intervalIsAssumed: true).get()
        #expect(f.startAt == at(31))
        #expect(f.value(at: at(46)) == 157)
        #expect(f.value(at: at(30)) == nil)
    }

    @Test func forecastsCachedByAnOlderParserAreMarked() throws {
        let db = try loaded()
        try db.writer.write { try $0.execute(sql: "UPDATE rawRecord SET schemaVersion = 1 WHERE sourceID = 'syn-rp-011'") }
        let page = try db.replayTelemetry(site: siteA, uploadedFrom: t0, to: at(60))
        #expect(page.telemetry.first { $0.sourceID == "syn-rp-011" }?.forecast == .stored(spacingChecked: false))
        #expect(page.telemetry.first { $0.sourceID == "syn-rp-001" }?.forecast == .stored(spacingChecked: true))
    }

    @Test func readIsHalfOpenAndBounded() throws {
        let db = try loaded()
        let exact = try db.replayTelemetry(site: siteA, uploadedFrom: sec(320), to: sec(1820))
        #expect(exact.telemetry.first?.sourceID == "syn-rp-001") // start included
        #expect(!exact.telemetry.contains { $0.sourceID == "syn-rp-011" }) // end excluded
        let limited = try db.replayTelemetry(site: siteA, uploadedFrom: t0, to: at(60), limit: 3)
        #expect(limited.telemetry.map(\.sourceID) == ["syn-rp-001", "syn-rp-004", "syn-rp-002"])
        #expect(limited.isTruncated)
    }

    @Test func rp14SitesWithTheSameRecordIDsStayApart() throws {
        let db = try loaded()
        let other = NightscoutRecord(collection: .devicestatus, json: .object([
            "identifier": .string("syn-rp-001"),
            "created_at": .string("2026-01-01T00:40:00Z"),
            "device": .string("loop://synthetic-phone-other"),
            "loop": .object(["timestamp": .string("2026-01-01T00:40:00Z"), "iob": .object(["iob": .number(2)])]),
        ]))
        try db.ingest(site: siteB, collection: .devicestatus, records: [other], receivedAt: received)
        let a = try window(db, site: siteA)
        let b = try window(db, site: siteB)
        #expect(a.cycles.count == 8)
        #expect(b.cycles.map(\.anchor.anchorAt) == [at(40)])
        #expect(b.cycles[0].original.forecast == .notStored)
        #expect(a.cycles[0].original.iob == -0.4)

        try db.deleteAll(site: siteA)
        #expect(try window(db, site: siteA).cycles.isEmpty)
        #expect(try window(db, site: siteB).cycles.count == 1)
    }
}
