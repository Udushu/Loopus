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

    @Test func deletedRecordGivesNothing() {
        let json: JSONValue = .object([
            "identifier": .string("syn-del"), "eventType": .string("Correction Bolus"),
            "created_at": .string("2026-01-01T01:00:00Z"), "insulin": .number(1), "isValid": .bool(false),
        ])
        #expect(TreatmentDecoding.events(NightscoutRecord(collection: .treatments, json: json)).isEmpty)
    }
}
