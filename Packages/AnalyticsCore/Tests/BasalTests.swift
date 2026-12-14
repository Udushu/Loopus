import Foundation
import Testing
@testable import AnalyticsCore
import Domain

private let day = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(_ h: Int, _ m: Int = 0) -> Date { day.addingTimeInterval(Double(h * 3600 + m * 60)) }

private let profile = TherapyProfile(
    name: "Synthetic", startAt: nil, timeZone: TimeZone(identifier: "UTC"),
    basal: [ScheduleEntry(startSeconds: 0, value: 0.8), ScheduleEntry(startSeconds: 6 * 3600, value: 1.0)],
    targets: [ScheduleEntry(startSeconds: 0, value: TargetRange(low: GlucoseValue(mgdL: 100), high: GlucoseValue(mgdL: 110)))]
)

private func temp(_ id: String, _ h: Int, _ m: Int, rate: Double, minutes: Double = 30) -> TempBasalRecord {
    TempBasalRecord(id: id, start: at(h, m), rate: rate, durationMinutes: minutes)
}

@Suite("Basal timeline and Loop target (ADR 0006, descriptive)")
struct BasalTests {
    @Test func tempEndsAtNextTempCancelOrSuspend() {
        let log = TreatmentLog(
            tempBasals: [temp("a", 7, 0, rate: 1.4), temp("b", 7, 10, rate: 0), temp("c", 7, 20, rate: 0.5, minutes: 0),
                         temp("d", 7, 30, rate: 2.0)],
            pumpEvents: [PumpEvent(id: "s", at: at(7, 45), kind: .suspend), PumpEvent(id: "r", at: at(8, 0), kind: .resume)]
        )
        let steps = BasalTimeline.tempSteps(log, from: at(0), to: at(12))
        #expect(steps.map(\.rate) == [1.4, 0, 2.0])
        #expect(steps.map(\.start) == [at(7, 0), at(7, 10), at(7, 30)])
        #expect(steps.map(\.end) == [at(7, 10), at(7, 20), at(7, 45)])
        #expect(BasalTimeline.suspensions(log) == [BasalTimeline.Suspension(start: at(7, 45), end: at(8, 0))])
    }

    @Test func stepsAreClippedToTheWindow() {
        let log = TreatmentLog(tempBasals: [temp("a", 7, 0, rate: 1.4)])
        let steps = BasalTimeline.tempSteps(log, from: at(7, 10), to: at(7, 20))
        #expect(steps == [BasalTimeline.Step(start: at(7, 10), end: at(7, 20), rate: 1.4)])
    }

    @Test func stateHasPriorities() {
        let log = TreatmentLog(
            tempBasals: [temp("a", 7, 0, rate: 1.4)],
            pumpEvents: [PumpEvent(id: "s", at: at(9, 0), kind: .suspend)]
        )
        #expect(BasalTimeline.state(at: at(7, 5), log: log, profile: profile)
                == .temp(rate: 1.4, start: at(7, 0), endsAt: at(7, 30), scheduled: 1.0))
        #expect(BasalTimeline.state(at: at(8), log: log, profile: profile) == .scheduled(rate: 1.0, profileName: "Synthetic"))
        #expect(BasalTimeline.state(at: at(10), log: log, profile: profile) == .suspended(since: at(9)))
        #expect(BasalTimeline.state(at: at(8), log: .empty, profile: nil) == .unknown)
        // A temp basal without a profile still shows, with no scheduled rate.
        #expect(BasalTimeline.state(at: at(7, 5), log: log, profile: nil)
                == .temp(rate: 1.4, start: at(7, 0), endsAt: at(7, 30), scheduled: nil))
    }

    @Test func scheduledStepsFollowTheProfileClock() {
        let steps = BasalTimeline.scheduledSteps(profile, from: at(4), to: at(30))
        #expect(steps.map(\.rate) == [0.8, 1.0, 0.8])
        #expect(steps.map(\.start) == [at(4), at(6), at(24)])
        #expect(steps[1].end == at(24))
        #expect(steps.last?.end == at(30))
        #expect(BasalTimeline.scheduledSteps(nil, from: at(0), to: at(1)).isEmpty)
    }

    @Test func loopTargetPrefersActiveOverride() {
        let exercise = OverrideRecord(id: "o", start: at(9), durationMinutes: 60, name: "Exercise",
                                      targetLow: GlucoseValue(mgdL: 140), targetHigh: GlucoseValue(mgdL: 150))
        let log = TreatmentLog(overrides: [exercise])
        let scheduled = TargetRange(low: GlucoseValue(mgdL: 100), high: GlucoseValue(mgdL: 110))
        #expect(LoopTarget.at(at(9, 30), log: log, profile: profile)
                == .override(name: "Exercise", range: TargetRange(low: GlucoseValue(mgdL: 140), high: GlucoseValue(mgdL: 150)),
                             endsAt: at(10), scheduled: scheduled))
        #expect(LoopTarget.at(at(10), log: log, profile: profile) == .profile(scheduled, profileName: "Synthetic"))
        #expect(LoopTarget.at(at(10), log: log, profile: nil) == .unknown)
    }

    @Test func laterOverrideReplacesIndefiniteOne() {
        let first = OverrideRecord(id: "1", start: at(8), durationMinutes: nil, name: "Indefinite", targetLow: nil, targetHigh: nil)
        let second = OverrideRecord(id: "2", start: at(9), durationMinutes: 30, name: "Short", targetLow: nil, targetHigh: nil)
        let log = TreatmentLog(overrides: [first, second])
        #expect(LoopTarget.at(at(8, 30), log: log, profile: nil) == .override(name: "Indefinite", range: nil, endsAt: nil, scheduled: nil))
        #expect(LoopTarget.at(at(9, 10), log: log, profile: nil) == .override(name: "Short", range: nil, endsAt: at(9, 30), scheduled: nil))
        // After the later override ends, the earlier one does not come back.
        #expect(LoopTarget.at(at(10), log: log, profile: nil) == .unknown)
    }
}
