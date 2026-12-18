import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// Golden tests for spec §7 (P01, T02) and the rules of ADR 0009. Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z, a Thursday
private func at(_ minute: Double) -> Date { t0.addingTimeInterval(minute * 60) }
private func span(_ a: Date, _ b: Date) -> HalfOpenDateInterval { HalfOpenDateInterval(start: a, end: b)! }
private func near(_ a: Double?, _ b: Double, _ tol: Double = 1e-6) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tol
}

private func calendar(_ id: String = "UTC") -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: id)!
    return c
}

private func reading(_ minute: Double, _ mgdL: Double, id: String? = nil) -> GlucoseSample {
    GlucoseSample(id: id ?? "r\(Int(minute * 60))", measuredAt: at(minute), glucose: GlucoseValue(mgdL: mgdL), trend: .flat, source: "test")
}

/// Readings every 5 minutes on straight lines between the given points (minute, mg/dL).
private func line(_ points: [(Double, Double)], without gap: Range<Double>? = nil) -> [GlucoseSample] {
    var out: [GlucoseSample] = []
    for (a, b) in zip(points, points.dropFirst()) {
        for m in stride(from: a.0, to: b.0, by: 5) {
            let share = (m - a.0) / (b.0 - a.0)
            out.append(reading(m, a.1 + (b.1 - a.1) * share))
        }
    }
    if let last = points.last { out.append(reading(last.0, last.1)) }
    return out.filter { s in
        guard let gap else { return true }
        return !gap.contains(s.measuredAt.timeIntervalSince(t0) / 60)
    }
}

private func timeline(_ samples: [GlucoseSample]) -> GlucoseTimeline {
    GlucoseTimeline(samples: samples, interval: span(at(-100_000), at(1_000_000)))
}

private func carb(_ id: String, _ minute: Double, _ grams: Double = 30, entered: Double? = nil) -> CarbRecord {
    CarbRecord(id: id, at: at(minute), grams: grams, absorptionMinutes: nil, enteredAt: entered.map { at($0) })
}

private func bolus(_ id: String, _ minute: Double, _ units: Double = 1, _ kind: BolusKind = .manual) -> BolusRecord {
    BolusRecord(id: id, at: at(minute), units: units, kind: kind)
}

private func inputs(_ log: TreatmentLog, profiles: [TherapyProfile] = []) -> InsulinInputs {
    InsulinInputs(log: log, profiles: ProfileHistory(profiles), activity: [], covered: span(at(-100_000), at(1_000_000)))
}

private func meals(_ samples: [GlucoseSample], _ log: TreatmentLog, until end: Double = 1440, options: MealOptions = .default) -> MealReport {
    let i = inputs(log)
    let window = span(t0, at(end))
    return MealReport(samples: samples, timeline: timeline(samples), basal: BasalReconstruction(inputs: i, interval: window),
                      inputs: i, interval: window, options: options)
}

@Suite("Forecast evaluation (spec §7 P01)")
struct ForecastEvaluationTests {
    private func forecast(_ id: String, _ minute: Double, _ values: [Double]) -> LoopForecast {
        LoopForecast(id: id, issuedAt: at(minute), startAt: at(minute), interval: 300, valuesMgdL: values)
    }

    private func evaluate(_ f: [LoopForecast], _ s: [GlucoseSample], _ log: TreatmentLog = .empty, until end: Double = 1440) -> ForecastEvaluation {
        ForecastEvaluation(forecasts: f, samples: s, timeline: timeline(s), log: log, interval: span(t0, at(end)))
    }

    @Test func p01GoldenErrors() throws {
        let e = try #require(ForecastEvaluation.Errors(pairs: [(forecast: 100, actual: 110), (forecast: 120, actual: 100)]))
        #expect(e.count == 2)
        #expect(near(e.maeMgdL, 15))
        #expect(near(e.rmseMgdL, 15.811, 0.0005))
        #expect(near(e.biasMgdL, 5))
        #expect(ForecastEvaluation.Errors(pairs: []) == nil)
    }

    @Test func targetsMustHavePassed() {
        let flat = line([(0, 100), (60, 100)])
        let f = forecast("a", 0, Array(repeating: 110, count: 25))
        let r = evaluate([f], flat, until: 60)
        #expect(r.horizons.map(\.eligible) == [1, 1, 0, 0])
        #expect(near(r.horizons[1].all?.biasMgdL, 10))
        #expect(r.horizons[2].all == nil)
        #expect(r.horizons[2].coveragePercent == nil)
    }

    @Test func aCycleUploadedTwiceCountsOnce() {
        let flat = line([(0, 100), (60, 100)])
        let r = evaluate([forecast("a", 0, [100, 100, 100, 100]), forecast("b", 0, [100, 100, 100, 130])], flat)
        #expect(r.forecastCount == 1)
        #expect(r.repeatedUploads == 1)
        #expect(near(r.horizons[0].all?.maeMgdL, 30))
    }

    @Test func aTargetInAGapNeedsACloseReading() {
        let f = [forecast("a", 0, Array(repeating: 100, count: 13))]
        // Gap 13–45 min: 15 min is 2 min from a reading, 30 min is far from any.
        let samples = [reading(0, 100), reading(5, 100), reading(13, 90), reading(45, 100), reading(50, 100), reading(55, 100), reading(60, 100), reading(65, 100)]
        let r = evaluate(f, samples)
        #expect(near(r.horizons[0].all?.biasMgdL, 10))
        #expect(r.horizons[1].eligible == 1)
        #expect(r.horizons[1].all == nil)
        #expect(near(r.horizons[1].coveragePercent, 0))
        #expect(r.horizons[1].isLowCoverage)
        #expect(r.horizons[2].all?.count == 1)
    }

