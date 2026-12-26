import Domain
import Foundation

/// One structured criterion of `replay.search` v1 (ADR 0017, PR 5). Each one is a fact the cache holds about a
/// cycle, not a judgement: nothing here ranks cycles or labels them clinically. Notes and failure text are never
/// searched.
public enum ReplaySearchCriterion: Sendable, Hashable, CaseIterable {
    /// The chosen upload of the cycle reports a failure reason (any text; the text itself is not searched).
    case failureReported
    /// The anchor is an upload time: the upload gave no cycle time.
    case uploadOnly
    /// The forecast minus the measured value, at the search's horizon, is at least the threshold either way.
    case forecastError
    /// The chosen upload reports the pump as suspended. Not reported is not suspended.
    case pumpSuspended
    /// More than one upload carries the cycle's time.
    case repeatedUploads
    /// No reading in the 10 minutes up to the anchor.
    case cgmGapAtAnchor
}

/// What a search looks for. A cycle matches when it meets any of the chosen criteria.
public struct ReplaySearchQuery: Sendable, Hashable {
    public static let defaultDays = 14
    public static let defaultHorizonMinutes = 60
    public static let defaultThresholdMgdL = 40.0

    public let criteria: Set<ReplaySearchCriterion>
    /// One of `ReplayOutcomeEvaluation.horizonsMinutes`.
    public let horizonMinutes: Int
    /// Compared with the size of the error, in mg/dL; above zero.
    public let thresholdMgdL: Double

    public init(criteria: Set<ReplaySearchCriterion>, horizonMinutes: Int = defaultHorizonMinutes,
                thresholdMgdL: Double = defaultThresholdMgdL) {
        self.criteria = criteria
        self.horizonMinutes = ReplayOutcomeEvaluation.horizonsMinutes.contains(horizonMinutes) ? horizonMinutes : Self.defaultHorizonMinutes
        self.thresholdMgdL = thresholdMgdL > 0 && thresholdMgdL.isFinite ? thresholdMgdL : Self.defaultThresholdMgdL
    }
}

/// A cycle that meets at least one criterion.
public struct ReplaySearchMatch: Sendable, Hashable, Identifiable {
    public let cycleID: String
    public let anchorAt: Date
    public let kind: ReplayAnchorKind
    /// The criteria met, in `ReplaySearchCriterion.allCases` order.
    public let criteria: [ReplaySearchCriterion]
    /// Forecast minus measured at the horizon, when `forecastError` is met.
    public let signedErrorMgdL: Double?

    public var id: String { cycleID }
}

/// `replay.search` v1: deterministic, versioned criteria over the cycles of one range (ADR 0017, PR 5).
public enum ReplaySearch {
    public static let metricID = "replay.search"
    public static let metricVersion = 1
    /// The anchor is in a CGM gap when the latest reading at or before it is older than this, or there is none.
    public static let gapAtAnchor = GapPolicy.default.maxBridgedGap

    /// The matches among the anchors of `window`, oldest first; anchors at the same time by cycle ID.
    /// - Parameters:
    ///   - samples: readings sorted by measured time, oldest first, from 10 minutes before the window to the end of
    ///     the last outcome window.
    ///   - forecasts: the stored forecasts of the window's uploads, by upload ID. Only read for `forecastError`.
    ///   - now: the review time; targets at or after it are not yet observed and never match.
    public static func matches(in window: ReplayWindow, query: ReplaySearchQuery, samples: [GlucoseSample],
                               forecasts: [String: LoopForecast], now: Date) throws -> [ReplaySearchMatch] {
        guard !query.criteria.isEmpty else { return [] }
        let cycles = window.cycles.enumerated()
            .sorted { ($0.element.anchor.anchorAt, $0.element.id) < ($1.element.anchor.anchorAt, $1.element.id) }
            .map(\.element)
        var out: [ReplaySearchMatch] = []
        for (n, cycle) in cycles.enumerated() {
            if n % 256 == 0 { try Task.checkCancellation() }
            let t = cycle.original
            var met: [ReplaySearchCriterion] = []
            var error: Double?
            for criterion in ReplaySearchCriterion.allCases where query.criteria.contains(criterion) {
                switch criterion {
                case .failureReported:
                    if let r = t.failureReason, !r.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { met.append(criterion) }
                case .uploadOnly:
                    if cycle.anchor.kind == .uploadOnly { met.append(criterion) }
                case .pumpSuspended:
                    if t.suspended == true { met.append(criterion) }
                case .repeatedUploads:
                    if cycle.uploadCount > 1 { met.append(criterion) }
                case .cgmGapAtAnchor:
                    if isGap(at: cycle.anchor.anchorAt, samples: samples) { met.append(criterion) }
                case .forecastError:
                    if let e = forecastError(cycle, query: query, samples: samples, forecasts: forecasts, now: now),
                       abs(e) >= query.thresholdMgdL {
                        met.append(criterion)
                        error = e
                    }
                }
            }
            if !met.isEmpty {
                out.append(ReplaySearchMatch(cycleID: cycle.id, anchorAt: cycle.anchor.anchorAt, kind: cycle.anchor.kind,
                                             criteria: met, signedErrorMgdL: error))
            }
        }
        return out
    }

