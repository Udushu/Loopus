import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// Golden tests for spec §7 (I01–I05, T01, T02) and the rules of ADR 0008. Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(_ minute: Double, from base: Date = t0) -> Date { base.addingTimeInterval(minute * 60) }
private func span(_ a: Date, _ b: Date) -> HalfOpenDateInterval { HalfOpenDateInterval(start: a, end: b)! }
private func near(_ a: Double?, _ b: Double, _ tol: Double = 1e-9) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tol
}

private func calendar(_ id: String = "UTC") -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: id)!
    return c
}

private func profile(_ rate: Double, from start: Date = at(-100_000), zone: String = "UTC") -> TherapyProfile {
    TherapyProfile(name: "Synthetic", startAt: start, timeZone: TimeZone(identifier: zone),
                   basal: [ScheduleEntry(startSeconds: 0, value: rate)], targets: [])
}

/// Loop activity every 5 minutes from `a` through `b`.
private func activity(_ a: Date, _ b: Date) -> [LoopActivity] {
    Array(stride(from: a.timeIntervalSince1970, through: b.timeIntervalSince1970, by: 300))
        .map { LoopActivity(at: Date(timeIntervalSince1970: $0)) }
}

private func inputs(_ log: TreatmentLog, rate: Double? = 1, _ window: HalfOpenDateInterval, activity signs: [LoopActivity]? = nil) -> InsulinInputs {
    InsulinInputs(log: log, profiles: ProfileHistory(rate.map { [profile($0)] } ?? []),
                  activity: signs ?? activity(window.start, window.end),
                  covered: span(window.start.addingTimeInterval(-86_400), window.end.addingTimeInterval(86_400)))
}

private func temp(_ id: String, _ minute: Double, rate: Double, minutes: Double, amount: Double? = nil, suspend: Bool = false) -> TempBasalRecord {
    TempBasalRecord(id: id, start: at(minute), rate: rate, durationMinutes: minutes, amount: amount, isSuspend: suspend)
}

private func tally(_ i: InsulinInputs, _ window: HalfOpenDateInterval) -> InsulinTally {
    InsulinReport(inputs: i, interval: window, calendar: calendar()).period
}

@Suite("Golden insulin accounting (spec §7)")
struct GoldenInsulinTests {
    private let hour = span(t0, at(60))

    @Test func i01TempReplacesSchedule() {
        let log = TreatmentLog(tempBasals: [temp("a", 15, rate: 2, minutes: 30)])
        let t = tally(inputs(log, hour), hour)
        #expect(near(t.basalUnits, 1.5))
        #expect(near(t.matchedScheduled, 1.0))
        #expect(near(t.netBasalDeviation, 0.5))
        #expect(near(t.basalReported, 1.0))
        #expect(near(t.basalEstimated, 0.5))
        #expect(near(t.basalCoveragePercent, 100))
    }

    @Test func i02ReplacementTruncates() {
        let log = TreatmentLog(tempBasals: [temp("a", 0, rate: 2, minutes: 30), temp("b", 15, rate: 0, minutes: 30)])
        let t = tally(inputs(log, hour), hour)
        #expect(near(t.basalUnits, 0.75))
        #expect(near(t.tempTime, 45 * 60))
    }

    @Test func i04UnknownIsASubtotalNotZero() throws {
        let day = span(t0, at(1440))
        let log = TreatmentLog(boluses: [BolusRecord(id: "b", at: at(60), units: 2, kind: .manual)],
                               tempBasals: [temp("a", 0, rate: 1, minutes: 60)],
                               unquantifiedBoluses: [UnquantifiedBolus(id: "c", at: at(90))])
        let r = InsulinReport(inputs: inputs(log, rate: nil, day), interval: day, calendar: calendar())
        let d = try #require(r.days.first)
        #expect(d.total == nil)
        #expect(near(d.knownSubtotal, 3))
        #expect(d.incomplete == [.basalUnknown(82_800.0), .bolusAmountUnknown(1)])
        #expect(r.averageTotal == nil)
        #expect(r.completeDayCount == 0)
        #expect(near(r.bolusAmountPercent, 50))
        // Nothing known at all: no subtotal either.
        let empty = InsulinReport(inputs: InsulinInputs(log: .empty, profiles: .empty, activity: [], covered: nil),
                                  interval: day, calendar: calendar())
        #expect(empty.days[0].knownSubtotal == nil)
        #expect(empty.days[0].incomplete.contains(.notDownloaded))
        #expect(empty.hours.allSatisfy { $0.total == nil && $0.hoursCounted == 0 })
    }

