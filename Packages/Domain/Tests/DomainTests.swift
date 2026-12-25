import Foundation
import Testing
@testable import Domain

@Suite("Chart scale")
struct ChartScaleTests {
    private func mmol(_ values: Double...) -> [GlucoseValue] { values.map { GlucoseValue(mmolL: $0) } }
    private let rangeUpper = GlucoseValue(mmolL: 10)

    private func domain(_ scale: ChartScale, readings: [GlucoseValue], forecast: [GlucoseValue] = [],
                        labelRoom: Double? = nil) -> (low: Double, high: Double) {
        let d = scale.domain(readings: readings, forecast: forecast, rangeUpper: rangeUpper, labelRoom: labelRoom)
        return (GlucoseValue(mgdL: d.lowerBound).mmolL, GlucoseValue(mgdL: d.upperBound).mmolL)
    }

    @Test func fixedScalesDoNotMoveWithReadings() {
        for readings in [mmol(), mmol(5, 6), mmol(2.5, 15.9)] {
            let small = domain(.upTo16, readings: readings)
            #expect(abs(small.low - 2) < 1e-9 && abs(small.high - 16) < 1e-9)
            let large = domain(.upTo22, readings: readings)
            #expect(abs(large.low - 2) < 1e-9 && abs(large.high - 22) < 1e-9)
        }
    }

    @Test func labelRoomIsTheSameForAllReadings() {
        let a = domain(.upTo16, readings: mmol(5, 6), labelRoom: 0.2)
        let b = domain(.upTo16, readings: mmol(2.1, 15), labelRoom: 0.2)
        #expect(a.low == b.low && a.high == b.high)
        // One fifth of the height is below the lower limit.
        #expect(abs((2 - a.low) / (a.high - a.low) - 0.2) < 1e-9)
    }

    @Test func valuesOutsideStretchAFixedScale() {
        #expect(abs(domain(.upTo16, readings: mmol(1.8, 19)).high - 19) < 1e-9)
        #expect(abs(domain(.upTo16, readings: mmol(1.8, 19)).low - 1.8) < 1e-9)
        #expect(abs(domain(.upTo16, readings: mmol(9), forecast: mmol(17)).high - 17) < 1e-9)
    }

    @Test func automaticHoldsEveryValue() {
        let d = domain(.automatic, readings: mmol(2.2, 21), forecast: mmol(1.5), labelRoom: 0.17)
        #expect(d.low < 1.5 && d.high > 21)
        // Without readings it still shows the usual view.
        let empty = ChartScale.automatic.domain(readings: [], forecast: [], rangeUpper: rangeUpper, labelRoom: 0.17)
        #expect(empty == 40...265)
    }

    @Test func labels() {
        #expect(ChartScale.upTo16.limits?.label(in: .mmolL) == "2–16")
        #expect(ChartScale.upTo22.limits?.label(in: .mgdL) == "36–396")
        #expect(ChartScale.automatic.limits == nil)
    }

    @Test(arguments: ChartScale.allCases)
    func ticksNeverTouch(scale: ChartScale) {
        let d = scale.domain(readings: mmol(4, 12), forecast: [], rangeUpper: rangeUpper, labelRoom: 0.17)
        let ticks = scale.ticks(rangeLower: GlucoseValue(mmolL: 3.9), rangeUpper: rangeUpper, tightUpper: GlucoseValue(mmolL: 8),
                                in: d, minimumGap: 0.115)
        let gap = (d.upperBound - d.lowerBound) * 0.115
        #expect(zip(ticks, ticks.dropFirst()).allSatisfy { $1 - $0 >= gap })
        // The user's range is always labelled.
        #expect(ticks.contains(GlucoseValue(mmolL: 3.9).mgdL) && ticks.contains(rangeUpper.mgdL))
        if let top = scale.limits?.upper.mgdL { #expect(ticks.contains(top)) }
    }
}

@Suite("Chart time axis")
struct ChartTimeAxisTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func hours(_ window: Double, forecast: Double, age: Double = 3, step: Int) -> [Int] {
        ChartTimeAxis.hours(from: now.addingTimeInterval(-window * 3600), to: now.addingTimeInterval(forecast * 3600),
                            zero: now.addingTimeInterval(-age * 60), step: step)
    }

