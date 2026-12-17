import Foundation
import Domain

/// The preset report lengths of spec R01.
public enum ReportPreset: Int, CaseIterable, Sendable, Hashable, Codable {
    case day1 = 1
    case days3 = 3
    case days7 = 7
    case days14 = 14
    case days30 = 30
    case days90 = 90

    public var days: Int { rawValue }
    public var title: String { "\(rawValue)d" }
}

/// Report windows aware of local calendar days (spec §5, T01, T02). All windows are half-open.
public enum ReportWindow {
    /// A preset window ends at `now` and starts at the same local clock time `days` calendar days
    /// earlier. A DST change inside the window makes it 1 h shorter or longer in elapsed time.
    public static func last(_ days: Int, now: Date, calendar: Calendar) -> HalfOpenDateInterval {
        let start = calendar.date(byAdding: .day, value: -max(0, days), to: now) ?? now.addingTimeInterval(-Double(days) * 86_400)
        return HalfOpenDateInterval(start: min(start, now), end: now)!
    }

    /// Whole local days from `firstDay` through `lastDay` (any time on each day), cut at `now`.
    /// Returns nil when the days are in the wrong order or the window starts after `now`.
    public static func days(from firstDay: Date, through lastDay: Date, now: Date, calendar: Calendar) -> HalfOpenDateInterval? {
        let start = calendar.startOfDay(for: firstDay)
        let lastStart = calendar.startOfDay(for: lastDay)
        guard lastStart >= start,
              let dayAfter = calendar.date(byAdding: .day, value: 1, to: lastStart) else { return nil }
        let end = min(dayAfter, now)
        guard end > start else { return nil }
        return HalfOpenDateInterval(start: start, end: end)
    }

    /// The last `count` local days up to `now`, today included. It starts at midnight, unlike `last`.
    public static func wholeDays(_ count: Int, now: Date, calendar: Calendar) -> HalfOpenDateInterval {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: 1 - max(1, count), to: today) ?? today
        return HalfOpenDateInterval(start: start, end: now)!
    }

    /// The window of equal elapsed length just before `interval` (spec §6.3 "equal-duration windows").
    public static func previous(_ interval: HalfOpenDateInterval) -> HalfOpenDateInterval {
        HalfOpenDateInterval(start: interval.start.addingTimeInterval(-interval.duration), end: interval.start)!
    }

    /// Local days that overlap `interval`, each cut to it. The first and last may be partial.
    public static func localDays(in interval: HalfOpenDateInterval, calendar: Calendar) -> [HalfOpenDateInterval] {
        var days: [HalfOpenDateInterval] = []
        var dayStart = calendar.startOfDay(for: interval.start)
        while dayStart < interval.end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: dayStart), next > dayStart else { break }
            if let part = HalfOpenDateInterval(start: dayStart, end: next)?.intersection(interval) {
                days.append(part)
            }
            dayStart = next
        }
        return days
    }

    /// Readings needed to compute `interval`: one gap length either side, so the line can be clipped
    /// at the edges without extrapolating.
    public static func fetchInterval(for interval: HalfOpenDateInterval, policy: GapPolicy = .default) -> HalfOpenDateInterval {
        HalfOpenDateInterval(start: interval.start.addingTimeInterval(-policy.maxBridgedGap),
                             end: interval.end.addingTimeInterval(policy.maxBridgedGap + 1))!
    }
}