    @Test func t01DSTDaysUseElapsedTime() {
        let c = calendar("America/New_York")
        // 2026-03-08 has 23 h and 2026-11-01 has 25 h.
        for (noon, hours) in [(1_772_982_000.0, 23.0), (1_793_552_400.0, 25.0)] {
            let start = c.startOfDay(for: Date(timeIntervalSince1970: noon))
            let day = span(start, c.date(byAdding: .day, value: 1, to: start)!)
            let r = InsulinReport(inputs: inputs(.empty, day), interval: day, calendar: c)
            #expect(r.days.count == 1)
            #expect(near(r.days[0].total, hours, 1e-6))
            #expect(near(r.hours.compactMap(\.basal).reduce(0, +), hours == 23 ? 23 : 24, 1e-6))
        }
    }

    @Test func t02EventAtTheEndBelongsToTheNextDay() {
        let two = span(t0, at(2880))
        let log = TreatmentLog(boluses: [BolusRecord(id: "a", at: at(1440), units: 1, kind: .manual),
                                         BolusRecord(id: "b", at: at(2880), units: 9, kind: .manual)])
        let r = InsulinReport(inputs: inputs(log, two), interval: two, calendar: calendar())
        #expect(r.days.map { $0.tally.bolusUnits } == [0, 1])
    }
}

@Suite("Basal reconstruction (ADR 0008)")
struct BasalReconstructionTests {
    private let hour = span(t0, at(60))

    @Test func suspensionIsZeroOnlyForItsReportedTime() {
        let log = TreatmentLog(tempBasals: [temp("s", 10, rate: 0, minutes: 20, suspend: true)])
        let t = tally(inputs(log, hour), hour)
        #expect(near(t.suspendedTime, 20 * 60))
        #expect(near(t.basalUnits, 40.0 / 60))
        #expect(t.unknownTime == 0)
    }

    @Test func suspensionWithoutAnEndIsUnknown() {
        let open = temp("s", 10, rate: 0, minutes: 0, suspend: true)
        let log = TreatmentLog(tempBasals: [open, temp("a", 40, rate: 1, minutes: 20)])
        #expect(BasalTimeline.suspensions(log) == [BasalTimeline.Suspension(start: at(10), end: at(40), endIsReported: false)])
        let t = tally(inputs(log, hour), hour)
        #expect(t.suspendedTime == 0)
        #expect(near(t.unknownTime, 30 * 60))
        // With no later sign it stays open.
        #expect(BasalTimeline.suspensions(TreatmentLog(tempBasals: [open])).first?.end == nil)
        #expect(near(tally(inputs(TreatmentLog(tempBasals: [open]), hour), hour).unknownTime, 50 * 60))
    }

    @Test func suspendRecordEndsTheTempBeforeAndShowsOnLive() {
        let log = TreatmentLog(tempBasals: [temp("a", 0, rate: 2, minutes: 30), temp("s", 10, rate: 0, minutes: 30, suspend: true)])
        #expect(BasalTimeline.tempSteps(log, from: t0, to: at(60)) == [BasalTimeline.Step(start: t0, end: at(10), rate: 2)])
        #expect(BasalTimeline.state(at: at(20), log: log, profile: profile(1)) == .suspended(since: at(10)))
        #expect(BasalTimeline.state(at: at(45), log: log, profile: profile(1)) == .scheduled(rate: 1, profileName: "Synthetic"))
    }

