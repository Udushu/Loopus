import Domain
import Foundation

extension TimeWindow {
    /// Every whole occurrence inside `interval`, oldest first. An occurrence that has not ended, or that
    /// starts before the interval, is left out. Times are local clock times, so on a clock change an
    /// occurrence can be an hour shorter or longer. An occurrence belongs to the day on which it starts.
    public func occurrences(in interval: HalfOpenDateInterval, calendar: Calendar) -> [HalfOpenDateInterval] {
        var result: [HalfOpenDateInterval] = []
        for day in ReportWindow.localDays(in: interval, calendar: calendar) {
            let dayStart = calendar.startOfDay(for: day.start)
            guard weekdays.contains(calendar.component(.weekday, from: dayStart)),
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            let start = Self.instant(startMinute, on: dayStart, calendar: calendar)
            let end: Date
            if endMinute == 1440 {
                end = nextDay
            } else {
                end = Self.instant(endMinute, on: crossesMidnight ? nextDay : dayStart, calendar: calendar)
            }
            guard start >= interval.start, end <= interval.end, end > start else { continue }
            result.append(HalfOpenDateInterval(start: start, end: end)!)
        }
        return result
    }

    /// The first instant with this clock time. A clock time skipped by a clock change becomes the first
    /// one after the change.
    private static func instant(_ minute: Int, on dayStart: Date, calendar: Calendar) -> Date {
        for m in minute..<min(1440, minute + 181) {
            if let t = AGP.clockTime(hour: m / 60, minute: m % 60, on: dayStart, calendar: calendar) { return t }
        }
        return dayStart.addingTimeInterval(Double(minute) * 60)
    }
}

/// One recurring time window over a period (`analysis.windows` v1, ADR 0009). Descriptive only.
public struct TimeWindowReport: Sendable, Identifiable {
    public static let metricID = "analysis.windows"
    public static let metricVersion = 1
    /// A manual bolus counts as "without carbs" when no carb entry is this close to it.
    public static let carbDistance: TimeInterval = 30 * 60

    public struct Occurrence: Sendable, Hashable, Identifiable {
        public let interval: HalfOpenDateInterval
        public let observedDuration: TimeInterval
        public let startMgdL: Double?
        public let endMgdL: Double?
        public let lows: [GlucoseEpisode]
        public let highs: [GlucoseEpisode]

        public var id: Date { interval.start }
        public var coveragePercent: Double { min(100, observedDuration / interval.duration * 100) }
        public var isLowCoverage: Bool { coveragePercent < GlucoseReport.lowCoveragePercent }
        /// Glucose at the end minus at the start. Nil when either is in a gap.
        public var driftMgdL: Double? {
            guard let startMgdL, let endMgdL else { return nil }
            return endMgdL - startMgdL
        }
    }

    public let window: TimeWindow
    /// Oldest first.
    public let occurrences: [Occurrence]
    public let glucose: GlucoseReport
    public let insulin: InsulinTally
    public let manualBolusesWithoutCarbs: Int
    /// False when treatments are not downloaded for every occurrence. Counts can then be too low.
    public let treatmentsDownloaded: Bool

    public var id: UUID { window.id }
    /// Occurrences with enough glucose to say whether there was a low or a high.
    public var observedOccurrences: [Occurrence] { occurrences.filter { !$0.isLowCoverage } }
    public var occurrencesWithLow: Int { observedOccurrences.filter { !$0.lows.isEmpty }.count }
    public var occurrencesWithHigh: Int { observedOccurrences.filter { !$0.highs.isEmpty }.count }
    public var medianDriftMgdL: Double? { AGP.percentile(occurrences.compactMap(\.driftMgdL).sorted(), 50) }
    public var driftCount: Int { occurrences.filter { $0.driftMgdL != nil }.count }

    /// `timeline` must reach one gap length past `interval`, so the value at its end is known.
    public init(window: TimeWindow, timeline: GlucoseTimeline, basal: BasalReconstruction, inputs: InsulinInputs,
                interval: HalfOpenDateInterval, calendar: Calendar, inRange: UserRange? = nil, tightRange: UserRange? = nil) {
        self.window = window
        let parts = window.occurrences(in: interval, calendar: calendar)
        occurrences = parts.map { part in
            let pieces = timeline.pieces(in: part)
            return Occurrence(interval: part, observedDuration: pieces.reduce(0) { $0 + $1.duration },
                              startMgdL: timeline.value(at: part.start), endMgdL: timeline.value(at: part.end),
                              lows: GlucoseEpisode.find(.low, in: pieces), highs: GlucoseEpisode.find(.high, in: pieces))
        }
        glucose = GlucoseReport(timeline: timeline.restricted(to: parts), inRange: inRange, tightRange: tightRange)
        insulin = InsulinTally(basal: basal, log: inputs.log, parts: parts)

        let carbs = inputs.log.carbs
        var alone = 0
        for part in parts {
            for b in inputs.log.boluses.slice(in: part, by: { $0.at }) where b.kind == .manual {
                let near = HalfOpenDateInterval(start: b.at.addingTimeInterval(-Self.carbDistance),
                                                end: b.at.addingTimeInterval(Self.carbDistance + 1))!
                if carbs.slice(in: near, by: { $0.at }).isEmpty { alone += 1 }
            }
        }
        manualBolusesWithoutCarbs = alone
        if let covered = inputs.covered {
            treatmentsDownloaded = parts.allSatisfy { covered.start <= $0.start && covered.end >= $0.end }
        } else {
            treatmentsDownloaded = false
        }
    }
}
