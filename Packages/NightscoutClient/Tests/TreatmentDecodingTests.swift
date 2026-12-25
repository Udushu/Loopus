import Domain
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import NightscoutClient

@Suite("Treatment decoding (Loop shapes, expected; missing is never zero)")
struct TreatmentDecodingTests {
    private let dayStart = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z

    private func log() throws -> TreatmentLog {
        let records = try NightscoutAPI.resultArray(Fixture.json("nightscout-v3-treatments-page"))
            .map { NightscoutRecord(collection: .treatments, json: $0) }
        return TreatmentDecoding.log(records)
    }

    private func at(_ h: Int, _ m: Int) -> Date { dayStart.addingTimeInterval(Double(h * 3600 + m * 60)) }

    @Test func boluses() throws {
        let l = try log()
        #expect(l.boluses.map(\.id) == ["syn-tx-004", "syn-tx-001", "syn-tx-003", "syn-tx-005"])
        #expect(l.boluses.map(\.kind) == [.unknown, .manual, .automatic, .manual])
        #expect(l.boluses.map(\.units) == [0.6, 4.0, 0.35, 3.0])
        #expect(l.boluses[1].at == at(7, 8))
    }

    @Test func carbsIncludingMealBolus() throws {
        let l = try log()
        #expect(l.carbs.map(\.id) == ["syn-tx-002", "syn-tx-005"])
        #expect(l.carbs.map(\.grams) == [45, 35])
        #expect(l.carbs[0].absorptionMinutes == 180)
        #expect(l.carbs[1].absorptionMinutes == nil)
        // The time of saving is not the time of the carbs.
        #expect(l.carbs[0].enteredAt == at(7, 8).addingTimeInterval(-4))
        #expect(l.carbs[1].enteredAt == nil)
    }

    @Test func tempBasalsKeepZeroAndCancel() throws {
        let l = try log()
        #expect(l.tempBasals.map(\.rate) == [1.35, 0, 0.4])
        #expect(l.tempBasals.map(\.durationMinutes) == [30, 30, 0])
        #expect(l.tempBasals[0].plannedEnd == at(7, 35))
    }

    @Test func pumpEventsAndOverrides() throws {
        let l = try log()
        #expect(l.pumpEvents.map(\.kind) == [.suspend, .resume])
        #expect(l.overrides.count == 2)
        let exercise = l.overrides[0]
        #expect(exercise.name == "Exercise")
        #expect(exercise.end == at(11, 0))
        #expect(exercise.targetLow?.mgdL == 140)
        #expect(exercise.targetHigh?.mgdL == 150)
        #expect(exercise.isActive(at: at(10, 59)))
        #expect(!exercise.isActive(at: at(11, 0)))
        let indefinite = l.overrides[1]
        #expect(indefinite.durationMinutes == nil)
        #expect(indefinite.isActive(at: at(23, 0)))
        // No units given and values up to 30: read as mmol/L.
        #expect(abs((indefinite.targetLow?.mmolL ?? 0) - 7.0) < 1e-9)
    }

    @Test func skipsNotesMissingAmountsStringsNoTimeAndZero() throws {
        let l = try log()
        let ids = Set(l.boluses.map(\.id) + l.carbs.map(\.id))
        for skipped in ["syn-tx-013", "syn-tx-014", "syn-tx-015", "syn-tx-016", "syn-tx-017"] {
            #expect(!ids.contains(skipped), "\(skipped) must not give an event")
        }
    }

    private func record(_ id: String, _ type: String, _ fields: [String: JSONValue], modified: Double? = nil) -> NightscoutRecord {
        var o = fields
        o["identifier"] = .string(id)
        o["eventType"] = .string(type)
        o["created_at"] = .string("2026-01-01T01:00:00Z")
        if let modified { o["srvModified"] = .number(modified) }
        return NightscoutRecord(collection: .treatments, json: .object(o))
    }

    @Test func loopSuspendIsATempBasalWithAReason() {
        let l = TreatmentDecoding.log([
            record("a", "Temp Basal", ["rate": .number(0), "absolute": .number(0), "duration": .number(25), "reason": .string("suspend")]),
            record("b", "Temp Basal", ["reason": .string("suspend")]),
        ])
        #expect(l.tempBasals.map(\.isSuspend) == [true, true])
        #expect(l.tempBasals.map(\.durationMinutes) == [25, 0])
    }