    @Test func laterCarbsAndManualBolusesDisturb() {
        let flat = line([(0, 100), (180, 100)])
        let f = [forecast("a", 0, Array(repeating: 100, count: 25))]
        let log = TreatmentLog(boluses: [bolus("auto", 5, 0.2, .automatic)], carbs: [carb("before", 0), carb("c", 30)])
        let r = evaluate(f, flat, log)
        #expect(r.horizons.map { $0.undisturbed?.count ?? 0 } == [1, 0, 0, 0])
        #expect(r.horizons.map { $0.all?.count ?? 0 } == [1, 1, 1, 1])
    }
}

@Suite("Meals (ADR 0009)")
struct MealTests {
    private let triangle: [(Double, Double)] = [(0, 100), (300, 100), (360, 160), (420, 100), (900, 100)]

    @Test func goldenMeal() throws {
        let log = TreatmentLog(boluses: [bolus("early", 269), bolus("pre", 285, 3), bolus("auto", 330, 0.3, .automatic), bolus("after", 480)],
                               carbs: [carb("c", 300, 45)])
        let m = try #require(meals(line(triangle), log).meals.first)
        #expect(near(m.baselineMgdL, 100))
        #expect(near(m.riseMgdL, 60))
        #expect(near(m.timeToPeak, 3600))
        #expect(near(m.areaAboveBaseline, 3600))
        #expect(m.returnToBaseline == .at(7200))
        #expect(m.boluses.map(\.id) == ["pre", "auto"])
        #expect(near(m.insulin.bolusUnits, 3.3))
        #expect(m.flags.isEmpty)
        #expect(m.isComparable)
    }

    @Test func entriesGroupFromTheFirstOne() {
        let flat = line([(0, 100), (900, 100)])
        let log = TreatmentLog(carbs: [carb("a", 300, 10), carb("b", 315, 20), carb("c", 316, 5)])
        let r = meals(flat, log)
        #expect(r.meals.map(\.grams) == [5, 30])
        #expect(r.meals.map(\.entryCount) == [1, 2])
        #expect(r.meals.allSatisfy { $0.flags.contains(.overlapsMeal) && !$0.isComparable })
        #expect(r.medianRiseMgdL == nil)
        #expect(meals(flat, log, options: MealOptions(groupingMinutes: 0, observationHours: 2)!).meals.count == 3)
        #expect(MealOptions(groupingMinutes: 7, observationHours: 3) == nil)
    }

    @Test func anEarlierMealOutsideTheRangeStillOverlaps() {
        let samples = line([(-300, 100), (900, 100)])
        let r = meals(samples, TreatmentLog(carbs: [carb("old", -60), carb("new", 60)]))
        #expect(r.meals.map(\.id) == ["new"])
        #expect(r.meals[0].flags == [.overlapsMeal])
        // A meal that starts exactly when the window ends does not overlap.
        let apart = meals(samples, TreatmentLog(carbs: [carb("a", 60), carb("b", 240)]))
        #expect(apart.meals.allSatisfy { $0.flags.isEmpty })
        #expect(apart.meals.allSatisfy { $0.returnToBaseline == .neverAbove })
        #expect(apart.returnedCount == 2)
    }

    @Test func missingBaselineAndGaps() {
        let log = TreatmentLog(carbs: [carb("c", 300)])
        let noBase = meals(line(triangle, without: 280..<302), log).meals[0]
        #expect(noBase.baselineMgdL == nil)
        #expect(noBase.riseMgdL == nil)
        #expect(noBase.returnToBaseline == .unknown)
        #expect(noBase.flags.contains(.noBaseline))

        // Gap after the peak: glucose is back when readings return, but not seen on the way.
        let afterPeak = meals(line(triangle, without: 375..<430), log).meals[0]
        #expect(afterPeak.areaAboveBaseline == nil)
        #expect(afterPeak.returnToBaseline == .by(7800))
        #expect(afterPeak.flags == [.gap(3600)])
        #expect(!afterPeak.isComparable)

        // Never back: not within the window, unless part of it was not seen.
        let high: [(Double, Double)] = [(0, 100), (300, 100), (360, 200), (900, 200)]
        #expect(meals(line(high), log).meals[0].returnToBaseline == .notWithinWindow)
        #expect(meals(line(high, without: 400..<440), log).meals[0].returnToBaseline == .unknown)
    }

    @Test func aRunningWindowGivesNoResult() {
        let m = meals(line(triangle), TreatmentLog(carbs: [carb("c", 300)]), until: 479).meals[0]
        #expect(!m.isFinished)
        #expect(m.peak == nil && m.areaAboveBaseline == nil)
        #expect(m.returnToBaseline == .unknown)
        #expect(!m.isComparable)
        #expect(meals(line(triangle), TreatmentLog(carbs: [carb("c", 300)]), until: 480).meals[0].isFinished)
    }

