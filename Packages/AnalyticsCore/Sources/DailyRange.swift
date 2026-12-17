import Foundation
import Domain

/// Time in range for each local day, with a running figure over 7 days (spec R02, ADR 0015).
///
/// Each day is a `GlucoseReport` of that day alone, so every rule of `glucose.report` holds: weighted by
/// time, gaps are missing time, and a day without readings has no percentage. Descriptive only.
public struct DailyRange: Sendable, Equatable {
    public static let metricID = "glucose.daily"
    public static let metricVersion = 1
    /// Calendar days in the running figure, the day itself included.
    public static let runningDays = 7

    public struct Day: Sendable, Equatable, Identifiable {
        /// The local day, cut to the window. Today ends now.
        public let interval: HalfOpenDateInterval
        /// False for today and for any other day that the window cuts.
        public let isWholeDay: Bool
        public let report: GlucoseReport
        /// Time in the standard range over this day and the 6 before it, from all their readings together.
        /// Not an average of daily percentages. Nil when those days have less than 70% coverage.
        public let runningInRangePercent: Double?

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

    /// `samples` must cover `fetchInterval(for:calendar:)`, or the running figure of the first days is missing.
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
            let running = report(HalfOpenDateInterval(start: Self.runningStart(for: part.start, calendar: calendar), end: part.end)!)
            return Day(interval: part, isWholeDay: part.start == midnight && part.end == next, report: report(part),
                       runningInRangePercent: running.isLowConfidence ? nil : running.bandPercent(.inRange))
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

    /// Readings needed for `interval`: the 6 days before it for the running figure, and one gap length either side.
    public static func fetchInterval(for interval: HalfOpenDateInterval, calendar: Calendar) -> HalfOpenDateInterval {
        ReportWindow.fetchInterval(for: HalfOpenDateInterval(start: runningStart(for: interval.start, calendar: calendar), end: interval.end)!)
    }

    private static func runningStart(for date: Date, calendar: Calendar) -> Date {
        let midnight = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1 - runningDays, to: midnight) ?? midnight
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
