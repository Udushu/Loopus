import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// Rules of ADR 0012. Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(day: Double, hour: Double = 0) -> Date { t0.addingTimeInterval((day * 24 + hour) * 3600) }
private func near(_ a: Double?, _ b: Double, _ tol: Double = 1e-6) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tol
}

/// Flat glucose, a schedule of 1 U/h, and by default eight sites of three days, the last one in use.
private struct Scene {
    var changes: [Double] = [0, 3, 6, 9, 12, 15, 18, 21]
    var end = 24.0
    /// Measured minus forecast glucose for a forecast issued on this day (with fraction).
    var gap: (Double) -> Double = { _ in 0 }
    /// Units of one automatic bolus at noon of each day.
    var extra: (Int) -> Double = { _ in 0 }
    var carbs: [CarbRecord] = []
    var boluses: [BolusRecord] = []
    var unquantified: [UnquantifiedBolus] = []
    var hasCarbRatio = true

    var report: SiteReport {
        let window = HalfOpenDateInterval(start: t0, end: at(day: end))!
        let samples = stride(from: 0.0, through: end * 288, by: 1).map { i in
            GlucoseSample(id: "r\(Int(i))", measuredAt: t0.addingTimeInterval(i * 300), glucose: GlucoseValue(mgdL: 150), trend: .flat, source: "test")
        }
        let forecasts = stride(from: 0.0, to: end * 96, by: 1).map { i -> LoopForecast in
            let issued = t0.addingTimeInterval(i * 900)
            return LoopForecast(id: "f\(Int(i))", issuedAt: issued, startAt: issued, interval: 300,
                                valuesMgdL: Array(repeating: 150 - gap(i / 96), count: 25))
        }
        let daily = (0..<Int(end)).filter { extra($0) > 0 }.map {
            BolusRecord(id: "x\($0)", at: at(day: Double($0), hour: 12), units: extra($0), kind: .automatic)
        }
        let events = changes.enumerated().map { LoggedEvent(id: "s\($0.offset)", at: at(day: $0.element), kind: .siteChange) }
        let profile = TherapyProfile(name: "test", startAt: at(day: -10), timeZone: TimeZone(identifier: "UTC"),
                                     basal: [ScheduleEntry(startSeconds: 0, value: 1)], targets: [],
                                     carbRatios: hasCarbRatio ? [ScheduleEntry(startSeconds: 0, value: 10)] : [])
        let activity = stride(from: 0.0, through: end * 72, by: 1).map { LoopActivity(at: t0.addingTimeInterval($0 * 1200)) }
        let inputs = InsulinInputs(log: TreatmentLog(boluses: boluses + daily, carbs: carbs, unquantifiedBoluses: unquantified, events: events),
                                   profiles: ProfileHistory([profile]), activity: activity, covered: window)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return SiteReport(timeline: GlucoseTimeline(samples: samples, interval: window), forecasts: forecasts,
                          basal: BasalReconstruction(inputs: inputs, interval: window), inputs: inputs, interval: window, calendar: calendar)
    }
}