    @Test func contextIsFlagged() {
        let low = line([(0, 65), (900, 65)])
        let log = TreatmentLog(
            carbs: [carb("c", 300)],
            tempBasals: [TempBasalRecord(id: "s", start: at(350), rate: 0, durationMinutes: 20, isSuspend: true)],
            overrides: [OverrideRecord(id: "o", start: at(200), durationMinutes: 120, name: nil, targetLow: nil, targetHigh: nil)],
            unquantifiedBoluses: [UnquantifiedBolus(id: "u", at: at(310))],
            events: [LoggedEvent(id: "e", at: at(400), kind: .exercise), LoggedEvent(id: "f", at: at(480), kind: .siteChange)])
        let m = meals(low, log).meals[0]
        #expect(m.flags == [.startedLow, .override, .suspension, .bolusAmountUnknown, .logged(.exercise)])
    }
}

@Suite("Boluses and carbs of a meal (ADR 0011)")
struct MealEntryTests {
    private let flat = line([(0, 100), (900, 100)])

    private func pairs(_ log: TreatmentLog, meal id: String = "c") -> [String] {
        let m = meals(flat, log).meals.first { $0.id == id }
        return m?.entries.map { "\($0.bolus?.id ?? "-") \($0.carbs?.id ?? "-")" } ?? []
    }

    @Test func listsEveryBolusInOrder() throws {
        // Carbs at 300 saved at 294.8, and a second entry that is another meal.
        let log = TreatmentLog(
            boluses: [bolus("early", 269), bolus("pre", 272, 2), bolus("main", 295, 3.5), bolus("auto", 330, 0.3, .automatic), bolus("late", 417, 1.2)],
            carbs: [carb("c", 300, 45, entered: 294.8), carb("snack", 417, 15, entered: 416.9)],
            unquantifiedBoluses: [UnquantifiedBolus(id: "u", at: at(350))])
        let m = try #require(meals(flat, log).meals.first { $0.id == "c" })
        #expect(pairs(log) == ["pre -", "main c", "- -", "late snack"])
        #expect(m.entries.map(\.isOtherMeal) == [false, false, false, true])
        #expect(m.entries.map(\.isBolusAmountUnknown) == [false, false, true, false])
        #expect(m.carbs.map(\.id) == ["c", "snack"])
        #expect(m.grams == 45)
    }

    @Test func linksOnlyByTheTimeOfEntry() {
        // No entry time: close together is not enough.
        #expect(pairs(TreatmentLog(boluses: [bolus("b", 300)], carbs: [carb("c", 300)])) == ["- c", "b -"])
        // Two minutes is the limit, and carbs saved after the bolus do not belong to it.
        #expect(pairs(TreatmentLog(boluses: [bolus("b", 302)], carbs: [carb("c", 300, entered: 300)])) == ["b c"])
        #expect(pairs(TreatmentLog(boluses: [bolus("b", 302.1)], carbs: [carb("c", 300, entered: 300)])) == ["- c", "b -"])
        #expect(pairs(TreatmentLog(boluses: [bolus("b", 299)], carbs: [carb("c", 300, entered: 300)])) == ["b -", "- c"])
        #expect(pairs(TreatmentLog(boluses: [bolus("b", 300, 1, .automatic)], carbs: [carb("c", 300, entered: 300)])) == ["- c"])
        // One record with both.
        #expect(pairs(TreatmentLog(boluses: [bolus("c", 300)], carbs: [carb("c", 300)])) == ["c c"])
    }

    @Test func eachBolusTakesOneEntryTheClosestFirst() {
        let log = TreatmentLog(boluses: [bolus("b1", 300.2), bolus("b2", 301.5)],
                               carbs: [carb("c", 300, entered: 300), carb("d", 301, entered: 301.4)])
        #expect(pairs(log) == ["b1 c", "b2 d"])
        let one = TreatmentLog(boluses: [bolus("b1", 301.5)], carbs: [carb("c", 300, entered: 300), carb("d", 301, entered: 301.4)])
        #expect(pairs(one) == ["- c", "b1 d"])
    }

    @Test func aPartnerOutsideTheTimeIsStillShown() throws {
        // Bolus 40 minutes before carbs that were set for later.
        let log = TreatmentLog(boluses: [bolus("b", 260, 4)], carbs: [carb("c", 300, 45, entered: 259.9)])
        let m = try #require(meals(flat, log).meals.first)
        #expect(pairs(log) == ["b c"])
        #expect(m.entries.first?.at == at(260))
        // The sums keep their own time limits.
        #expect(m.boluses.isEmpty)
        #expect(near(m.insulin.bolusUnits, 0))
    }
}

@Suite("Insulin on board before meals (ADR 0010)")
struct InsulinOnBoardTests {
    private let curve = InsulinActionCurve(.fiasp)

    /// 1 U/h scheduled, with a sign of Loop every 5 minutes, except in `quiet`.
    private func history(_ log: TreatmentLog, quiet: Range<Double>? = nil) -> InsulinInputs {
        let profile = TherapyProfile(name: "p", startAt: at(-10_000), timeZone: TimeZone(identifier: "UTC")!,
                                     basal: [ScheduleEntry(startSeconds: 0, value: 1)], targets: [])
        let signs = stride(from: -1_500.0, through: 60_000, by: 5).filter { m in !(quiet?.contains(m) ?? false) }
        return InsulinInputs(log: log, profiles: ProfileHistory([profile]), activity: signs.map { LoopActivity(at: at($0)) },
                             covered: span(at(-100_000), at(1_000_000)))
    }

