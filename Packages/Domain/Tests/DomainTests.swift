import Foundation
import Testing
@testable import Domain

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