    @Test func countsFromTheReading() {
        #expect(hours(3, forecast: 1.5, step: 1) == [-2, -1, 0, 1])
        #expect(hours(3, forecast: 1.5, age: 0, step: 1) == [-3, -2, -1, 0, 1])
        // Longer views skip hours but keep 0.
        #expect(hours(24, forecast: 6, step: 4) == [-20, -16, -12, -8, -4, 0, 4])
        #expect(hours(6, forecast: 0, step: 1) == [-5, -4, -3, -2, -1, 0])
    }

    @Test func invalidInputGivesNoHours() {
        #expect(hours(3, forecast: 1, step: 0).isEmpty)
        #expect(hours(-3, forecast: 1, step: 1).isEmpty)
    }

    @Test func staleReadingCountsFromNow() {
        let latest = now.addingTimeInterval(-7200)
        #expect(ChartTimeAxis.zero(latest: latest, freshness: .stale, now: now) == now)
        #expect(ChartTimeAxis.zero(latest: nil, freshness: .noData, now: now) == now)
        let recent = now.addingTimeInterval(-240)
        #expect(ChartTimeAxis.zero(latest: recent, freshness: .current, now: now) == recent)
        #expect(ChartTimeAxis.zero(latest: recent, freshness: .warning, now: now) == recent)
    }

    @Test func labels() {
        #expect([-3, 0, 1].map(ChartTimeAxis.label(hours:)) == ["−3h", "0", "+1h"])
    }
}

@Suite("Glucose units")
struct GlucoseUnitTests {
    @Test func conversionUses18_018() {
        let v = GlucoseValue(mmolL: 10)
        #expect(abs(v.mgdL - 180.18) < 1e-9)
        #expect(abs(GlucoseValue(mgdL: 180.18).mmolL - 10) < 1e-12)
    }

    @Test(arguments: [40.0, 54, 70, 100, 180, 250, 400])
    func roundTrip(mgdL: Double) {
        let back = GlucoseValue(mmolL: GlucoseValue(mgdL: mgdL).mmolL)
        #expect(abs(back.mgdL - mgdL) < 1e-9)
    }

    @Test func formatting() {
        let v = GlucoseValue(mgdL: 126)
        #expect(v.formatted(in: .mgdL) == "126")
        #expect(v.formatted(in: .mmolL) == "7.0")
    }
}

@Suite("Reporting bands (G04 classification)")
struct GlucoseBandTests {
    @Test func exactBoundaries() {
        #expect(GlucoseBand.classify(.init(mgdL: 53.999)) == .veryLow)
        #expect(GlucoseBand.classify(.init(mgdL: 54)) == .low)
        #expect(GlucoseBand.classify(.init(mgdL: 69.999)) == .low)
        #expect(GlucoseBand.classify(.init(mgdL: 70)) == .inRange)
        #expect(GlucoseBand.classify(.init(mgdL: 180)) == .inRange)
        #expect(GlucoseBand.classify(.init(mgdL: 180.001)) == .high)
        #expect(GlucoseBand.classify(.init(mgdL: 250)) == .high)
        #expect(GlucoseBand.classify(.init(mgdL: 250.001)) == .veryHigh)
    }

    @Test func everyValueHasExactlyOneBand() {
        var previous = GlucoseBand.veryLow
        for tenth in 200...4000 {
            let band = GlucoseBand.classify(.init(mgdL: Double(tenth) / 10))
            #expect(band >= previous, "bands must be monotonic")
            previous = band
        }
    }
}

@Suite("Trend")
struct TrendTests {
    @Test func slopeClassification() {
        #expect(GlucoseTrend.fromSlope(mgdLPerMinute: 0) == .flat)
        #expect(GlucoseTrend.fromSlope(mgdLPerMinute: 1.5) == .fortyFiveUp)
        #expect(GlucoseTrend.fromSlope(mgdLPerMinute: -2.5) == .singleDown)
        #expect(GlucoseTrend.fromSlope(mgdLPerMinute: -5) == .doubleDown)
        #expect(GlucoseTrend.fromSlope(mgdLPerMinute: .nan) == .unknown)
    }
}

@Suite("Half-open intervals (T02 boundary rule)")
struct IntervalTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func endBoundaryBelongsToNextInterval() throws {
        let first = try #require(HalfOpenDateInterval(start: t0, end: t0 + 3600))
        let second = try #require(HalfOpenDateInterval(start: t0 + 3600, end: t0 + 7200))
        let event = t0 + 3600
        #expect(!first.contains(event))
        #expect(second.contains(event))
        #expect(first.contains(t0))
    }

    @Test func rejectsReversedInterval() {
        #expect(HalfOpenDateInterval(start: t0, end: t0 - 1) == nil)
    }

    @Test func intersection() throws {
        let a = try #require(HalfOpenDateInterval(start: t0, end: t0 + 100))
        let b = try #require(HalfOpenDateInterval(start: t0 + 50, end: t0 + 200))
        let c = try #require(HalfOpenDateInterval(start: t0 + 100, end: t0 + 200))
        #expect(a.intersection(b)?.duration == 50)
        #expect(a.intersection(c) == nil)
    }
}