@Suite("Pod sites (ADR 0012)")
struct SiteTests {
    @Test func bothSignsMarkASite() throws {
        // Days 6 to 9: 40 mg/dL above the forecast and 12 U a day more than the 24 U of the schedule.
        let r = Scene(gap: { (6..<9).contains($0) ? 40 : 0 }, extra: { (6..<9).contains($0) ? 12 : 0 }).report
        #expect(r.sites.count == 8)
        #expect(r.comparedCount == 7)
        #expect(r.possiblePoorCount == 1)
        let poor = r.sites[2]
        #expect(poor.outcome == .possiblePoor(.fromStart))
        #expect(near(poor.measure.gapMgdL, 40))
        #expect(near(poor.measure.insulinPercent, 150))
        #expect(near(poor.insulinPerDay, 36))
        #expect(near(poor.basalDifferencePerDay, 0))
        #expect(poor.carbGramsPerDay == nil)
        let usual = try #require(poor.usual)
        #expect(usual.siteCount == 6)
        #expect(near(usual.gapLimitMgdL, 10))
        #expect(near(usual.insulinLimitPercent, 110))
        // One poor site does not change what is usual for the others.
        for i in [0, 1, 3, 4, 5, 6] { #expect(r.sites[i].outcome == .usual) }
        #expect(r.sites[7].outcome == .notCompared(.inUse))
    }

    @Test func oneSignIsNotEnough() {
        let r = Scene(gap: { (3..<6).contains($0) ? 40 : 0 }, extra: { (9..<12).contains($0) ? 12 : 0 }).report
        #expect(r.sites[1].outcome == .onlyGlucoseHigher)
        #expect(r.sites[3].outcome == .onlyMoreInsulin)
        #expect(r.possiblePoorCount == 0)
    }

    @Test func aSiteCanGetWorse() {
        let r = Scene(gap: { (7..<9).contains($0) ? 45 : 0 }, extra: { (6..<9).contains($0) ? 12 : 0 }).report
        #expect(r.sites[2].outcome == .possiblePoor(.gotWorse))
        #expect(r.sites[2].days.count == 3)
        #expect(near(r.sites[2].days[0].gapMgdL, 0))
        #expect(near(r.sites[2].days[1].gapMgdL, 45))
        #expect(SiteReport.timing(first: 20, rest: 5, limit: 10) == .unclear)
        #expect(SiteReport.timing(first: nil, rest: 20, limit: 10) == .unclear)
        #expect(SiteReport.timing(first: 9, rest: 12, limit: 10) == .unclear)
    }

    @Test func wearDaysAreMediansOverSites() {
        let r = Scene(gap: { $0.truncatingRemainder(dividingBy: 3) >= 2 ? 12 : 0 }).report
        #expect(r.wearDays.map(\.siteCount) == [7, 7, 7])
        #expect(near(r.wearDays[0].gapMgdL, 0))
        #expect(near(r.wearDays[2].gapMgdL, 12))
        #expect(near(r.wearDays[2].insulinPercent, 100))
    }

    @Test func reasonsForNotComparing() {
        // Half a day, then 5.5 days without an uploaded change.
        let odd = Scene(changes: [0, 0.5, 6, 9, 12, 15, 18, 21], gap: { _ in 0 }).report
        #expect(odd.sites[0].outcome == .notCompared(.short))
        #expect(odd.sites[1].outcome == .notCompared(.long))
        #expect(odd.sites[0].days.isEmpty)
        // Five ended sites leave only four others.
        let few = Scene(changes: [0, 3, 6, 9, 12, 15], end: 18, gap: { (0..<3).contains($0) ? 90 : 0 }).report
        #expect(few.sites[0].outcome == .notCompared(.fewSites))
        #expect(few.sites[0].usual == nil)
        #expect(few.wearDays[0].siteCount == 5)
        #expect(Scene(changes: []).report.sites.isEmpty)
    }

    @Test func unknownInsulinIsNotCompared() {
        let carbs = [CarbRecord(id: "c", at: at(day: 4), grams: 30, absorptionMinutes: nil)]
        #expect(Scene(carbs: carbs, hasCarbRatio: false).report.sites[1].outcome == .notCompared(.insulinUnknown))
        let unknown = Scene(unquantified: [UnquantifiedBolus(id: "u", at: at(day: 4))]).report.sites[1]
        #expect(unknown.outcome == .notCompared(.insulinUnknown))
        #expect(unknown.insulinPerDay == nil)
    }

    @Test func mealsAndBolusesAreLeftOut() {
        // 60 g at 10 g per U expects 6 U more, and 6 U were given.
        let meal = CarbRecord(id: "c", at: at(day: 4, hour: 12), grams: 60, absorptionMinutes: nil)
        let bolus = BolusRecord(id: "b", at: at(day: 4, hour: 12), units: 6, kind: .manual)
        // A large error right after the meal does not count.
        let r = Scene(gap: { ($0 - 4.5) >= 0 && ($0 - 4.5) < 0.125 ? 300 : 0 }, carbs: [meal], boluses: [bolus]).report
        #expect(near(r.sites[1].measure.gapMgdL, 0))
        #expect(near(r.sites[1].measure.insulinPercent, 100))
        #expect(near(r.sites[1].carbGramsPerDay, 20))
        // 288 forecasts in three days. The last hour and 4 hours around the meal are left out.
        #expect(r.sites[0].measure.forecastCount == 284)
        #expect(r.sites[1].measure.forecastCount == 284 - 16)
    }

    @Test func changesCloseTogetherAreOne() {
        func event(_ id: String, _ minute: Double, _ kind: LoggedEvent.Kind = .siteChange) -> LoggedEvent {
            LoggedEvent(id: id, at: t0.addingTimeInterval(minute * 60), kind: kind)
        }
        let times = SiteReport.changes([event("a", 0), event("b", 20), event("n", 25, .sensorChange), event("c", 45), event("d", 100)])
        #expect(times == [t0.addingTimeInterval(45 * 60), t0.addingTimeInterval(100 * 60)])
    }
}