    @Test func reportedAmountIsUsedOnlyWhenTheRecordRanToItsEnd() {
        let whole = TreatmentLog(tempBasals: [temp("a", 0, rate: 1, minutes: 30, amount: 0.45)])
        #expect(near(tally(inputs(whole, rate: nil, hour), hour).basalReported, 0.45))
        let cut = TreatmentLog(tempBasals: [temp("a", 0, rate: 1, minutes: 30, amount: 0.45), temp("b", 15, rate: 0, minutes: 45)])
        #expect(near(tally(inputs(cut, rate: nil, hour), hour).basalReported, 0.25))
        // More than the rate can give is not believed.
        let odd = TreatmentLog(tempBasals: [temp("a", 0, rate: 1, minutes: 30, amount: 5)])
        #expect(near(tally(inputs(odd, rate: nil, hour), hour).basalReported, 0.5))
        // A window edge takes its share of the amount.
        let half = span(at(15), at(60))
        #expect(near(tally(inputs(whole, rate: nil, half), half).basalReported, 0.225))
    }

    @Test func scheduleNeedsNearbyLoopActivity() {
        let signs = [0.0, 30, 61].map { LoopActivity(at: at($0)) }
        let t = tally(inputs(.empty, hour, activity: signs), hour)
        #expect(near(t.scheduledTime, 30 * 60))
        #expect(near(t.unknownTime, 30 * 60))
        let suspended = [LoopActivity(at: t0), LoopActivity(at: at(20), isSuspended: true), LoopActivity(at: at(40)), LoopActivity(at: at(60))]
        #expect(near(tally(inputs(.empty, hour, activity: suspended), hour).scheduledTime, 20 * 60))
    }

    @Test func nothingIsFilledOutsideTheDownloadedRange() {
        var i = inputs(.empty, hour)
        i.covered = span(at(20), at(50))
        #expect(near(tally(i, hour).scheduledTime, 30 * 60))
        i.covered = nil
        #expect(tally(i, hour).scheduledTime == 0)
    }

    @Test func eachTimeUsesItsOwnProfileVersion() {
        var i = inputs(.empty, hour)
        i.profiles = ProfileHistory([profile(2, from: at(30)), profile(1, from: at(10))])
        let t = tally(i, hour)
        #expect(near(t.basalEstimated, 20.0 / 60 + 1))
        #expect(near(t.unknownTime, 10 * 60))
    }

    @Test func segmentsTouchAndCoverTheWindow() {
        var temps: [TempBasalRecord] = []
        for i in 0..<40 {
            let rate = Double(i % 3)
            let isSuspend = i % 11 == 5
            temps.append(temp("t\(i)", Double(i * 7), rate: rate, minutes: 30, suspend: isSuspend))
        }
        let window = span(at(3), at(400))
        let b = BasalReconstruction(inputs: inputs(TreatmentLog(tempBasals: temps), window), interval: window)
        #expect(b.segments.first?.start == window.start)
        #expect(b.segments.last?.end == window.end)
        for (x, y) in zip(b.segments, b.segments.dropFirst()) { #expect(x.end == y.start) }
        #expect(near(b.segments.reduce(0) { $0 + $1.duration }, window.duration, 1e-6))
    }

    @Test func scheduleChangeIsRightAfterADSTChange() {
        let p = TherapyProfile(name: "x", startAt: nil, timeZone: TimeZone(identifier: "America/New_York"),
                               basal: [ScheduleEntry(startSeconds: 0, value: 1), ScheduleEntry(startSeconds: 6 * 3600, value: 2)], targets: [])
        let c = calendar("America/New_York")
        let start = c.startOfDay(for: Date(timeIntervalSince1970: 1_772_982_000))
        let change = p.nextBasalChange(after: start)
        #expect(change.map { c.component(.hour, from: $0) } == 6)
        #expect(near(change?.timeIntervalSince(start), 18_000))
    }
}

@Suite("Insulin report (ADR 0008)")
struct InsulinReportTests {
    private let day = span(t0, at(1440))