@Suite("Freshness (display only)")
struct FreshnessTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func thresholds() {
        let p = FreshnessPolicy.default
        #expect(p.classify(sourceTimestamp: nil, now: now) == .noData)
        #expect(p.classify(sourceTimestamp: now - 9 * 60, now: now) == .current)
        #expect(p.classify(sourceTimestamp: now - 10 * 60, now: now) == .warning)
        #expect(p.classify(sourceTimestamp: now - 15 * 60, now: now) == .stale)
    }
}

@Suite("User ranges (ADR 0003)")
struct UserRangeTests {
    @Test func defaults() {
        #expect(UserRange.defaultInRange.lower.mgdL == 70)
        #expect(UserRange.defaultInRange.upper.mgdL == 180)
        #expect(UserRange.defaultTightRange.lower.mgdL == 70)
        #expect(UserRange.defaultTightRange.upper.mgdL == 140)
        #expect(UserRange.defaultTightRange.isInside(.defaultInRange))
    }

    @Test func limitsAreInclusive() {
        let r = UserRange.defaultInRange
        #expect(r.contains(.init(mgdL: 70)))
        #expect(r.contains(.init(mgdL: 180)))
        #expect(!r.contains(.init(mgdL: 69.999)))
        #expect(!r.contains(.init(mgdL: 180.001)))
    }

    @Test func rejectsInvalidRanges() {
        #expect(UserRange(lower: .init(mgdL: 180), upper: .init(mgdL: 70)) == nil)
        #expect(UserRange(lower: .init(mgdL: 100), upper: .init(mgdL: 100)) == nil)
        #expect(UserRange(lower: .init(mgdL: 30), upper: .init(mgdL: 100)) == nil)
        #expect(UserRange(lower: .init(mgdL: 70), upper: .init(mgdL: 450)) == nil)
        #expect(UserRange(lower: .init(mmolL: 4.0), upper: .init(mmolL: 8.0)) != nil)
    }

    @Test func insideCheck() throws {
        let wide = try #require(UserRange(lower: .init(mgdL: 70), upper: .init(mgdL: 180)))
        let tight = try #require(UserRange(lower: .init(mmolL: 4.0), upper: .init(mmolL: 8.0)))
        let lowTight = try #require(UserRange(lower: .init(mgdL: 60), upper: .init(mgdL: 140)))
        let highTight = try #require(UserRange(lower: .init(mgdL: 80), upper: .init(mgdL: 200)))
        #expect(tight.isInside(wide))
        #expect(wide.isInside(wide))
        #expect(!lowTight.isInside(wide))
        #expect(!highTight.isInside(wide))
        #expect(!wide.isInside(tight))
    }

    @Test func labels() {
        #expect(UserRange.defaultInRange.label(in: .mmolL) == "3.9–10.0")
        #expect(UserRange.defaultTightRange.label(in: .mmolL) == "3.9–7.8")
        #expect(UserRange.defaultInRange.label(in: .mgdL) == "70–180")
    }
}

@Suite("Editable freshness thresholds and polling")
struct FreshnessSettingsTests {
    @Test func validPolicies() throws {
        let p = try #require(FreshnessPolicy(warningMinutes: 10, staleMinutes: 15))
        #expect(p == .default)
        #expect(p.warningMinutes == 10 && p.staleMinutes == 15)
        #expect(FreshnessPolicy(warningMinutes: 5, staleMinutes: 60) != nil)
    }

    @Test(arguments: [(4, 15), (10, 61), (15, 15), (20, 10), (0, 0)])
    func invalidPolicies(warning: Int, stale: Int) {
        #expect(FreshnessPolicy(warningMinutes: warning, staleMinutes: stale) == nil)
    }

    @Test func customThresholdsClassify() throws {
        let p = try #require(FreshnessPolicy(warningMinutes: 6, staleMinutes: 8))
        let t = Date(timeIntervalSince1970: 0)
        #expect(p.classify(sourceTimestamp: t, now: t.addingTimeInterval(5 * 60)) == .current)
        #expect(p.classify(sourceTimestamp: t, now: t.addingTimeInterval(6 * 60)) == .warning)
        #expect(p.classify(sourceTimestamp: t, now: t.addingTimeInterval(8 * 60)) == .stale)
    }

