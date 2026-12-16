import Foundation

/// The time labels of the Live glucose chart (ADR 0006). Display only.
public enum ChartTimeAxis: String, CaseIterable, Sendable {
    /// Hours of the day.
    case clock
    /// Whole hours from the current reading: negative is the past, positive is the forecast.
    case relative

    /// Where relative time is 0: the latest reading. A stale reading is not current, so 0 is then `now`.
    /// Otherwise the missing time after it would carry positive hours and look like a forecast.
    public static func zero(latest: Date?, freshness: Freshness, now: Date) -> Date {
        guard let latest, freshness == .current || freshness == .warning else { return now }
        return min(latest, now)
    }

    /// Whole-hour offsets from `zero` inside `start...end`, every `step` hours, always counted from 0.
    public static func hours(from start: Date, to end: Date, zero: Date, step: Int) -> [Int] {
        guard step > 0, start <= end else { return [] }
        let width = Double(step) * 3600
        let first = Int((start.timeIntervalSince(zero) / width).rounded(.up))
        let last = Int((end.timeIntervalSince(zero) / width).rounded(.down))
        guard first <= last else { return [] }
        return (first...last).map { $0 * step }
    }

    /// "−3h", "0" or "+1h".
    public static func label(hours: Int) -> String {
        if hours == 0 { return "0" }
        return "\(hours < 0 ? "−" : "+")\(abs(hours))h"
    }
}