    private func report(_ samples: [GlucoseSample], _ i: InsulinInputs, until end: Double = 1440, hours: Int = 3,
                        type: InsulinType = .fiasp, iob: [ReportedIOB] = []) -> MealReport {
        MealReport(samples: samples, timeline: timeline(samples),
                   basal: BasalReconstruction(inputs: i, interval: span(at(-400), at(end))), inputs: i, interval: span(t0, at(end)),
                   options: MealOptions(groupingMinutes: 15, observationHours: hours)!, insulinType: type, reportedIOB: iob)
    }

    @Test func curveMatchesLoop() {
        // Calculated apart from the app with the formula and presets of LoopKit.
        #expect(near(curve.remaining(after: 0), 1))
        #expect(near(curve.remaining(after: 600), 1))
        #expect(near(curve.remaining(after: 70 * 60), 0.680710, 1e-5))
        #expect(near(curve.remaining(after: 130 * 60), 0.314382, 1e-5))
        #expect(near(curve.remaining(after: 370 * 60), 0))
        #expect(near(InsulinActionCurve(.rapidActing).remaining(after: 130 * 60), 0.449752, 1e-5))
        #expect(InsulinActionCurve(.lyumjev) == curve)
        #expect(near(curve.activeTime(from: 0, to: curve.duration) / 3600, 1.80928, 1e-3))
        #expect(InsulinType.default == .fiasp)
    }

    @Test func splitsBySourceAndLeavesTheMealBolusOut() throws {
        let log = TreatmentLog(
            boluses: [bolus("old", 455, 2), bolus("auto", 515, 0.5, .automatic), bolus("meal", 585, 4), bolus("extra", 610, 1), bolus("late", 620, 1)],
            carbs: [carb("c", 600)],
            tempBasals: [TempBasalRecord(id: "t", start: at(525), rate: 3, durationMinutes: 60)])
        let flat = line([(0, 100), (1440, 100)])
        let m = try #require(report(flat, history(log)).meals.first?.insulinBefore)
        #expect(m.at == at(585))
        #expect(m.hasMealBolus)
        #expect(near(m.mealBolusUnits, 5))
        #expect(near(m.onBoard.bolus(.manual), 0.628764, 1e-4))
        #expect(near(m.onBoard.bolus(.automatic), 0.340355, 1e-4))
        #expect(near(m.onBoard.scheduledBasal, 1.80928, 2e-3))
        #expect(near(m.onBoard.basalDifference, 1.84114, 2e-3))
        #expect(near(m.onBoard.total, 4.61954, 5e-3))
        #expect(near(m.basalBefore.reduce(0) { $0 + $1.duration }, 6 * 3600))
        // Slower insulin leaves more on board.
        let slow = try #require(report(flat, history(log), type: .rapidActing).meals.first?.insulinBefore.onBoard.total)
        #expect(slow > 4.62)
    }

    @Test func basalBelowScheduleIsNegativeOnlyInTheDifference() throws {
        let log = TreatmentLog(carbs: [carb("c", 600)], tempBasals: [TempBasalRecord(id: "t", start: at(540), rate: 0, durationMinutes: 60)])
        let m = try #require(report([], history(log)).meals.first?.insulinBefore)
        #expect(!m.hasMealBolus)
        #expect(m.at == at(600))
        #expect(near(m.mealBolusUnits, 0))
        #expect(near(m.onBoard.basalDifference, -0.92057, 2e-3))
        #expect(near(m.onBoard.basal, 0.88871, 2e-3))
    }

    @Test func unknownIsNeverZero() throws {
        let log = TreatmentLog(carbs: [carb("c", 600)])
        let gap = try #require(report([], history(log, quiet: 300..<400)).meals.first?.insulinBefore.onBoard)
        #expect(gap.basal == nil && gap.total == nil)
        #expect(gap.unknownBasalTime > 3600)
        #expect(near(gap.bolusUnits, 0))
        // A gap that ended more than the action time before does not matter.
        #expect(report([], history(log, quiet: 100..<200)).meals.first?.insulinBefore.onBoard.total != nil)

        let noAmount = TreatmentLog(carbs: [carb("c", 600)], unquantifiedBoluses: [UnquantifiedBolus(id: "u", at: at(500))])
        let b = try #require(report([], history(noAmount)).meals.first?.insulinBefore.onBoard)
        #expect(b.bolusUnits == nil && b.total == nil && b.basal != nil)

        var notDownloaded = history(log)
        notDownloaded.covered = span(at(400), at(2_000))
        #expect(report([], notDownloaded).meals.first?.insulinBefore.onBoard.bolusUnits == nil)
    }

    @Test func loopsValueMustBeRecentAndBeforeTheBolus() {
        let log = TreatmentLog(boluses: [bolus("meal", 595, 4)], carbs: [carb("c", 600)])
        func reported(_ minutes: [Double]) -> Double? {
            let iob = minutes.map { ReportedIOB(at: at($0), uploadedAt: at($0), units: $0) }
            return report([], history(log), iob: iob).meals.first?.insulinBefore.reported?.units
        }
        #expect(reported([585, 590, 595, 600]) == 590)
        #expect(reported([570]) == nil)
        #expect(reported([]) == nil)
    }

