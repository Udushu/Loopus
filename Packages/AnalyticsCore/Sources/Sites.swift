import Domain
import Foundation

/// Two signs of how well insulin worked over some time at one site (ADR 0012).
public struct SiteMeasure: Sendable, Hashable {
    /// Forecasts used: away from meals, with a reading an hour later.
    public let forecastCount: Int
    /// Mean of measured minus forecast glucose an hour after each forecast. Nil with too few forecasts.
    public let gapMgdL: Double?
    /// Known insulin as a percentage of the scheduled basal plus the logged carbs at the uploaded carb
    /// ratio. Nil when basal, a bolus amount or the carb ratio is unknown.
    public let insulinPercent: Double?
}

/// The time from one pod or site change to the next. A new pod is always a new site, so the two cannot
/// be told apart. Descriptive: an outcome is a pattern with several possible causes, not a finding.
public struct SiteWear: Sendable, Identifiable {
    public enum NotCompared: Sendable, Hashable {
        case inUse, short, long, fewForecasts, insulinUnknown, fewSites
    }

    public enum Timing: Sendable, Hashable {
        case fromStart, gotWorse, unclear
    }

    public enum Outcome: Sendable, Hashable {
        /// Both signs are above the usual range.
        case possiblePoor(Timing)
        case onlyGlucoseHigher
        case onlyMoreInsulin
        case usual
        case notCompared(NotCompared)
    }

    /// The other compared sites: their median, and the limit above which a value stands out.
    public struct Usual: Sendable, Hashable {
        public let siteCount: Int
        public let gapMgdL: Double
        public let gapLimitMgdL: Double
        public let insulinPercent: Double
        public let insulinLimitPercent: Double
    }

    /// What else was going on and can explain a difference.
    public struct Context: Sendable, Hashable {
        public let settingsChanged: Bool
        public let overrideTime: TimeInterval
        public let suspendedTime: TimeInterval
        /// Without the site changes themselves.
        public let events: [LoggedEvent.Kind: Int]
    }

    public let interval: HalfOpenDateInterval
    public let isInUse: Bool
    public let measure: SiteMeasure
    /// Each 24 hours since the change, from day 1. A last day under 20 hours is left out.
    public let days: [SiteMeasure]
    public let glucose: GlucoseReport
    /// Nil when basal or a bolus amount is unknown.
    public let insulinPerDay: Double?
    /// Basal above or below the schedule. Nil when basal is unknown.
    public let basalDifferencePerDay: Double?
    /// Nil when no carbs were logged.
    public let carbGramsPerDay: Double?
    public let context: Context
    public let usual: Usual?
    public let outcome: Outcome
    public var id: Date { interval.start }
}

/// Sites compared with each other (`analysis.sites` v1, ADR 0012). It never says when to change a site.
public struct SiteReport: Sendable {
    public static let metricID = "analysis.sites"
    public static let metricVersion = 1
    public static let horizon: TimeInterval = 3600
    /// No carbs may be logged this long before a forecast, or before its target time.
    public static let mealTime: TimeInterval = 3 * 3600
    /// Changes closer together than this are one change: the last one counts.
    public static let mergeTime: TimeInterval = 30 * 60
    public static let minimumWear: TimeInterval = 24 * 3600
    /// Above this a change was probably not uploaded.
    public static let maximumWear: TimeInterval = 5 * 86_400
    /// Four hours of forecasts for a site, two for a part of it.
    public static let minimumForecasts = 48
    public static let minimumPartForecasts = 24
    public static let minimumKnownShare = 0.9
    public static let minimumOtherSites = 5
    public static let minimumDay: TimeInterval = 20 * 3600
    public static let shownDays = 3
    /// The smallest difference from the median that can stand out.
    public static let gapFloorMgdL = 10.0
    public static let insulinFloorPercent = 10.0

    /// All compared sites on the same day of wear. Values are medians, nil with fewer than five sites.
    public struct WearDay: Sendable, Hashable, Identifiable {
        public let day: Int
        public let siteCount: Int
        public let gapMgdL: Double?
        public let insulinPercent: Double?
        public var id: Int { day }
    }

    /// Sites that started in the window, oldest first.
    public let sites: [SiteWear]
    public let wearDays: [WearDay]

    public var comparedCount: Int {
        sites.filter { if case .notCompared = $0.outcome { false } else { true } }.count
    }
    public var possiblePoorCount: Int {
        sites.filter { if case .possiblePoor = $0.outcome { true } else { false } }.count
    }

