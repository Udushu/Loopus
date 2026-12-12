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