    /// One meal a day. On day d the temp basal before it runs at `rate(d)`, and glucose ends at `lowest(d)`.
    private func days(_ n: Int, rate: (Int) -> Double, start: (Int) -> Double = { _ in 120 }, lowest: (Int) -> Double) -> MealBasalComparison {
        var samples: [GlucoseSample] = [], carbs: [CarbRecord] = [], temps: [TempBasalRecord] = []
        for d in 0..<n {
            let noon = Double(d) * 1440 + 720
            samples += line([(noon - 60, start(d)), (noon, start(d)), (noon + 200, lowest(d)), (noon + 300, lowest(d))])
            carbs.append(carb("c\(d)", noon, 40))
            temps.append(TempBasalRecord(id: "t\(d)", start: at(noon - 120), rate: rate(d), durationMinutes: 120))
        }
        let i = history(TreatmentLog(carbs: carbs, tempBasals: temps))
        return MealBasalComparison(report: report(samples, i, until: Double(n) * 1440, hours: MealBasalComparison.observationHours))
    }

    @Test func groupsByBasalAndCountsLows() {
        // The order of days does not matter: the rate decides the group. Exactly 70 is not low.
        let c = days(16, rate: { Double(($0 * 7) % 16) / 4 }, lowest: { ($0 * 7) % 16 >= 12 ? 60 : 70 })
        #expect(c.usedCount == 16)
        #expect(c.groups.map(\.level) == [.lower, .middle, .higher])
        #expect(c.groups.map(\.count) == [5, 5, 6])
        #expect(c.groups.map(\.lowCount) == [0, 0, 4])
        #expect(near(c.groups[2].medianLowestMgdL, 60))
        #expect(near(c.groups[0].medianStartMgdL, 120))
        #expect(near(c.groups[0].medianGrams, 40))
        #expect(c.groups[0].basalOnBoard.upperBound < c.groups[1].basalOnBoard.lowerBound)
    }

    @Test func tooFewMealsGiveNoGroups() {
        let few = days(14, rate: { Double($0) / 4 }, lowest: { _ in 60 })
        #expect(few.groups.isEmpty)
        #expect(few.usedCount == 14 && few.requiredCount == 15)
        // Meals that started low are not used.
        let low = days(15, rate: { Double($0) / 4 }, start: { $0 == 3 ? 65 : 120 }, lowest: { _ in 90 })
        #expect(low.usedCount == 14)
        #expect(low.finishedCount == 15)
        #expect(low.groups.isEmpty)
    }
}

@Suite("Glucose episodes (ADR 0009)")
struct EpisodeTests {
    private func lows(_ points: [(Double, Double)], without gap: Range<Double>? = nil) -> [GlucoseEpisode] {
        GlucoseEpisode.find(.low, in: timeline(line(points, without: gap)).pieces)
    }

    @Test func startsAfterFifteenMinutes() throws {
        let e = try #require(lows([(0, 100), (5, 60), (20, 60), (25, 100), (60, 100)]).first)
        #expect(near(e.start.timeIntervalSince(t0) / 60, 3.75))
        #expect(near(e.end.timeIntervalSince(t0) / 60, 21.25))
        #expect(near(e.extremeMgdL, 60))
        #expect(lows([(0, 100), (5, 60), (10, 60), (15, 100), (60, 100)]).isEmpty)
        // Exactly 70 is not low.
        #expect(lows([(0, 70), (60, 70)]).isEmpty)
    }

    @Test func aShortReturnDoesNotEndIt() {
        let joined = lows([(0, 100), (5, 60), (25, 60), (30, 100), (35, 60), (55, 55), (60, 100), (120, 100)])
        #expect(joined.count == 1)
        #expect(near(joined.first?.extremeMgdL, 55))
        let apart = lows([(0, 100), (5, 60), (25, 60), (30, 100), (50, 100), (55, 60), (75, 60), (80, 100), (120, 100)])
        #expect(apart.count == 2)
    }

    @Test func aGapEndsIt() {
        let e = lows([(0, 60), (100, 60)], without: 31..<59)
        #expect(e.map { $0.duration / 60 } == [30, 40])
        let high = GlucoseEpisode.find(.high, in: timeline(line([(0, 200), (30, 200)])).pieces)
        #expect(high.count == 1)
        #expect(near(high.first?.duration, 1800))
    }
}

@Suite("Time windows (spec §7 T02)")
struct TimeWindowTests {
    private func window(_ start: Int, _ end: Int, _ days: Set<Int> = TimeWindow.everyDay) -> TimeWindow {
        TimeWindow(name: "Test", startMinute: start, endMinute: end, weekdays: days)!
    }

    @Test func overnightCrossesMidnight() {
        let o = window(22 * 60, 6 * 60).occurrences(in: span(t0, at(3 * 1440)), calendar: calendar())
        #expect(o == [span(at(1320), at(1800)), span(at(2760), at(3240))])
    }

    @Test func weekdaysAndMidnightEnd() {
        let days = span(t0, at(7 * 1440))
        // Thursday, Friday, Monday, Tuesday, Wednesday.
        #expect(window(540, 840, TimeWindow.schoolDays).occurrences(in: days, calendar: calendar()).count == 5)
        #expect(window(1080, 1440).occurrences(in: span(t0, at(1440)), calendar: calendar()) == [span(at(1080), at(1440))])
        // Not finished yet.
        #expect(window(1080, 1440).occurrences(in: span(t0, at(1439)), calendar: calendar()).isEmpty)
    }

