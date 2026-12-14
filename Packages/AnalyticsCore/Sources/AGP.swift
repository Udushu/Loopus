import Foundation
import Domain

/// Ambulatory glucose profile (spec §6.1, metric `glucose.agp` v1).
///
/// - 288 bins of 5 minutes of local clock time.
/// - For each local day, the timeline is read at each bin's clock time by linear interpolation.
///   A bin time that falls in a gap gives no value: gaps are never bridged.
/// - Percentiles 5, 25, 50, 75 and 95 across days use linear interpolation between order statistics
///   (Hyndman–Fan type 7, the default of R and NumPy).
/// - A bin with fewer than `minimumDays` values has no percentiles. Its day count is still given.
/// - DST: a clock time that does not exist on a day (spring forward) gives no value for that day.
///   A clock time that occurs twice (fall back) is read at its first occurrence only.
public struct AGP: Sendable, Equatable {
    public static let metricID = "glucose.agp"
    public static let metricVersion = 1
    public static let binMinutes = 5
    public static let binCount = 24 * 60 / binMinutes
    /// Proposed minimum of contributing days per bin (spec §6.1).
    public static let minimumDays = 5
    public static let percentileLevels: [Double] = [5, 25, 50, 75, 95]

    public struct Bin: Sendable, Equatable, Identifiable {
        public let index: Int
        /// Days that gave a value at this clock time.
        public let dayCount: Int
        /// mg/dL; all nil when `dayCount` is below the minimum.
        public let p5: Double?
        public let p25: Double?
        public let p50: Double?
        public let p75: Double?
        public let p95: Double?

        public var id: Int { index }
        /// Minutes after local midnight.
        public var minuteOfDay: Int { index * AGP.binMinutes }
        public var hasPercentiles: Bool { p50 != nil }
    }

    public let bins: [Bin]
    /// Local days that gave at least one value.
    public let contributingDays: Int

    public init(timeline: GlucoseTimeline, calendar: Calendar, minimumDays: Int = AGP.minimumDays) {
        var values = Array(repeating: [Double](), count: Self.binCount)
        var contributing = 0
        for part in timeline.parts {
            for day in ReportWindow.localDays(in: part, calendar: calendar) {
                let dayStart = calendar.startOfDay(for: day.start)
                // A 24 h day has no clock change, so clock time is elapsed time from midnight.
                let isPlainDay = calendar.date(byAdding: .day, value: 1, to: dayStart)?.timeIntervalSince(dayStart) == 86_400
                var any = false
                for k in 0..<Self.binCount {
                    let minute = k * Self.binMinutes
                    let time: Date? = isPlainDay
                        ? dayStart.addingTimeInterval(Double(minute) * 60)
                        : Self.clockTime(hour: minute / 60, minute: minute % 60, on: dayStart, calendar: calendar)
                    guard let t = time,
                          day.contains(t),
                          let v = timeline.value(at: t) else { continue }
                    values[k].append(v)
                    any = true
                }
                if any { contributing += 1 }
            }
        }
        // A day split across two parts is counted once per part; parts are whole days in practice.
        contributingDays = contributing
        bins = values.enumerated().map { k, raw in
            let sorted = raw.sorted()
            guard sorted.count >= minimumDays, !sorted.isEmpty else {
                return Bin(index: k, dayCount: sorted.count, p5: nil, p25: nil, p50: nil, p75: nil, p95: nil)
            }
            return Bin(index: k, dayCount: sorted.count,
                       p5: Self.percentile(sorted, 5), p25: Self.percentile(sorted, 25),
                       p50: Self.percentile(sorted, 50), p75: Self.percentile(sorted, 75),
                       p95: Self.percentile(sorted, 95))
        }
    }

    public var hasPercentiles: Bool { bins.contains { $0.hasPercentiles } }

    /// Hyndman–Fan type 7 percentile of sorted values. `p` is 0...100.
    public static func percentile(_ sorted: [Double], _ p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let h = Double(sorted.count - 1) * min(100, max(0, p)) / 100
        let lower = Int(h.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        return sorted[lower] + (h - Double(lower)) * (sorted[upper] - sorted[lower])
    }

    /// The first instant on the local day starting at `dayStart` with this clock time, or nil when the
    /// clock time does not exist that day (a DST gap). Uses the UTC offsets at the start and end of the
    /// day, so it needs no calendar search and behaves the same on every platform.
    static func clockTime(hour: Int, minute: Int, on dayStart: Date, calendar: Calendar) -> Date? {
        let zone = calendar.timeZone
        let wall = Double(hour * 3600 + minute * 60)
        let startOffset = Double(zone.secondsFromGMT(for: dayStart))
        let endOffset = Double(zone.secondsFromGMT(for: dayStart.addingTimeInterval(86_400 + 7200)))
        var candidates: [Date] = []
        for offset in Set([startOffset, endOffset]) {
            let t = dayStart.addingTimeInterval(wall - (offset - startOffset))
            if Double(zone.secondsFromGMT(for: t)) == offset { candidates.append(t) }
        }
        return candidates.min()
    }
}