    /// Golden I03 (spec §7).
    @Test func sameDoseInTwoRecordsCountsOnce() {
        let sync = JSONValue.string("syn-sync")
        let l = TreatmentDecoding.log([
            record("a", "Correction Bolus", ["insulin": .number(2), "programmed": .number(3), "syncIdentifier": sync], modified: 2_000),
            record("b", "Correction Bolus", ["insulin": .number(3), "programmed": .number(3), "syncIdentifier": sync], modified: 1_000),
            // Same time and amount without a common ID: a different bolus.
            record("c", "Correction Bolus", ["insulin": .number(2)]),
            // Only a recommendation: no dose.
            record("d", "Note", ["recommendedBolus": .number(4)]),
        ])
        #expect(l.boluses.map(\.id) == ["a", "c"])
        #expect(l.boluses.reduce(0) { $0 + $1.units } == 4)
        #expect(l.boluses[0].stoppedEarly)
        #expect(l.unquantifiedBoluses.isEmpty)
    }

    @Test func bolusWithoutAnAmountIsUnknownNotZero() throws {
        #expect(try log().unquantifiedBoluses.map(\.id) == ["syn-tx-014", "syn-tx-015"])
        let zero = TreatmentDecoding.log([record("z", "Correction Bolus", ["insulin": .number(0), "programmed": .number(1)])])
        #expect(zero.unquantifiedBoluses.isEmpty && zero.boluses.isEmpty)
    }

    /// Golden I05 (spec §7): IOB is a device status value and never becomes a dose.
    @Test func iobIsNeverADose() {
        let l = TreatmentDecoding.log([record("i", "Note", ["iob": .number(-0.4)])])
        #expect(l.boluses.isEmpty && l.unquantifiedBoluses.isEmpty && l.tempBasals.isEmpty)
    }

    @Test func loggedEventsKeepTheKindButNeverTheText() {
        let secret = JSONValue.string("private words")
        let l = TreatmentDecoding.log([
            record("a", "Sensor Start", ["notes": secret]),
            record("b", "Site Change", ["notes": secret]),
            record("c", "Exercise", ["notes": secret, "duration": .number(30)]),
            record("d", "Note", ["notes": secret]),
            record("e", "Something else", ["notes": secret]),
            // A note with carbs is a carb entry.
            record("f", "Note", ["carbs": .number(10)]),
        ])
        #expect(l.events.map(\.kind) == [.sensorChange, .siteChange, .exercise, .note])
        #expect(l.carbs.map(\.id) == ["f"])
        #expect(!String(describing: l).contains("private words"))
    }

    @Test func siteChangesAreReadWithoutTheRest() {
        let changes = TreatmentDecoding.siteChanges([
            record("a", "Temp Basal", ["rate": .number(1), "duration": .number(30)]),
            record("b", "Site Change", ["notes": .string("Pod Change (Omnipod 5)")]),
            record("c", "Sensor Start", [:]),
        ])
        #expect(changes.map(\.id) == ["b"])
        #expect(changes.map(\.kind) == [.siteChange])
    }

    @Test func shapeSummaryHoldsCountsOnly() throws {
        let treatments = try NightscoutAPI.resultArray(Fixture.json("nightscout-v3-treatments-page"))
            .map { NightscoutRecord(collection: .treatments, json: $0) }
        let profiles = try NightscoutAPI.resultArray(Fixture.json("nightscout-v3-profile-page"))
            .map { NightscoutRecord(collection: .profile, json: $0) }
        let s = TreatmentShapeSummary(treatments: treatments, profiles: profiles)
        #expect(s.eventTypes.first { $0.name == "Temp Basal" }?.present == 3)
        let bolus = try #require(s.groups.first { $0.title == "Boluses" })
        #expect(bolus.total == 7)
        #expect(bolus.rows.first { $0.name == "insulin, number" }?.present == 5)
        #expect(s.groups.first { $0.title == "Carbs" }?.rows.map(\.present) == [1, 1])
        let insulin = try #require(s.groups.first { $0.title == "Insulin type of boluses" })
        #expect(insulin.rows.map(\.name) == ["not reported", "Fiasp"])
        #expect(insulin.rows.map(\.present) == [6, 1])
        #expect(s.groups.first { $0.title == "Profiles" }?.rows.first { $0.name == "readable" }?.present == 3)
        #expect(!String(describing: s).contains("syn-"))
    }

    @Test func deletedRecordGivesNothing() {
        let json: JSONValue = .object([
            "identifier": .string("syn-del"), "eventType": .string("Correction Bolus"),
            "created_at": .string("2026-01-01T01:00:00Z"), "insulin": .number(1), "isValid": .bool(false),
        ])
        #expect(TreatmentDecoding.events(NightscoutRecord(collection: .treatments, json: json)).isEmpty)
    }
}