    /// No reading in `[anchor − 10 min, anchor]`.
    static func isGap(at anchor: Date, samples: [GlucoseSample]) -> Bool {
        let after = SortedSearch.firstIndex(count: samples.count) { samples[$0].measuredAt > anchor }
        guard after > 0 else { return true }
        return anchor.timeIntervalSince(samples[after - 1].measuredAt) > gapAtAnchor
    }

    /// The cycle's `replay.outcome` error at the query's horizon, from the same code as the replay screen.
    static func forecastError(_ cycle: ReplayCycle, query: ReplaySearchQuery, samples: [GlucoseSample],
                              forecasts: [String: LoopForecast], now: Date) -> Double? {
        guard cycle.anchor.kind == .reportedCycle, case .stored = cycle.original.forecast,
              let stored = forecasts[cycle.original.sourceID],
              case .success(let forecast) = ReplayBuilder.forecast(sourceID: stored.id, startAt: stored.startAt, interval: stored.interval,
                                                                   valuesMgdL: stored.valuesMgdL, intervalIsAssumed: true)
        else { return nil }
        // Only the readings the outcome can use: after the anchor, to the end of its window and the matching margin.
        let anchor = cycle.anchor.anchorAt
        let last = anchor.addingTimeInterval(ReplayOutcomeEvaluation.window + ForecastMatching.tolerance + GapPolicy.default.maxBridgedGap)
        let lo = SortedSearch.firstIndex(count: samples.count) { samples[$0].measuredAt >= anchor }
        let hi = SortedSearch.firstIndex(count: samples.count) { samples[$0].measuredAt > last }
        let near = lo < hi ? Array(samples[lo..<hi]) : []
        return ReplayOutcomeEvaluation.outcomes(anchor: cycle.anchor, forecast: forecast, samples: near, now: now)
            .first { $0.horizonMinutes == query.horizonMinutes }?.signedErrorMgdL
    }

    /// The range searched: the last `days` local days up to and including today's, never before `oldest`.
    public static func range(days: Int, endingOn today: Date, oldest: Date?, calendar: Calendar) -> HalfOpenDateInterval {
        let end = ReplayBuilder.day(containing: today, calendar: calendar).end
        let first = calendar.date(byAdding: .day, value: -(max(days, 1) - 1), to: calendar.startOfDay(for: today)) ?? end
        let start = max(first, oldest.map { calendar.startOfDay(for: $0) } ?? first)
        return HalfOpenDateInterval(start: min(start, end.addingTimeInterval(-1)), end: end)!
    }

    /// The range cut into pieces of at most `days` local days, oldest first, so each cache read stays bounded.
    public static func chunks(_ range: HalfOpenDateInterval, days: Int = 3, calendar: Calendar) -> [HalfOpenDateInterval] {
        var out: [HalfOpenDateInterval] = []
        var start = range.start
        while start < range.end {
            let next = calendar.date(byAdding: .day, value: max(days, 1), to: calendar.startOfDay(for: start)) ?? range.end
            let end = min(max(next, start.addingTimeInterval(1)), range.end)
            out.append(HalfOpenDateInterval(start: start, end: end)!)
            start = end
        }
        return out
    }
}