    @Test func clockChangesChangeTheLength() {
        let c = calendar("America/New_York")
        for (noon, hours) in [(1_772_982_000.0, 5.0), (1_793_552_400.0, 7.0)] {
            let start = c.startOfDay(for: Date(timeIntervalSince1970: noon))
            let day = span(start, c.date(byAdding: .day, value: 1, to: start)!)
            #expect(window(0, 360).occurrences(in: day, calendar: c).map { $0.duration / 3600 } == [hours])
        }
        // 02:30 does not exist on 2026-03-08: the window starts at 03:00.
        let start = c.startOfDay(for: Date(timeIntervalSince1970: 1_772_982_000))
        let day = span(start, c.date(byAdding: .day, value: 1, to: start)!)
        #expect(window(150, 360).occurrences(in: day, calendar: c).map { $0.duration / 3600 } == [3])
    }

    @Test func reportCountsEachOccurrence() throws {
        // Day 1: steady rise of 60 over the window. Day 2: no readings.
        let samples = line([(0, 100), (360, 160), (720, 160)])
        let log = TreatmentLog(boluses: [bolus("near", 60), bolus("alone", 200), bolus("end", 360), bolus("auto", 210, 0.1, .automatic)],
                               carbs: [carb("c", 90)])
        let i = inputs(log)
        let range = span(t0, at(2 * 1440))
        let r = TimeWindowReport(window: window(0, 360), timeline: timeline(samples), basal: BasalReconstruction(inputs: i, interval: range),
                                 inputs: i, interval: range, calendar: calendar())
        #expect(r.occurrences.count == 2)
        #expect(near(r.occurrences[0].driftMgdL, 60))
        #expect(r.occurrences[1].driftMgdL == nil)
        #expect(r.driftCount == 1)
        #expect(near(r.medianDriftMgdL, 60))
        #expect(near(r.glucose.coveragePercent, 50))
        #expect(r.glucose.isLowConfidence)
        #expect(r.observedOccurrences.count == 1)
        #expect(r.occurrencesWithLow == 0)
        #expect(r.insulin.bolus(.manual).count == 2)
        #expect(r.manualBolusesWithoutCarbs == 1)
        // No basal evidence: unknown, not zero.
        #expect(near(r.insulin.basalCoveragePercent, 0))
        #expect(r.treatmentsDownloaded)
    }

    @Test func tallyMatchesTheInsulinReport() {
        let log = TreatmentLog(boluses: [bolus("a", 30, 2)], carbs: [carb("c", 40)],
                               tempBasals: [TempBasalRecord(id: "t", start: at(15), rate: 2, durationMinutes: 30)])
        let i = inputs(log)
        let day = span(t0, at(1440))
        let basal = BasalReconstruction(inputs: i, interval: day)
        let whole = InsulinReport(inputs: i, interval: day, calendar: calendar()).period
        let halves = InsulinTally(basal: basal, log: log, parts: [span(t0, at(30)), span(at(30), at(1440))])
        #expect(near(halves.knownUnits, whole.knownUnits))
        #expect(near(halves.unknownTime, whole.unknownTime))
        #expect(halves.carbEntries == 1)
    }

    @Test func storedWindowsAreChecked() throws {
        let data = try JSONEncoder().encode(TimeWindow.defaults)
        #expect(try JSONDecoder().decode([TimeWindow].self, from: data) == TimeWindow.defaults)
        let bad = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"startMinute\":360", with: "\"startMinute\":5000")
        #expect(throws: (any Error).self) { try JSONDecoder().decode([TimeWindow].self, from: Data(bad.utf8)) }
        #expect(TimeWindow(name: " ", startMinute: 0, endMinute: 60) == nil)
        #expect(TimeWindow(name: "a", startMinute: 60, endMinute: 60) == nil)
    }
}

@Suite("Settings changes (ADR 0009)")
struct SettingsChangeTests {
    private func profile(_ day: Double, basal: Double = 1, sens: Double? = 50, hour: Double = 12) -> TherapyProfile {
        TherapyProfile(name: "P", startAt: at(day * 1440 + hour * 60), timeZone: TimeZone(identifier: "UTC"),
                       basal: [ScheduleEntry(startSeconds: 0, value: basal)], targets: [],
                       sensitivities: sens.map { [ScheduleEntry(startSeconds: 0, value: GlucoseValue(mgdL: $0))] } ?? [])
    }

    private func changes(_ p: [TherapyProfile]) -> [SettingsChange] {
        SettingsChange.find(in: ProfileHistory(p), calendar: calendar())
    }

    private func search(_ p: [TherapyProfile], change index: Int = 0, days: Int, from start: Double = -100, now: Double) -> ChangeWindows.Search {
        let c = changes(p)
        return ChangeWindows.find(for: c[index], in: c, history: ProfileHistory(p), requestedDays: days,
                                  dataStart: at(start * 1440), now: at(now * 1440), calendar: calendar())
    }