    @Test func pollingDefaultsToOneMinute() {
        #expect(PollingInterval.default.seconds == 60)
        #expect(PollingInterval.allCases.map(\.rawValue) == [30, 60, 120, 300])
    }
}

@Suite("Range status on Live (ADR 0006, display only)")
struct RangeStatusTests {
    @Test func shortTitlesForTheWidget() {
        #expect(RangeStatus.veryLow.shortTitle == "Very low")
        #expect(RangeStatus.low.shortTitle == "Below range")
        #expect(RangeStatus.inRange.shortTitle == "In range")
        #expect(RangeStatus.high.shortTitle == "Above range")
        #expect(RangeStatus.veryHigh.shortTitle == "Very high")
    }

    let range = UserRange.defaultInRange          // 70–180 mg/dL, shown 3.9–10.0
    let owner = UserRange(lower: .init(mmolL: 3.9), upper: .init(mmolL: 10.0))!

    @Test func ownerExampleIsAboveRange() {
        #expect(RangeStatus.classify(.init(mmolL: 10.3), range: owner, unit: .mmolL) == .high)
        #expect(RangeStatus.classify(.init(mmolL: 10.3), range: owner, unit: .mmolL).title(range: owner, unit: .mmolL)
                == "Above your range (10.0)")
    }

    @Test func limitsAreInRangeAsShown() {
        // 180.5 mg/dL shows as 10.0 mmol/L: never "above 10.0" while the numeral reads 10.0.
        #expect(RangeStatus.classify(.init(mgdL: 180.5), range: range, unit: .mmolL) == .inRange)
        #expect(RangeStatus.classify(.init(mgdL: 180), range: range, unit: .mgdL) == .inRange)
        #expect(RangeStatus.classify(.init(mgdL: 181), range: range, unit: .mgdL) == .high)
        #expect(RangeStatus.classify(.init(mgdL: 70), range: range, unit: .mgdL) == .inRange)
        #expect(RangeStatus.classify(.init(mgdL: 69), range: range, unit: .mgdL) == .low)
    }

    @Test func veryLowAndVeryHighUseStandardLimits() {
        #expect(RangeStatus.classify(.init(mgdL: 53), range: range, unit: .mgdL) == .veryLow)
        #expect(RangeStatus.classify(.init(mgdL: 54), range: range, unit: .mgdL) == .low)
        #expect(RangeStatus.classify(.init(mgdL: 250), range: range, unit: .mgdL) == .high)
        #expect(RangeStatus.classify(.init(mgdL: 251), range: range, unit: .mgdL) == .veryHigh)
        #expect(RangeStatus.classify(.init(mmolL: 2.8), range: range, unit: .mmolL).title(range: range, unit: .mmolL)
                == "Very low (below 3.0)")
        #expect(RangeStatus.classify(.init(mmolL: 15.2), range: range, unit: .mmolL).title(range: range, unit: .mmolL)
                == "Very high (above 13.9)")
    }

    @Test func veryHighNeedsToBeOutsideYourRangeToo() throws {
        let wide = try #require(UserRange(lower: .init(mgdL: 50), upper: .init(mgdL: 270)))
        #expect(RangeStatus.classify(.init(mgdL: 260), range: wide, unit: .mgdL) == .inRange)
        #expect(RangeStatus.classify(.init(mgdL: 52), range: wide, unit: .mgdL) == .inRange)
    }

    @Test func wording() {
        #expect(RangeStatus.inRange.title(range: range, unit: .mmolL) == "In your range (3.9–10.0)")
        #expect(RangeStatus.low.title(range: range, unit: .mgdL) == "Below your range (70)")
        #expect(RangeStatus.high.spoken(range: range, unit: .mmolL) == "above your range of 3.9 to 10.0")
        #expect(RangeStatus.veryLow.isVery && RangeStatus.veryLow.isLow && !RangeStatus.high.isLow)
    }
}