    /// `interval` ends now. `timeline` and `basal` must cover it.
    public init(timeline: GlucoseTimeline, forecasts: [LoopForecast], basal: BasalReconstruction, inputs: InsulinInputs,
                interval: HalfOpenDateInterval, calendar: Calendar, inRange: UserRange? = nil) {
        let log = inputs.log
        let gaps = Self.gaps(timeline: timeline, forecasts: forecasts, log: log, interval: interval)
        let settingsChanges = SettingsChange.find(in: inputs.profiles, calendar: calendar).map { $0.at }

        func measure(_ part: HalfOpenDateInterval, minimum: Int) -> SiteMeasure {
            // The hour after the forecast must be at the same site too.
            let lastIssue = part.end.addingTimeInterval(-Self.horizon)
            var values: [Double] = []
            if let issued = HalfOpenDateInterval(start: part.start, end: max(part.start, lastIssue)) {
                values = gaps.slice(in: issued, by: { $0.at }).map { $0.mgdL }
            }
            let mean = values.count >= minimum ? values.reduce(0, +) / Double(values.count) : nil
            return SiteMeasure(forecastCount: values.count, gapMgdL: mean,
                               insulinPercent: Self.insulinPercent(part, basal: basal, inputs: inputs))
        }

        struct Draft {
            let interval: HalfOpenDateInterval
            let isInUse: Bool
            let measure: SiteMeasure
            let reason: SiteWear.NotCompared?
        }
        let starts = Self.changes(log.events).filter { interval.contains($0) }
        var drafts: [Draft] = []
        for (i, start) in starts.enumerated() {
            let isInUse = i + 1 == starts.count
            guard let wear = HalfOpenDateInterval(start: start, end: isInUse ? interval.end : starts[i + 1]) else { continue }
            let m = measure(wear, minimum: Self.minimumForecasts)
            let reason: SiteWear.NotCompared?
            if isInUse {
                reason = .inUse
            } else if wear.duration < Self.minimumWear {
                reason = .short
            } else if wear.duration > Self.maximumWear {
                reason = .long
            } else if m.gapMgdL == nil {
                reason = .fewForecasts
            } else if m.insulinPercent == nil {
                reason = .insulinUnknown
            } else {
                reason = nil
            }
            drafts.append(Draft(interval: wear, isInUse: isInUse, measure: m, reason: reason))
        }

        var result: [SiteWear] = []
        for (i, d) in drafts.enumerated() {
            let others = drafts.enumerated().filter { $0.offset != i && $0.element.reason == nil }.map { $0.element.measure }
            let usual = Self.usual(others)
            let outcome: SiteWear.Outcome
            if let reason = d.reason {
                outcome = .notCompared(reason)
            } else if let usual, let gap = d.measure.gapMgdL, let insulin = d.measure.insulinPercent {
                switch (gap > usual.gapLimitMgdL, insulin > usual.insulinLimitPercent) {
                case (true, true):
                    let split = d.interval.start.addingTimeInterval(86_400)
                    let first = HalfOpenDateInterval(start: d.interval.start, end: split).flatMap { measure($0, minimum: Self.minimumPartForecasts).gapMgdL }
                    let rest = HalfOpenDateInterval(start: split, end: d.interval.end).flatMap { measure($0, minimum: Self.minimumPartForecasts).gapMgdL }
                    outcome = .possiblePoor(Self.timing(first: first, rest: rest, limit: usual.gapLimitMgdL))
                case (true, false): outcome = .onlyGlucoseHigher
                case (false, true): outcome = .onlyMoreInsulin
                case (false, false): outcome = .usual
                }
            } else {
                outcome = .notCompared(.fewSites)
            }

            var days: [SiteMeasure] = []
            var start = d.interval.start
            while let day = HalfOpenDateInterval(start: start, end: min(start.addingTimeInterval(86_400), d.interval.end)),
                  day.duration >= Self.minimumDay {
                days.append(measure(day, minimum: Self.minimumPartForecasts))
                start = day.end
            }

            let tally = InsulinTally(basal: basal, log: log, parts: [d.interval])
            let length = d.interval.duration / 86_400
            let isBasalKnown = tally.matchedTime >= d.interval.duration * Self.minimumKnownShare && length > 0
            var events: [LoggedEvent.Kind: Int] = [:]
            for e in log.events.slice(in: d.interval, by: { $0.at }) where e.kind != .siteChange { events[e.kind, default: 0] += 1 }
            result.append(SiteWear(
                interval: d.interval, isInUse: d.isInUse, measure: d.measure, days: days,
                glucose: GlucoseReport(timeline: timeline.restricted(to: [d.interval]), inRange: inRange),
                insulinPerDay: isBasalKnown && tally.unquantifiedBoluses == 0 ? tally.knownUnits / length : nil,
                basalDifferencePerDay: isBasalKnown ? tally.netBasalDeviation.map { $0 / length } : nil,
                carbGramsPerDay: tally.carbEntries > 0 && length > 0 ? tally.carbGrams / length : nil,
                context: SiteWear.Context(settingsChanged: settingsChanges.contains { d.interval.contains($0) },
                                          overrideTime: log.overrideSpans(in: d.interval).reduce(0.0) { $0 + $1.duration },
                                          suspendedTime: tally.suspendedTime, events: events),
                usual: usual, outcome: outcome))
        }
        sites = result

        let compared = zip(drafts, result).filter { $0.0.reason == nil }.map { $0.1 }
        wearDays = (0..<Self.shownDays).map { index in
            let measures = compared.compactMap { $0.days.indices.contains(index) ? $0.days[index] : nil }
            func median(_ values: [Double]) -> Double? { values.count >= Self.minimumOtherSites ? Self.median(values) : nil }
            return WearDay(day: index + 1, siteCount: measures.count, gapMgdL: median(measures.compactMap { $0.gapMgdL }),
                           insulinPercent: median(measures.compactMap { $0.insulinPercent }))
        }
    }

