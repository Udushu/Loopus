import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// `replay.context` v1, alternate uploads and outcome evidence (ADR 0017, PR 3). Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
private let utc = TimeZone(secondsFromGMT: 0)!

private func profile(_ name: String, start: Double?, basal: Double) -> TherapyProfile {
    TherapyProfile(name: name, startAt: start.map(at), timeZone: utc,
                   basal: [ScheduleEntry(startSeconds: 0, value: basal)],
                   targets: [ScheduleEntry(startSeconds: 0, value: TargetRange(low: GlucoseValue(mgdL: 100), high: GlucoseValue(mgdL: 110)))])
}

@Suite("Cycle replay: context (ADR 0017)")
struct ReplayContextJoinTests {
    /// RP11: the historical profile, never today's, and a late upload marked.
    @Test func rp11HistoricalProfileIsUsedAndALateUploadIsMarked() {
        let versions = ReplayContextJoin.ordered([
            ReplayProfileVersion(profile: profile("Today", start: 2000, basal: 1.4), uploadedAt: at(2000)),
            ReplayProfileVersion(profile: profile("Then", start: 0, basal: 0.8), uploadedAt: at(0)),
            // Started at 300 min, but uploaded only at 900 min.
            ReplayProfileVersion(profile: profile("Backdated", start: 300, basal: 0.9), uploadedAt: at(900)),
            ReplayProfileVersion(profile: profile("No start", start: nil, basal: 2), uploadedAt: at(0)),
        ])
        #expect(versions.map(\.profile.name) == ["Then", "Backdated", "Today"])

        let early = ReplayContextJoin.context(at: at(100), profiles: versions, log: .empty, treatmentsCovered: nil)
        #expect(early.profile?.name == "Then" && early.scheduledBasal == 0.8 && early.profileProvenance == .uploadedBefore)
        #expect(early.target?.low.mgdL == 100)

        let late = ReplayContextJoin.context(at: at(400), profiles: versions, log: .empty, treatmentsCovered: nil)
        #expect(late.profile?.name == "Backdated" && late.scheduledBasal == 0.9)
        #expect(late.profileProvenance == .uploadedAfter && late.profileUploadedAt == at(900))

        // Before the first known profile: unknown, not filled in from a later one.
        let before = ReplayContextJoin.context(at: at(-10), profiles: versions, log: .empty, treatmentsCovered: nil)
        #expect(before.profile == nil && before.scheduledBasal == nil && before.profileProvenance == nil)

        let unknownUpload = ReplayContextJoin.context(at: at(10), profiles: [ReplayProfileVersion(profile: profile("A", start: 0, basal: 1), uploadedAt: nil)],
                                                      log: .empty, treatmentsCovered: nil)
        #expect(unknownUpload.profileProvenance == .uploadTimeUnknown)
        // Within the clock tolerance it counts as uploaded before.
        let skew = ReplayContextJoin.context(at: at(10), profiles: [ReplayProfileVersion(profile: profile("A", start: 0, basal: 1), uploadedAt: at(10.5))],
                                             log: .empty, treatmentsCovered: nil)
        #expect(skew.profileProvenance == .uploadedBefore)
    }

