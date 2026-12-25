import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// The Home Screen widget glance (ADR 0018). Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_571_200)
private let range = UserRange.defaultInRange

private func reading(_ minutes: Double, _ mgdL: Double, trend: GlucoseTrend = .flat, id: String? = nil) -> GlucoseSample {
    GlucoseSample(id: id ?? "r\(Int(minutes))", measuredAt: t0.addingTimeInterval(minutes * 60),
                  glucose: GlucoseValue(mgdL: mgdL), trend: trend, source: "synthetic")
}

private func glance(_ samples: [GlucoseSample], nowMinutes: Double, unit: GlucoseUnit = .mgdL) -> GlucoseGlance {
    GlucoseGlance(samples: samples, now: t0.addingTimeInterval(nowMinutes * 60), range: range, unit: unit, policy: .default)
}

@Suite struct GlucoseGlanceTests {
    @Test func noReadingIsNoDataNeverZero() {
        let g = glance([], nowMinutes: 0)
        #expect(g.latest == nil)
        #expect(g.freshness == .noData)
        #expect(g.rangeStatus == nil)
        #expect(g.trend == nil)
        #expect(g.ageMinutes == nil)
        #expect(g.chart.isEmpty)
    }

    @Test func currentReadingHasStatusTrendAndChange() {
        let g = glance([reading(-5, 120), reading(0, 130, trend: .fortyFiveUp)], nowMinutes: 3)
        #expect(g.latest?.glucose.mgdL == 130)
        #expect(g.freshness == .current)
        #expect(g.rangeStatus == .inRange)
        #expect(g.trend == .fortyFiveUp)
        #expect(g.ageMinutes == 3)
        #expect(abs((g.changePer5MinutesMgdL ?? 0) - 10) < 1e-9)
    }

    @Test func warningKeepsStatusAndStaleHidesIt() {
        let samples = [reading(0, 260, trend: .singleUp)]
        let warning = glance(samples, nowMinutes: 10)
        #expect(warning.freshness == .warning)
        #expect(warning.rangeStatus == .veryHigh)
        #expect(warning.trend == .singleUp)

        let stale = glance(samples, nowMinutes: 15)
        #expect(stale.freshness == .stale)
        #expect(stale.isStale)
        #expect(stale.latest?.glucose.mgdL == 260)
        #expect(stale.rangeStatus == nil)
        #expect(stale.trend == nil)
        #expect(stale.changePer5MinutesMgdL == nil)
        #expect(stale.ageMinutes == 15)
    }

    @Test func statusAgreesWithTheShownValue() {
        // 180.4 mg/dL shows as "180", which is in a 70–180 range.
        #expect(glance([reading(0, 180.4)], nowMinutes: 1).rangeStatus == .inRange)
        #expect(glance([reading(0, 69)], nowMinutes: 1).rangeStatus == .low)
        #expect(glance([reading(0, 50)], nowMinutes: 1).rangeStatus == .veryLow)
    }

    @Test func noChangeAcrossAGap() {
        let g = glance([reading(-15, 100), reading(0, 130)], nowMinutes: 1)
        #expect(g.changePer5MinutesMgdL == nil)
        #expect(g.rangeStatus == .inRange)
    }

    @Test func futureReadingsAreIgnoredAndDuplicatesDropped() {
        let samples = [reading(0, 140), reading(0, 140), reading(-5, 135), reading(6, 400, id: "future")]
        let g = glance(samples, nowMinutes: 1)
        #expect(g.latest?.glucose.mgdL == 140)
        #expect(g.chart.map(\.id) == ["r-5", "r0"])
    }

    @Test func chartKeepsTheLastThreeHoursOldestFirst() {
        let samples = stride(from: 0.0, through: 240, by: 5).map { reading(-$0, 100 + $0) }
        let g = glance(samples, nowMinutes: 0)
        #expect(g.chart.first?.measuredAt == t0.addingTimeInterval(-180 * 60))
        #expect(g.chart.last?.measuredAt == t0)
        #expect(g.chart.count == 37)
    }

    @Test func redrawsEveryMinuteOfTheReadingsAge() {
        let latest = t0
        let now = t0.addingTimeInterval(90)
        let dates = GlucoseGlance.redrawDates(latest: latest, now: now, span: 600)
        #expect(dates.first == now)
        #expect(dates.dropFirst().first == t0.addingTimeInterval(120))
        #expect(dates.last == t0.addingTimeInterval(660))
        // The stale threshold (15 min) is one of the dates when it falls inside the span.
        let long = GlucoseGlance.redrawDates(latest: latest, now: now)
        #expect(long.contains(t0.addingTimeInterval(15 * 60)))
        #expect(long.contains(t0.addingTimeInterval(10 * 60)))
    }

    @Test func redrawWithoutAReadingIsNow() {
        #expect(GlucoseGlance.redrawDates(latest: nil, now: t0) == [t0])
    }
}
