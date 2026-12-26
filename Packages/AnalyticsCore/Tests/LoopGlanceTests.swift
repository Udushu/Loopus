import Domain
import Foundation
import Testing
@testable import AnalyticsCore

// What the widget shows from Loop (ADR 0019). Synthetic values only.

@Suite struct LoopGlanceTests {
    let now = Date(timeIntervalSince1970: 1_767_225_600)

    private func report(minutesAgo: Double, iob: Double? = 1.25, values: [Double] = Array(repeating: 110, count: 25)) -> LoopReport {
        let at = now.addingTimeInterval(-minutesAgo * 60)
        return LoopReport(id: "syn-ds", cycleAt: at, iobUnits: iob, forecastStart: at, forecastInterval: 300, forecastMgdL: values)
    }

    @Test func currentReportShowsIOBAgeAndOneHourOfForecast() {
        let g = LoopGlance(report: report(minutesAgo: 3), now: now, policy: .default)
        #expect(g.iobUnits == 1.25)
        #expect(g.ageMinutes == 3)
        #expect(g.freshness == .current)
        // 25 points 5 minutes apart cover 2 hours; one hour is 13 points.
        #expect(g.forecast.count == 13)
        #expect(g.forecastEnd?.date == now.addingTimeInterval(57 * 60))
    }

    @Test func negativeIOBIsKept() {
        let g = LoopGlance(report: report(minutesAgo: 1, iob: -0.35), now: now, policy: .default)
        #expect(g.iobUnits == -0.35)
    }

    @Test func staleReportKeepsIOBButDropsTheForecast() {
        let g = LoopGlance(report: report(minutesAgo: 24), now: now, policy: .default)
        #expect(g.isStale)
        #expect(g.iobUnits == 1.25)
        #expect(g.ageMinutes == 24)
        #expect(g.forecast.isEmpty)
    }

    @Test func missingIOBIsNilNotZero() {
        let g = LoopGlance(report: report(minutesAgo: 2, iob: nil), now: now, policy: .default)
        #expect(g.iobUnits == nil)
        #expect(!g.forecast.isEmpty)
    }

    @Test func noReportIsNoData() {
        let g = LoopGlance(report: nil, now: now, policy: .default)
        #expect(g.freshness == .noData)
        #expect(g.iobUnits == nil)
        #expect(g.ageMinutes == nil)
        #expect(g.forecast.isEmpty)
    }

    @Test func reportFromTheFutureIsIgnored() {
        let g = LoopGlance(report: report(minutesAgo: -30), now: now, policy: .default)
        #expect(g.freshness == .noData)
    }
}