    @Test func scheduledStepsFollowTheVersionInEffect() throws {
        let versions = ReplayContextJoin.ordered([
            ReplayProfileVersion(profile: profile("Then", start: 60, basal: 0.8), uploadedAt: at(60)),
            ReplayProfileVersion(profile: profile("Later", start: 180, basal: 1.2), uploadedAt: at(180)),
        ])
        let steps = ReplayContextJoin.scheduledSteps(versions, in: try #require(HalfOpenDateInterval(start: at(0), end: at(240))))
        #expect(steps.first?.start == at(60)) // nothing before the first version
        #expect(steps.contains { $0.rate == 0.8 && $0.end <= at(180) })
        #expect(steps.contains { $0.rate == 1.2 && $0.start >= at(180) })
    }

    /// RP12: a reported command and a logged temp basal at the same time stay two things; nothing is added up.
    @Test func rp12CommandAndLoggedTempBasalStayApart() throws {
        let log = TreatmentLog(
            tempBasals: [TempBasalRecord(id: "t1", start: at(-40), rate: 0.5, durationMinutes: 30),
                         TempBasalRecord(id: "t2", start: at(-5), rate: 1.3, durationMinutes: 30, amount: 0.65)],
            overrides: [OverrideRecord(id: "o1", start: at(-60), durationMinutes: nil, name: "Synthetic activity",
                                       targetLow: GlucoseValue(mgdL: 140), targetHigh: GlucoseValue(mgdL: 160)),
                        OverrideRecord(id: "o0", start: at(-300), durationMinutes: 60, name: "Ended", targetLow: nil, targetHigh: nil)]
        )
        let covered = HalfOpenDateInterval(start: at(-600), end: at(600))
        let context = ReplayContextJoin.context(at: at(0), profiles: [], log: log, treatmentsCovered: covered)
        #expect(context.loggedTempBasal?.id == "t2" && context.loggedTempBasal?.rate == 1.3)
        #expect(context.override?.id == "o1") // indefinite, still running
        #expect(context.treatmentsCovered)

        let upload = ReplayTelemetry(sourceID: "u", uploadedAt: at(0.5), device: "loop://synthetic-a", hasLoop: true, loopAt: at(0),
                                     enactedRate: 1.3, enactedDurationAsUploaded: 30, enactedAt: at(0))
        // The upload keeps its own command, with its duration as uploaded.
        #expect(upload.enactedRate == 1.3 && upload.enactedDurationAsUploaded == 30)
        #expect(context.loggedTempBasal?.amount == 0.65) // the logged amount, never the command times its duration

        // After t2 ended and with no download: no temp basal, and "none" cannot be said.
        let later = ReplayContextJoin.context(at: at(40), profiles: [], log: log, treatmentsCovered: nil)
        #expect(later.loggedTempBasal == nil && !later.treatmentsCovered)
    }

    @Test func otherUploadsAreComparedFieldByField() {
        let original = ReplayTelemetry(sourceID: "a", uploadedAt: at(0.5), device: "d", hasLoop: true, loopAt: at(0),
                                       iob: 1.2, iobAt: at(0), cob: 10, cobAt: at(0), enactedRate: 0.8, enactedAt: at(0),
                                       hasPump: true, suspended: false, forecast: .stored(spacingChecked: true))
        let same = ReplayTelemetry(sourceID: "b", uploadedAt: at(1.5), device: "d", hasLoop: true, loopAt: at(0),
                                   iob: 1.2, iobAt: at(0), cob: 10, cobAt: at(0), enactedRate: 0.8, enactedAt: at(0),
                                   hasPump: true, suspended: false, forecast: .stored(spacingChecked: true))
        #expect(ReplayContextJoin.differences(same, from: original).isEmpty)
        let other = ReplayTelemetry(sourceID: "c", uploadedAt: at(2), device: "d", hasLoop: true, loopAt: at(0),
                                    iob: -0.3, iobAt: at(0), cob: 10, cobAt: at(0), enactedRate: 0.8, enactedAt: at(0),
                                    failureReason: "Synthetic failure", hasPump: true, suspended: nil, forecast: .notStored)
        #expect(ReplayContextJoin.differences(other, from: original) == [.iob, .forecast, .failure, .pump])
    }
}

@Suite("Cycle replay: outcome evidence (ADR 0017)")
struct ReplayOutcomeEvidenceTests {
    private func sample(_ id: String, _ minutes: Double, _ mgdL: Double) -> GlucoseSample {
        GlucoseSample(id: id, measuredAt: at(minutes), glucose: GlucoseValue(mgdL: mgdL), trend: .flat, source: "synthetic-cgm")
    }

    @Test func measuredValuesNameTheirReadings() {
        // Readings at 0, 5, … but none at 15 exactly from 12; at 30 exactly; one lone reading 2 min after 60.
        let samples = [0.0, 5, 12, 17, 22, 27, 30, 35, 40].map { sample("r\($0)", $0, 100) } + [sample("lone", 62, 140)]
        let anchor = ReplayAnchor(sourceID: "c", anchorAt: at(0), uploadedAt: at(0.3), kind: .reportedCycle, sourceDiscriminator: "d")
        let forecast = ReplayForecast(sourceID: "c", startAt: at(0), interval: 300, valuesMgdL: Array(repeating: 110, count: 37),
                                      intervalIsAssumed: true)
        let o = ReplayOutcomeEvaluation.outcomes(anchor: anchor, forecast: forecast, samples: samples, now: at(400))
        #expect(o[0].measuredAt == [at(12), at(17)]) // between two readings
        #expect(o[1].measuredAt == [at(30)]) // on a reading
        #expect(o[2].measuredAt == [at(62)] && o[2].method == .nearestReading(at(62)))
        #expect(o[3].measuredAt.isEmpty && o[3].unavailable == .noReading)
    }
}