@Suite("Nearest reading")
struct NearestReadingTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func sample(_ minutes: Double, _ mgdL: Double) -> GlucoseSample {
        GlucoseSample(id: "s\(minutes)", measuredAt: t0.addingTimeInterval(minutes * 60),
                      glucose: GlucoseValue(mgdL: mgdL), trend: .flat, source: "synthetic")
    }

    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    @Test func noReadingsGivesNil() {
        #expect(GlucoseSample.nearest(to: t0, in: []) == nil)
    }

    @Test func picksTheClosestReading() {
        let s = [sample(0, 100), sample(5, 110), sample(10, 120)]
        #expect(GlucoseSample.nearest(to: at(1), in: s)?.id == "s0.0")
        #expect(GlucoseSample.nearest(to: at(3), in: s)?.id == "s5.0")
        #expect(GlucoseSample.nearest(to: at(5), in: s)?.id == "s5.0")
        #expect(GlucoseSample.nearest(to: at(9), in: s)?.id == "s10.0")
    }

    @Test func aTieGoesToTheOlderReading() {
        let s = [sample(0, 100), sample(5, 110)]
        #expect(GlucoseSample.nearest(to: at(2.5), in: s)?.id == "s0.0")
    }

    @Test func outsideTheReadingsGivesTheFirstOrLast() {
        let s = [sample(0, 100), sample(5, 110)]
        #expect(GlucoseSample.nearest(to: at(-30), in: s)?.id == "s0.0")
        #expect(GlucoseSample.nearest(to: at(90), in: s)?.id == "s5.0")
    }

    @Test func aGapIsNotInterpolated() {
        // 60 minutes without readings: the point in the gap gets the reading at its nearer edge.
        let s = [sample(0, 100), sample(60, 200)]
        let picked = GlucoseSample.nearest(to: at(40), in: s)
        #expect(picked?.id == "s60.0" && picked?.glucose.mgdL == 200)
    }
}

@Suite("Range line")
struct RangeLineTests {
    private let range = UserRange.defaultInRange // 70–180

    private func line(_ values: [Double]) -> [RangeLine.Point] {
        values.enumerated().map { RangeLine.Point(x: Double($0.offset) * 5, mgdL: $0.element) }
    }

    @Test func noPointsGiveNoRuns() {
        #expect(RangeLine.runs([], range: range).isEmpty)
    }

    @Test func oneReadingIsOneRunInItsZone() {
        #expect(RangeLine.runs(line([200]), range: range).map(\.zone) == [.above])
        #expect(RangeLine.runs(line([60]), range: range).map(\.zone) == [.below])
        #expect(RangeLine.runs(line([100]), range: range).map(\.zone) == [.within])
    }

    @Test func aLineInRangeStaysWhole() {
        let points = line([100, 120, 90])
        let runs = RangeLine.runs(points, range: range)
        #expect(runs.map(\.zone) == [.within])
        #expect(runs.first?.points == points)
    }

    @Test func splitsWhereTheLineMeetsTheLimit() {
        // 160 to 200 in 5 minutes: 180 is halfway.
        let runs = RangeLine.runs(line([160, 200]), range: range)
        #expect(runs.map(\.zone) == [.within, .above])
        #expect(runs[0].points.last == RangeLine.Point(x: 2.5, mgdL: 180))
        #expect(runs[1].points.first == runs[0].points.last)
        #expect(runs.map(\.id) == [0, 1])
    }

    @Test func aFastChangeCrossesBothLimits() {
        let up = RangeLine.runs(line([60, 190]), range: range)
        #expect(up.map(\.zone) == [.below, .within, .above])
        #expect(up[1].points.map(\.mgdL) == [70, 180])
        let down = RangeLine.runs(line([190, 60]), range: range)
        #expect(down.map(\.zone) == [.above, .within, .below])
        #expect(down[1].points.map(\.mgdL) == [180, 70])
    }

    @Test func theLimitsBelongToTheRange() {
        #expect(RangeLine.runs(line([180, 180, 70]), range: range).map(\.zone) == [.within])
        // Touching the limit from above does not start a run in range.
        #expect(RangeLine.runs(line([200, 180, 200]), range: range).map(\.zone) == [.above])
        #expect(RangeLine.runs(line([150, 180, 200]), range: range).map(\.zone) == [.within, .above])
    }

    @Test func noReadingIsLostOrMoved() {
        let points = line([100, 190, 210, 150, 60, 65, 120])
        let runs = RangeLine.runs(points, range: range)
        #expect(runs.map(\.zone) == [.within, .above, .within, .below, .within])
        let drawn = Set(runs.flatMap(\.points))
        #expect(points.allSatisfy(drawn.contains))
        for (a, b) in zip(runs, runs.dropFirst()) { #expect(a.points.last == b.points.first) }
    }

    @Test func statusGivesTheZone() {
        #expect([RangeStatus.veryLow, .low, .inRange, .high, .veryHigh].map(\.zone) == [.below, .below, .within, .above, .above])
    }
}
