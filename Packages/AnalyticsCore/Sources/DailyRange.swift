import Foundation
import Domain

/// Time in the standard bands for each local day (spec R02, ADR 0015, ADR 0021).
///
/// Each day is a `GlucoseReport` of that day alone, so every rule of `glucose.report` holds: weighted by
/// time, gaps are missing time, and a day without readings has no percentage. Descriptive only.
public struct DailyRange: Sendable, Equatable {
    public static let metricID = "glucose.daily"
    public static let metricVersion = 2

    public struct Day: Sendable, Equatable, Identifiable {
        /// The local day, cut to the window. Today ends now.
        public let interval: HalfOpenDateInterval
        /// False for today and for any other day that the window cuts.
        public let isWholeDay: Bool
        public let report: GlucoseReport

        public var id: Date { interval.start }
        /// The figure does not stand for a whole day: the day is cut or has less than 70% coverage.
        public var isPartial: Bool { !isWholeDay || report.isLowConfidence }
    }

    /// Days of one week, Monday to Sunday, that lie in the window.
    public struct Week: Sendable, Equatable, Identifiable {
        public let days: [Day]
        /// All days of the week in the window together.
        public let report: GlucoseReport
        public var id: Date { days[0].id }
        public var isWholeWeek: Bool { days.count == 7 }
    }

    /// Oldest first.
    public let days: [Day]
    /// Oldest first. The first and last may be short.
    public let weeks: [Week]

    public var hasObservations: Bool { days.contains { $0.report.hasObservations } }

    /// `samples` must cover `ReportWindow.fetchInterval(for: interval)`.
    public init(samples: [GlucoseSample], interval: HalfOpenDateInterval, calendar: Calendar,
                inRange: UserRange? = nil, tightRange: UserRange? = nil) {
        let readings = GlucoseTimeline.uniqueReadings(samples)

        // Only the readings near the interval, so that 90 days stay fast.
        func report(_ part: HalfOpenDateInterval) -> GlucoseReport {
            let near = ReportWindow.fetchInterval(for: part)
            let first = SortedSearch.firstIndex(count: readings.count) { readings[$0].measuredAt >= near.start }
            let last = SortedSearch.firstIndex(count: readings.count) { readings[$0].measuredAt >= near.end }
            return GlucoseReport(timeline: GlucoseTimeline(samples: Array(readings[first..<last]), interval: part),
                                 inRange: inRange, tightRange: tightRange)
        }

        days = ReportWindow.localDays(in: interval, calendar: calendar).map { part in
            let midnight = calendar.startOfDay(for: part.start)
            let next = calendar.date(byAdding: .day, value: 1, to: midnight)
            return Day(interval: part, isWholeDay: part.start == midnight && part.end == next, report: report(part))
        }

        var groups: [[Day]] = []
        for day in days {
            // Sunday is 1 and Monday is 2, whatever the first weekday of the calendar is.
            if groups.isEmpty || calendar.component(.weekday, from: day.interval.start) == 2 {
                groups.append([day])
            } else {
                groups[groups.count - 1].append(day)
            }
        }
        weeks = groups.map { group in
            Week(days: group, report: report(HalfOpenDateInterval(start: group[0].interval.start, end: group[group.count - 1].interval.end)!))
        }
    }
}

public extension GlucoseReport {
    /// Very low and low together, or nil when nothing was observed.
    var belowRangePercent: Double? { sum(.veryLow, .low) }
    /// High and very high together, or nil when nothing was observed.
    var aboveRangePercent: Double? { sum(.high, .veryHigh) }

    private func sum(_ a: GlucoseBand, _ b: GlucoseBand) -> Double? {
        guard let x = bandPercent(a), let y = bandPercent(b) else { return nil }
        return x + y
    }
}
