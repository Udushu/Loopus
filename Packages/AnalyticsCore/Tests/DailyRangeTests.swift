import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// Time in range for each day (ADR 0015). Synthetic data only.

private func calendar(_ id: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: id)!
    return c
}

private let utc = calendar("UTC")
/// 2026-01-05, a Monday.
private let monday = Date(timeIntervalSince1970: 1_767_571_200)

private func at(day: Int, hour: Double = 0) -> Date { monday.addingTimeInterval(Double(day) * 86_400 + hour * 3600) }

private func interval(_ start: Date, _ end: Date) -> HalfOpenDateInterval { HalfOpenDateInterval(start: start, end: end)! }

/// A reading every 5 minutes, both ends included.
private func series(_ start: Date, _ end: Date, _ value: (Date) -> Double) -> [GlucoseSample] {
    stride(from: start.timeIntervalSince1970, through: end.timeIntervalSince1970, by: 300).map { t in
        let date = Date(timeIntervalSince1970: t)
        return GlucoseSample(id: "r\(Int(t))", measuredAt: date, glucose: GlucoseValue(mgdL: value(date)), trend: .flat, source: "test")
    }
}

private func near(_ a: Double?, _ b: Double, _ tolerance: Double = 1e-6) -> Bool {
    a.map { abs($0 - b) <= tolerance } ?? false
}

@Suite("Daily time in range")
struct DailyRangeTests {
    @Test func eachDayIsItsOwnReport() {
        let values = [100.0, 200, 60]
        let samples = series(at(day: 0), at(day: 3)) { values[min(2, Int($0.timeIntervalSince(monday) / 86_400))] }
        let window = interval(at(day: 0), at(day: 3))
        let daily = DailyRange(samples: samples, interval: window, calendar: utc)
        #expect(daily.days.map(\.id) == [at(day: 0), at(day: 1), at(day: 2)])
        // The line between 23:55 and midnight crosses the limits, so the first two days are not exact.
        #expect(near(daily.days[0].report.bandPercent(.inRange), 100, 0.4))
        #expect(near(daily.days[1].report.aboveRangePercent, 100, 0.4))
        #expect(near(daily.days[2].report.belowRangePercent, 100))
        #expect(daily.days.allSatisfy { $0.isWholeDay && !$0.isPartial })
        // The same as a report over the whole timeline cut to the day.
        let timeline = GlucoseTimeline(samples: samples, interval: window)
        for day in daily.days {
            let expected = GlucoseReport(timeline: timeline.restricted(to: [day.interval]))
            for band in GlucoseBand.allCases {
                #expect(near(day.report.bandPercent(band), expected.bandPercent(band)!))
            }
        }
    }

    @Test func runningFigureUsesAllReadingsNotDailyAverages() {
        // Six days in range, then half a day high: 144 of 156 observed hours.
        let samples = series(at(day: 0), at(day: 6)) { _ in 100 } + series(at(day: 6, hour: 12), at(day: 7)) { _ in 200 }
        let daily = DailyRange(samples: samples, interval: interval(at(day: 0), at(day: 7)), calendar: utc)
        #expect(near(daily.days[6].runningInRangePercent, 144.0 / 156 * 100))
        #expect(daily.days[6].isPartial, "Half of the day has no readings")
        // Day 4 has readings for 4 of 7 days (57%), day 5 for 5 of 7 (71%).
        #expect(daily.days[3].runningInRangePercent == nil)
        #expect(near(daily.days[4].runningInRangePercent, 100))
    }

    @Test func runningFigureReadsTheDaysBeforeTheWindow() {
        let window = interval(at(day: 6), at(day: 7))
        let fetch = DailyRange.fetchInterval(for: window, calendar: utc)
        #expect(fetch.start <= at(day: 0))
        #expect(fetch.end > at(day: 7))
        let samples = series(at(day: 0), at(day: 7)) { $0 < at(day: 6) ? 200 : 100 }
        let daily = DailyRange(samples: samples, interval: window, calendar: utc)
        #expect(daily.days.count == 1)
        #expect(near(daily.days[0].report.bandPercent(.inRange), 100))
        #expect(near(daily.days[0].runningInRangePercent, 100.0 / 7, 0.1))
    }

    @Test func todayEndsNow() {
        let now = at(day: 2, hour: 9.5)
        let window = ReportWindow.wholeDays(3, now: now, calendar: utc)
        #expect(window == interval(at(day: 0), now))
        let daily = DailyRange(samples: series(at(day: 0), now) { _ in 100 }, interval: window, calendar: utc)
        #expect(daily.days.map(\.isWholeDay) == [true, true, false])
        #expect(near(daily.days[2].report.coveragePercent, 100), "Time still to come is not missing")
        #expect(daily.days[2].isPartial)
    }

    @Test func aDayWithoutReadingsIsUnavailableNotZero() {
        let samples = series(at(day: 0), at(day: 1)) { _ in 100 } + series(at(day: 2), at(day: 3)) { _ in 100 }
        let daily = DailyRange(samples: samples, interval: interval(at(day: 0), at(day: 3)), calendar: utc)
        #expect(daily.days.count == 3)
        #expect(daily.days[1].report.bandPercent(.inRange) == nil)
        #expect(daily.days[1].report.belowRangePercent == nil)
        #expect(daily.days[1].report.aboveRangePercent == nil)
        #expect(daily.hasObservations)
        #expect(!DailyRange(samples: [], interval: interval(at(day: 0), at(day: 3)), calendar: utc).hasObservations)
    }

    @Test func weeksStartOnMonday() {
        // Saturday to the Tuesday after next: 2, 7 and 2 days.
        let samples = series(at(day: 5), at(day: 16)) { $0 < at(day: 7) ? 200 : 100 }
        let daily = DailyRange(samples: samples, interval: interval(at(day: 5), at(day: 16)), calendar: utc)
        #expect(daily.weeks.map(\.days.count) == [2, 7, 2])
        #expect(daily.weeks.map(\.isWholeWeek) == [false, true, false])
        #expect(daily.weeks[1].id == at(day: 7))
        // The line falls from 200 to 100 in the last 5 minutes, and 4 of them are at or below 180.
        #expect(near(daily.weeks[0].report.aboveRangePercent, (2880.0 - 4) / 2880 * 100))
        #expect(near(daily.weeks[1].report.bandPercent(.inRange), 100))
    }

    @Test func clockChangeDaysHaveTheirOwnLength() {
        let london = calendar("Europe/London")
        let noon = london.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 12))!
        let window = ReportWindow.wholeDays(3, now: noon, calendar: london)
        let daily = DailyRange(samples: series(window.start, noon) { _ in 100 }, interval: window, calendar: london)
        #expect(daily.days.map { $0.report.requestedDuration / 3600 } == [24, 23, 12])
        #expect(daily.days[1].isWholeDay)
        #expect(near(daily.days[1].report.coveragePercent, 100))
    }
}
