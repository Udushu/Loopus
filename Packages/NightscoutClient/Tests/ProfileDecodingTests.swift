import Domain
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import NightscoutClient

@Suite("Profile decoding (Loop shapes, expected)")
struct ProfileDecodingTests {
    private let dayStart = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z

    private func records() throws -> [NightscoutRecord] {
        try NightscoutAPI.resultArray(Fixture.json("nightscout-v3-profile-page"))
            .map { NightscoutRecord(collection: .profile, json: $0) }
    }

    private func at(_ h: Int, _ m: Int = 0) -> Date { dayStart.addingTimeInterval(Double(h * 3600 + m * 60)) }

    /// Cycle replay (ADR 0017): each profile keeps the time the server received it, apart from its start.
    @Test func versionsKeepTheirUploadTime() throws {
        let versions = ProfileDecoding.versions(try records())
        #expect(versions.count == 3) // the one without a store is left out, as in `history`
        #expect(versions.first { $0.profile.name == "Default" }?.uploadedAt == Date(timeIntervalSince1970: 1_766_217_600))
        let late = try JSONValue.parse(Data("""
        {"identifier": "syn-p-late", "created_at": "2026-01-02T08:00:00.000Z", "srvCreated": 1767345000000,
         "startDate": "2026-01-01T06:00:00.000Z", "defaultProfile": "Later",
         "store": {"Later": {"basal": [{"time": "00:00", "timeAsSeconds": 0, "value": 0.7}], "units": "mg/dl"}}}
        """.utf8))
        let version = try #require(ProfileDecoding.versions([NightscoutRecord(collection: .profile, json: late)]).first)
        #expect(version.profile.startAt == at(6))
        #expect(version.uploadedAt == Date(timeIntervalSince1970: 1_767_345_000)) // srvCreated first
    }

    @Test func activeProfileIsNewestNotInTheFuture() throws {
        let p = try #require(ProfileDecoding.active(try records(), now: dayStart))
        #expect(p.name == "Synthetic school")
        #expect(p.timeZone?.secondsFromGMT() == 0) // Linux reports "UTC" as "GMT"
        let older = try #require(ProfileDecoding.active(try records(), now: Date(timeIntervalSince1970: 1_766_664_000))) // 2025-12-25
        #expect(older.name == "Default")
        #expect(older.target(at: dayStart)?.low.mgdL == 100)
    }

    @Test func basalScheduleUsesTimeAsSecondsOrClockTime() throws {
        let p = try #require(ProfileDecoding.active(try records(), now: dayStart))
        #expect(p.scheduledBasal(at: at(5)) == 0.8)
        #expect(p.scheduledBasal(at: at(6)) == 1.05)
        #expect(p.scheduledBasal(at: at(13)) == 0.9)
        // A scheduled zero is a real value.
        #expect(p.scheduledBasal(at: at(23)) == 0)
        #expect(p.nextBasalChange(after: at(5)) == at(6))
        #expect(p.nextBasalChange(after: at(23)) == at(24))
    }

    @Test func targetsPairLowAndHighInMmol() throws {
        let p = try #require(ProfileDecoding.active(try records(), now: dayStart))
        let night = try #require(p.target(at: at(3)))
        #expect(night.label(in: .mmolL) == "5.5–6.1")
        let day = try #require(p.target(at: at(8)))
        #expect(day.label(in: .mmolL) == "5.0–5.6")
        #expect(abs(day.low.mgdL - 5.0 * GlucoseConversion.mgdLPerMmolL) < 1e-9)
    }

    @Test func historyKeepsEachVersionInItsTime() throws {
        let h = ProfileDecoding.history(try records())
        #expect(h.versions.map(\.name) == ["Default", "Synthetic school", "Future"])
        #expect(h.version(at: Date(timeIntervalSince1970: 1_766_664_000))?.name == "Default")
        #expect(h.version(at: Date(timeIntervalSince1970: 1_700_000_000)) == nil)
    }

    @Test func loopWritesFixedOffsetZones() {
        #expect(ProfileDecoding.timeZone("ETC/GMT+5")?.secondsFromGMT() == -5 * 3600)
        #expect(ProfileDecoding.timeZone("ETC/GMT-2")?.secondsFromGMT() == 2 * 3600)
        #expect(ProfileDecoding.timeZone("ETC/GMT+0")?.secondsFromGMT() == 0)
        #expect(ProfileDecoding.timeZone("ETC/GMT+99") == nil)
        #expect(ProfileDecoding.timeZone("America/New_York") != nil)
    }

    @Test func sensitivityAndCarbRatioKeepTheirUnits() throws {
        let p = try #require(ProfileDecoding.active(try records(), now: dayStart))
        #expect(p.sensitivities.count == 1)
        #expect(abs((p.sensitivities.first?.value.mmolL ?? 0) - 3.0) < 1e-9)
        #expect(p.carbRatios.map(\.value) == [12, 14])
        #expect(p.carbRatios.map(\.startSeconds) == [0, 39_600])
        // Not uploaded: empty, never zero.
        let older = try #require(ProfileDecoding.active(try records(), now: Date(timeIntervalSince1970: 1_766_664_000)))
        #expect(older.sensitivities.isEmpty && older.carbRatios.isEmpty)
    }

    @Test func recordWithoutStoreGivesNothing() throws {
        let missing = try records().first { $0.sourceID == "syn-p-004" }
        #expect(ProfileDecoding.profile(try #require(missing)) == nil)
    }
}