    // MARK: Parts

    /// Times of the site changes, oldest first. Uploads close together count once.
    static func changes(_ events: [LoggedEvent]) -> [Date] {
        var result: [Date] = []
        for at in events.filter({ $0.kind == .siteChange }).map({ $0.at }).sorted() {
            if let last = result.last, at.timeIntervalSince(last) <= mergeTime {
                result[result.count - 1] = at
            } else {
                result.append(at)
            }
        }
        return result
    }

    struct Gap {
        let at: Date
        let mgdL: Double
    }

    /// Measured minus forecast an hour after each forecast, oldest first. Left out: forecasts with carbs in
    /// the 3 hours before or in the hour after, and those with a bolus in that hour that is not automatic.
    static func gaps(timeline: GlucoseTimeline, forecasts: [LoopForecast], log: TreatmentLog, interval: HalfOpenDateInterval) -> [Gap] {
        let carbs = log.carbs.map { $0.at }
        let boluses = (log.boluses.filter { $0.kind != .automatic }.map { $0.at } + log.unquantifiedBoluses.map { $0.at }).sorted()
        func hasAny(_ times: [Date], after start: Date, through end: Date) -> Bool {
            let i = SortedSearch.firstIndex(count: times.count) { times[$0] > start }
            return i < times.count && times[i] <= end
        }
        var result: [Gap] = []
        for f in ForecastEvaluation.onePerCycle(forecasts, in: interval).forecasts {
            let target = f.issuedAt.addingTimeInterval(horizon)
            guard target < interval.end, let predicted = f.value(at: target), let measured = timeline.value(at: target),
                  !hasAny(carbs, after: f.issuedAt.addingTimeInterval(-mealTime), through: target),
                  !hasAny(boluses, after: f.issuedAt, through: target) else { continue }
            result.append(Gap(at: f.issuedAt, mgdL: measured - predicted))
        }
        return result
    }

    static func insulinPercent(_ part: HalfOpenDateInterval, basal: BasalReconstruction, inputs: InsulinInputs) -> Double? {
        let tally = InsulinTally(basal: basal, log: inputs.log, parts: [part])
        guard tally.unquantifiedBoluses == 0, tally.matchedTime >= part.duration * minimumKnownShare else { return nil }
        var expected = tally.matchedScheduled
        for c in inputs.log.carbs.slice(in: part, by: { $0.at }) {
            guard let ratio = inputs.profiles.version(at: c.at)?.carbRatio(at: c.at), ratio > 0 else { return nil }
            expected += c.grams / ratio
        }
        guard expected > 0 else { return nil }
        return (tally.matchedReconstructed + tally.bolusUnits) / expected * 100
    }

    /// The limit is the median plus twice the typical spread, and at least the floor above the median. The
    /// spread is the median distance from the median, scaled to compare with a standard deviation, so one
    /// unusual site does not widen it.
    static func usual(_ others: [SiteMeasure]) -> SiteWear.Usual? {
        let gaps = others.compactMap { $0.gapMgdL }, insulin = others.compactMap { $0.insulinPercent }
        guard min(gaps.count, insulin.count) >= minimumOtherSites, let g = median(gaps), let i = median(insulin) else { return nil }
        func margin(_ values: [Double], _ middle: Double, floor: Double) -> Double {
            max(floor, 2 * 1.4826 * (median(values.map { abs($0 - middle) }) ?? 0))
        }
        return SiteWear.Usual(siteCount: others.count, gapMgdL: g, gapLimitMgdL: g + margin(gaps, g, floor: gapFloorMgdL),
                              insulinPercent: i, insulinLimitPercent: i + margin(insulin, i, floor: insulinFloorPercent))
    }

    static func timing(first: Double?, rest: Double?, limit: Double) -> SiteWear.Timing {
        guard let first else { return .unclear }
        if first > limit { return (rest ?? .infinity) > limit ? .fromStart : .unclear }
        if let rest, rest > limit, rest - first >= gapFloorMgdL { return .gotWorse }
        return .unclear
    }

    static func median(_ values: [Double]) -> Double? { AGP.percentile(values.sorted(), 50) }
}