    @Test func onlyRealDifferencesCount() {
        #expect(changes([profile(0), profile(1), profile(2, sens: nil)]).isEmpty)
        let c = changes([profile(0), profile(5, basal: 1.2), profile(5, basal: 1.3, sens: 45, hour: 15)])
        #expect(c.count == 1)
        #expect(c[0].fields == [.basal, .sensitivity])
        #expect(c[0].after.basal[0].value == 1.3)
        #expect(c[0].day == span(at(5 * 1440), at(6 * 1440)))
        // Changed and changed back on the same day.
        #expect(changes([profile(0), profile(5, basal: 1.2), profile(5, hour: 15)]).isEmpty)
        // An entry that repeats the value before it changes nothing.
        let repeated = TherapyProfile(name: "P", startAt: at(1440), timeZone: nil,
                                      basal: [ScheduleEntry(startSeconds: 0, value: 1), ScheduleEntry(startSeconds: 3600, value: 1)], targets: [])
        #expect(changes([profile(0), repeated]).isEmpty)
    }

    @Test func windowsAreEqualAndLeaveOutTheDay() throws {
        let p = [profile(-60), profile(0, basal: 1.2)]
        let full = search(p, days: 14, now: 20.5)
        let w = try #require(full.windows)
        #expect(full.limits.isEmpty)
        #expect(w.before == span(at(-14 * 1440), t0))
        #expect(w.after == span(at(1440), at(15 * 1440)))

        let short = search(p, days: 14, now: 4.5)
        #expect(short.windows?.days == 3)
        #expect(short.limits == [.today])
        #expect(short.windows?.before == span(at(-3 * 1440), t0))
        #expect(search(p, days: 7, now: 1.5).windows == nil)
        #expect(search(p, days: 14, from: -2.5, now: 30).windows?.days == 2)
        #expect(search(p, days: 14, from: -2.5, now: 30).limits == [.notDownloaded])
    }

    @Test func otherChangesLimitTheWindows() {
        let p = [profile(-60), profile(0, basal: 1.2), profile(6, basal: 1.4)]
        #expect(search(p, days: 7, now: 30).windows?.days == 5)
        #expect(search(p, days: 7, now: 30).limits == [.nextChange])
        #expect(search(p, change: 1, days: 7, now: 30).limits == [.previousChange])
        // Settings before the first upload are unknown.
        let recent = [profile(-3), profile(0, basal: 1.2)]
        #expect(search(recent, days: 7, now: 30).windows?.days == 2)
        #expect(search(recent, days: 7, now: 30).limits == [.settingsUnknown])
    }

    @Test func comparisonShowsWhatElseHappened() throws {
        let p = [profile(-60), profile(0, basal: 1.2)]
        let found = try #require(search(p, days: 1, now: 5).windows)
        let samples = line([(-1440, 120), (0, 120)]) + line([(1440, 150), (2880, 150)])
        let log = TreatmentLog(
            carbs: [carb("a", -600, 40), carb("same day", 600, 99), carb("b", 2000, 60)],
            overrides: [OverrideRecord(id: "o", start: at(1500), durationMinutes: nil, name: nil, targetLow: nil, targetHigh: nil),
                        OverrideRecord(id: "o2", start: at(1560), durationMinutes: 30, name: nil, targetLow: nil, targetHigh: nil)],
            events: [LoggedEvent(id: "e", at: at(1600), kind: .sensorChange)])
        let r = SettingsComparison(change: changes(p)[0], windows: found, samples: samples, inputs: inputs(log, profiles: p), calendar: calendar())
        #expect(near(r.glucose.meanDifferenceMgdL, 30))
        #expect(near(r.contextBefore.carbGramsPerDay, 40))
        #expect(near(r.contextAfter.carbGramsPerDay, 60))
        #expect(r.contextBefore.overrideTime == 0)
        #expect(near(r.contextAfter.overrideTime, 90 * 60))
        #expect(r.contextAfter.events == [.sensorChange: 1])
        #expect(r.isShort)
        #expect(!r.isLowCoverage)
    }
}

@Suite("Data quality (ADR 0009)")
struct DataQualityTests {
    private func flags(_ s: [GlucoseSample], until end: Double) -> [QualityFlag] {
        DataQualityReport(samples: s, interval: span(t0, at(end))).flags
    }

    /// Changes a little, so it is neither unchanged nor fast.
    private func wavy(to end: Double) -> [GlucoseSample] {
        stride(from: 0.0, through: end, by: 5).map { reading($0, 120 + ($0 / 5).truncatingRemainder(dividingBy: 2) * 3) }
    }

    @Test func aCleanTraceHasNoFlags() {
        #expect(flags(wavy(to: 1440), until: 1440).isEmpty)
        #expect(flags([], until: 1440).isEmpty)
    }

    @Test func repeatedAndConflictingReadings() {
        let s = wavy(to: 60)
        let same = flags(s + [reading(10.2, 120, id: "x")], until: 60)
        #expect(same.map(\.kind) == [.duplicate])
        let other = flags(s + [reading(10, 140, id: "x")], until: 60)
        #expect(other.map(\.kind) == [.conflict])
        #expect(other.first?.highestMgdL == 140)
        // Readings a minute apart are separate readings.
        #expect(flags(stride(from: 0.0, through: 60, by: 1).map { reading($0, 120 + $0.truncatingRemainder(dividingBy: 2)) }, until: 60).isEmpty)
    }

    @Test func gapsIncludeTheEdges() {
        let s = wavy(to: 100).filter { $0.measuredAt >= at(30) && !($0.measuredAt > at(50) && $0.measuredAt < at(70)) }
        let f = flags(s, until: 120)
        #expect(f.map(\.kind) == [.gap, .gap, .gap])
        #expect(f.map { $0.duration / 60 } == [30, 20, 20])
        #expect(f.allSatisfy { $0.lowestMgdL == nil })
    }

