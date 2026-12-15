import Foundation
import Domain

/// One local day of the timeline for the daily overlay chart (spec R02).
/// Each segment is a run of joined pieces; a gap starts a new segment.
public struct DailyTrace: Sendable, Equatable, Identifiable {
    public struct Point: Sendable, Equatable {
        /// Minutes after local midnight, by the clock. In a repeated DST hour the clock goes back.
        public let minuteOfDay: Double
        public let mgdL: Double
    }

    public let dayStart: Date
    public let segments: [[Point]]
    public var id: Date { dayStart }

    /// One trace per local day that has observed time. Oldest first.
    public static func traces(_ timeline: GlucoseTimeline, calendar: Calendar) -> [DailyTrace] {
        var result: [DailyTrace] = []
        for part in timeline.parts {
            for day in ReportWindow.localDays(in: part, calendar: calendar) {
                let pieces = timeline.pieces.compactMap { $0.clipped(to: day) }
                guard !pieces.isEmpty else { continue }
                var segments: [[Point]] = []
                var current: [Point] = []
                var lastEnd: Date?
                for p in pieces {
                    if let lastEnd, lastEnd != p.start {
                        segments.append(current)
                        current = []
                    }
                    if current.isEmpty { current.append(point(p.start, p.startMgdL, calendar)) }
                    current.append(point(p.end, p.endMgdL, calendar, dayEnd: p.end == day.end))
                    lastEnd = p.end
                }
                if !current.isEmpty { segments.append(current) }
                result.append(DailyTrace(dayStart: calendar.startOfDay(for: day.start), segments: segments))
            }
        }
        return result
    }

    private static func point(_ t: Date, _ v: Double, _ calendar: Calendar, dayEnd: Bool = false) -> Point {
        // The end of a day is midnight of the next day: plot it at 24:00, not 00:00.
        let c = calendar.dateComponents([.hour, .minute, .second], from: t)
        if dayEnd, (c.hour ?? 0) == 0, (c.minute ?? 0) == 0, (c.second ?? 0) == 0 {
            return Point(minuteOfDay: 1440, mgdL: v)
        }
        let minutes = Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) + Double(c.second ?? 0) / 60
        return Point(minuteOfDay: minutes, mgdL: v)
    }
}

/// Time in each standard band for each local hour of the day, added up over the window (spec R02).
public struct HourlyDistribution: Sendable, Equatable {
    public static let metricID = "glucose.hourly"
    public static let metricVersion = 1

    public struct Hour: Sendable, Equatable, Identifiable {
        public let hour: Int
        public let bandDurations: [GlucoseBand: TimeInterval]
        public let observedDuration: TimeInterval
        public var id: Int { hour }

        /// Percentage of this hour's observed time, or nil when nothing was observed.
        public func percent(_ band: GlucoseBand) -> Double? {
            guard observedDuration > 0 else { return nil }
            return (bandDurations[band] ?? 0) / observedDuration * 100
        }
    }

    public let hours: [Hour]

    public init(timeline: GlucoseTimeline, calendar: Calendar) {
        var bands = Array(repeating: [GlucoseBand: TimeInterval](), count: 24)
        var observed = Array(repeating: TimeInterval(0), count: 24)
        let zone = calendar.timeZone
        for piece in timeline.pieces {
            var start = piece.start
            while start < piece.end {
                // Local clock arithmetic with the UTC offset in effect at `start`. Clock changes happen
                // on the hour, so the next local hour boundary is still found correctly.
                let offset = Double(zone.secondsFromGMT(for: start))
                let local = start.timeIntervalSince1970 + offset
                let boundary = Date(timeIntervalSince1970: ((local / 3600).rounded(.down) + 1) * 3600 - offset)
                let end = min(piece.end, boundary)
                guard end > start, let interval = HalfOpenDateInterval(start: start, end: end),
                      let sub = piece.clipped(to: interval) else { break }
                let secondsOfDay = local - (local / 86_400).rounded(.down) * 86_400
                let hour = min(23, max(0, Int(secondsOfDay / 3600)))
                observed[hour] += sub.duration
                for band in GlucoseBand.allCases {
                    bands[hour][band, default: 0] += sub.time(in: band)
                }
                start = end
            }
        }
        hours = (0..<24).map { Hour(hour: $0, bandDurations: bands[$0], observedDuration: observed[$0]) }
    }
}

/// The window split into weekdays and weekends by local calendar day (spec R02).
public struct WeekdayWeekendSplit: Sendable, Equatable {
    public let weekdays: GlucoseReport
    public let weekends: GlucoseReport

    public init(timeline: GlucoseTimeline, calendar: Calendar, inRange: UserRange? = nil, tightRange: UserRange? = nil) {
        var weekdayParts: [HalfOpenDateInterval] = []
        var weekendParts: [HalfOpenDateInterval] = []
        for part in timeline.parts {
            for day in ReportWindow.localDays(in: part, calendar: calendar) {
                if calendar.isDateInWeekend(day.start) { weekendParts.append(day) } else { weekdayParts.append(day) }
            }
        }
        weekdays = GlucoseReport(timeline: timeline.restricted(to: weekdayParts), inRange: inRange, tightRange: tightRange)
        weekends = GlucoseReport(timeline: timeline.restricted(to: weekendParts), inRange: inRange, tightRange: tightRange)
    }
}