    private func bolus(_ id: String, _ minute: Double, _ units: Double, _ kind: BolusKind, programmed: Double? = nil) -> BolusRecord {
        BolusRecord(id: id, at: at(minute), units: units, kind: kind, programmedUnits: programmed)
    }

    @Test func splitsBolusesByKind() {
        let log = TreatmentLog(
            boluses: [bolus("a", 10, 1, .automatic), bolus("b", 20, 3, .automatic), bolus("c", 30, 4, .manual, programmed: 6), bolus("d", 40, 0.5, .unknown)],
            carbs: [CarbRecord(id: "x", at: at(5), grams: 40, absorptionMinutes: nil)])
        let r = InsulinReport(inputs: inputs(log, day), interval: day, calendar: calendar())
        #expect(r.period.bolus(.automatic).count == 2)
        #expect(near(r.period.bolus(.automatic).mean, 2))
        #expect(near(r.period.bolus(.unknown).units, 0.5))
        #expect(r.period.stoppedEarly == 1)
        #expect(near(r.period.carbGrams, 40))
        #expect(near(r.averageTotal, 24 + 8.5))
        #expect(near((r.basalSharePercent ?? 0) + (r.bolusSharePercent ?? 0), 100))
        #expect(near(r.hours[0].bolus, 8.5))
        #expect(near(r.hours[1].basal, 1))
    }

    @Test func completeDayNeedsNinetyFivePercentBasal() {
        // Activity stops 72 min (5%) before midnight, then one minute earlier than that.
        let enough = InsulinReport(inputs: inputs(.empty, day, activity: activity(t0, at(1368)) + [LoopActivity(at: at(1368))]),
                                   interval: day, calendar: calendar())
        #expect(enough.days[0].isComplete)
        #expect(near(enough.days[0].total, 22.8))
        let short = InsulinReport(inputs: inputs(.empty, day, activity: activity(t0, at(1360)) + [LoopActivity(at: at(1367))]),
                                  interval: day, calendar: calendar())
        #expect(!short.days[0].isComplete)
        #expect(short.days[0].total == nil)
    }

    @Test func todayIsLeftOutOfAverages() {
        let window = ReportWindow.wholeDays(3, now: at(2 * 1440 + 600), calendar: calendar())
        #expect(window == span(t0, at(2 * 1440 + 600)))
        let r = InsulinReport(inputs: inputs(.empty, window), interval: window, calendar: calendar())
        #expect(r.days.map(\.isComplete) == [true, true, false])
        #expect(r.days[2].incomplete == [.partialDay])
        #expect(near(r.averageTotal, 24))
        #expect(near(r.period.basalUnits, 58))
    }

    @Test func weightAppliesFromItsDay() throws {
        let two = span(t0, at(2880))
        let weight = try #require(WeightEntry(effectiveFrom: at(1440), kilograms: 48))
        let r = InsulinReport(inputs: inputs(.empty, two), interval: two, calendar: calendar(), weights: [weight])
        #expect(r.days[0].unitsPerKilogram == nil)
        #expect(near(r.days[1].unitsPerKilogram, 0.5))
        #expect(near(r.averageUnitsPerKilogram, 0.5))
        #expect(r.daysWithWeight == 1)
        #expect(WeightEntry(effectiveFrom: t0, kilograms: 0) == nil)
        #expect(WeightEntry(effectiveFrom: t0, kilograms: .nan) == nil)
    }

    @Test func csvKeepsSuspensionsAndUnknownAmounts() {
        let log = TreatmentLog(tempBasals: [temp("s", 5, rate: 0, minutes: 0, suspend: true)],
                               unquantifiedBoluses: [UnquantifiedBolus(id: "u", at: at(6))])
        let text = CSVExport.treatments(log, in: day, timeZone: TimeZone(identifier: "UTC")!)
        #expect(text.contains("pump suspend"))
        #expect(text.contains("\"bolus, amount not reported\""))
        #expect(!text.contains("temp basal"))
    }
}