    @Test func futureTimes() {
        let s = wavy(to: 60)
        #expect(flags(s + [reading(64, 120)], until: 60).isEmpty)
        #expect(flags(s + [reading(90, 120)], until: 60).map(\.kind) == [.future])
    }

    @Test func unchangedForAnHour() {
        #expect(flags(line([(0, 120), (60, 120)]), until: 61).map(\.kind) == [.unchanged])
        #expect(flags(line([(0, 120), (55, 120)]), until: 60).isEmpty)
        // The sensor cannot report more than its limit.
        #expect(flags(line([(0, 400), (60, 400)]), until: 61).isEmpty)
    }

    @Test func singleReadingJump() {
        var s = wavy(to: 60)
        s[6] = reading(30, 160)
        #expect(flags(s, until: 60).map(\.kind) == [.spike])
        // A step that stays is not a spike.
        #expect(flags(line([(0, 100), (25, 110)]) + line([(30, 150), (60, 160)]), until: 60).isEmpty)
    }

    @Test func fastDropAndRebound() {
        // 4 mg/dL/min down for 15 min, 15 min low, 4 mg/dL/min up.
        let both = flags(line([(0, 130), (20, 134), (35, 74), (50, 71), (65, 131), (90, 136)]), until: 90)
        #expect(both.map(\.kind) == [.dropAndRebound])
        #expect(both.first?.lowestMgdL == 71)
        // Only the drop, or a slow way back.
        #expect(flags(line([(0, 130), (20, 134), (35, 74), (90, 130)]), until: 90).isEmpty)
    }
}

@Suite("Analysis speed")
struct AnalysisSpeedTests {
    @Test func ninetyDays() {
        let days = 90
        let end = at(Double(days) * 1440)
        let samples = SyntheticCGMGenerator(seed: 3).generate(endingAt: end, hours: days * 24)
        var forecasts: [LoopForecast] = []
        for s in samples {
            forecasts.append(LoopForecast(id: s.id, issuedAt: s.measuredAt, startAt: s.measuredAt, interval: 300,
                                          valuesMgdL: Array(repeating: s.glucose.mgdL, count: 30)))
        }
        var carbs: [CarbRecord] = [], boluses: [BolusRecord] = [], temps: [TempBasalRecord] = []
        for d in 0..<days {
            let m = Double(d) * 1440
            for hour in [8.0, 12, 18] {
                carbs.append(carb("c\(d)-\(hour)", m + hour * 60))
                boluses.append(bolus("b\(d)-\(hour)", m + hour * 60))
            }
            for k in 0..<96 {
                temps.append(TempBasalRecord(id: "t\(d)-\(k)", start: at(m + Double(k) * 15), rate: 0.5, durationMinutes: 30))
            }
        }
        let i = inputs(TreatmentLog(boluses: boluses, carbs: carbs, tempBasals: temps))
        let window = span(t0, end)
        let clock = ContinuousClock()
        let time = clock.measure {
            let line = GlucoseTimeline(samples: samples, interval: window)
            let basal = BasalReconstruction(inputs: i, interval: window)
            for w in TimeWindow.defaults {
                let r = TimeWindowReport(window: w, timeline: line, basal: basal, inputs: i, interval: window, calendar: calendar())
                #expect(r.occurrences.count > 60)
            }
            #expect(MealReport(samples: samples, timeline: line, basal: basal, inputs: i, interval: window).meals.count == 270)
            #expect(ForecastEvaluation(forecasts: forecasts, samples: samples, timeline: line, log: i.log, interval: window).forecastCount > 25_000)
            _ = DataQualityReport(samples: samples, interval: window)
        }
        print("Analysis of 90 days: \(time)")
        // A generous limit for a debug build on a shared machine. It catches quadratic mistakes.
        #expect(time < .seconds(60))
    }
}

@Suite("Readings of a timeline (ADR 0016)")
struct TimelineReadingsTests {
    @Test func readingsAreMeasuredSortedAndHalfOpen() {
        let samples = [reading(10, 120), reading(0, 100), reading(5, 110), reading(5, 999, id: "zz"), reading(60, 200)]
        let line = GlucoseTimeline(samples: samples, interval: span(at(0), at(100)))
        let picked = line.readings(in: span(at(0), at(60)))
        // Sorted, one per timestamp (lowest ID), the end excluded. The isolated reading at 60 is outside.
        #expect(picked.map(\.glucose.mgdL) == [100, 110, 120])
        #expect(line.readings(in: span(at(1), at(4))).isEmpty)
        #expect(line.readings(in: span(at(0), at(61))).last?.glucose.mgdL == 200)
    }

    @Test func readingsOutsideThePartsAreLeftOut() {
        let samples = [reading(0, 100), reading(5, 110), reading(10, 120)]
        let line = GlucoseTimeline(samples: samples, interval: span(at(5), at(100)))
        #expect(line.readings(in: span(at(-10), at(100))).map(\.glucose.mgdL) == [110, 120])
        #expect(line.restricted(to: [span(at(0), at(8))]).readings(in: span(at(-10), at(100))).map(\.glucose.mgdL) == [110])
    }
}
