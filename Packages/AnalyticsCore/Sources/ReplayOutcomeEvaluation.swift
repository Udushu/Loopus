import Domain
import Foundation

/// The measured value Loop's forecasts are compared with, shared by `analysis.forecast` and `replay.outcome`
/// so that both match readings the same way.
public enum ForecastMatching {
    /// Where the target is in a gap, the nearest reading this close is used.
    public static let tolerance: TimeInterval = 150

    public enum Method: Sendable, Hashable {
        /// On the glucose line: between two readings at most 10 minutes apart, or exactly on one.
        case timeline
        /// The nearest reading within ±150 s, measured at this time.
        case nearestReading(Date)
    }

    /// The measured value at `target`: the timeline first, else the nearest reading within the tolerance
    /// (the earlier one when two are equally near). Nil when neither exists.
    /// - Parameter readings: `GlucoseTimeline.uniqueReadings` of the samples.
    public static func actual(at target: Date, timeline: GlucoseTimeline,
                              readings: [GlucoseSample]) -> (mgdL: Double, method: Method)? {
        if let v = timeline.value(at: target) { return (v, .timeline) }
        let i = SortedSearch.firstIndex(count: readings.count) { readings[$0].measuredAt >= target }
        var best: (distance: TimeInterval, sample: GlucoseSample)?
        for k in [i - 1, i] where readings.indices.contains(k) {
            let distance = abs(readings[k].measuredAt.timeIntervalSince(target))
            if distance <= tolerance, distance < (best?.distance ?? .infinity) {
                best = (distance: distance, sample: readings[k])
            }
        }
        return best.map { ($0.sample.glucose.mgdL, .nearestReading($0.sample.measuredAt)) }
    }
}

/// One horizon of a replayed cycle: its original forecast against what was measured later.
public struct ReplayOutcome: Sendable, Hashable, Identifiable {
    public enum Unavailable: String, Sendable, Hashable {
        /// The anchor is an upload time, not a cycle time, so the forecast's issue time is not known.
        case uploadOnly
        case noForecast
        /// The forecast does not reach the target time. It is never extrapolated.
        case beyondForecast
        /// The target time is not over yet.
        case notYetObserved
        /// No reading on the line and none within ±150 s.
        case noReading
    }

    public let horizonMinutes: Int
    public let targetAt: Date
    public let forecastMgdL: Double?
    public let actualMgdL: Double?
    /// Forecast minus measured. Positive: the forecast was higher.
    public let signedErrorMgdL: Double?
    public let method: ForecastMatching.Method?
    /// The readings the measured value comes from: the one at or the two around the target on the line, or the
    /// nearest reading. Empty when there is no measured value.
    public let measuredAt: [Date]
    public let unavailable: Unavailable?

    public var id: Int { horizonMinutes }
}

/// What was logged between a cycle and the end of its outcome window. A description, never a cause.
public struct ReplayLaterEntries: Sendable, Hashable {
    public let interval: HalfOpenDateInterval
    public let carbs: [CarbRecord]
    /// Manual and unknown-type boluses with an amount.
    public let manualBoluses: [BolusRecord]
    public let automaticBoluses: [BolusRecord]
    /// Boluses with no amount.
    public let unquantifiedBoluses: Int
    public let overrides: [OverrideRecord]
    /// True when treatments were downloaded for the whole interval, so "none logged" can be said.
    public let isCovered: Bool

    public var isEmpty: Bool {
        carbs.isEmpty && manualBoluses.isEmpty && automaticBoluses.isEmpty && unquantifiedBoluses == 0 && overrides.isEmpty
    }
}

/// The original forecast of one cycle against later readings (`replay.outcome` v1, ADR 0017).
/// Retrospective: a comparison, not a measure of treatment effect or of how well Loop's model is calibrated.
public enum ReplayOutcomeEvaluation {
    public static let metricID = "replay.outcome"
    public static let metricVersion = 1
    public static let horizonsMinutes = [15, 30, 60, 120]
    /// The outcome window after the anchor.
    public static let window: TimeInterval = 120 * 60

    /// - Parameters:
    ///   - forecast: the forecast of the anchor's own upload, nil when none was stored or it was rejected.
    ///   - samples: readings around the anchor, in any order. Only those after the anchor and before `now` are
    ///     used, so nothing measured later than the review time enters a comparison, not even through the line.
    ///   - now: the review time. Targets at or after it are not yet observed.
    public static func outcomes(anchor: ReplayAnchor, forecast: ReplayForecast?, samples: [GlucoseSample],
                                now: Date) -> [ReplayOutcome] {
        let end = min(now, anchor.anchorAt.addingTimeInterval(window + ForecastMatching.tolerance + GapPolicy.default.maxBridgedGap))
        let span = HalfOpenDateInterval(start: anchor.anchorAt, end: max(end, anchor.anchorAt))!
        let readings = GlucoseTimeline.uniqueReadings(samples.filter { span.contains($0.measuredAt) })
        let timeline = GlucoseTimeline(samples: readings, interval: span)
        return horizonsMinutes.map { minutes in
            let target = anchor.anchorAt.addingTimeInterval(Double(minutes) * 60)
            func none(_ reason: ReplayOutcome.Unavailable, forecast value: Double? = nil) -> ReplayOutcome {
                ReplayOutcome(horizonMinutes: minutes, targetAt: target, forecastMgdL: value, actualMgdL: nil,
                              signedErrorMgdL: nil, method: nil, measuredAt: [], unavailable: reason)
            }
            guard anchor.kind == .reportedCycle else { return none(.uploadOnly) }
            guard let forecast else { return none(.noForecast) }
            guard let predicted = forecast.value(at: target) else { return none(.beyondForecast) }
            guard target < now else { return none(.notYetObserved, forecast: predicted) }
            guard let match = ForecastMatching.actual(at: target, timeline: timeline, readings: readings) else {
                return none(.noReading, forecast: predicted)
            }
            return ReplayOutcome(horizonMinutes: minutes, targetAt: target, forecastMgdL: predicted, actualMgdL: match.mgdL,
                                 signedErrorMgdL: predicted - match.mgdL, method: match.method,
                                 measuredAt: evidence(for: match.method, at: target, readings: readings), unavailable: nil)
        }
    }

    /// The reading at the target, else the two around it, for a value on the line; the reading itself otherwise.
    static func evidence(for method: ForecastMatching.Method, at target: Date, readings: [GlucoseSample]) -> [Date] {
        switch method {
        case .nearestReading(let at): return [at]
        case .timeline:
            let i = SortedSearch.firstIndex(count: readings.count) { readings[$0].measuredAt >= target }
            if readings.indices.contains(i), readings[i].measuredAt == target { return [target] }
            return [i - 1, i].filter { readings.indices.contains($0) }.map { readings[$0].measuredAt }
        }
    }

    /// Entries logged in `(anchor, anchor + window]`, cut at `now`.
    /// - Parameter covered: the time for which treatments were downloaded, nil when not known.
    public static func laterEntries(after anchor: Date, log: TreatmentLog, covered: HalfOpenDateInterval?,
                                    now: Date) -> ReplayLaterEntries {
        let end = min(anchor.addingTimeInterval(window), now)
        let interval = HalfOpenDateInterval(start: anchor, end: max(end, anchor))!
        func inside(_ d: Date) -> Bool { d > anchor && d <= end }
        let boluses = log.boluses.filter { inside($0.at) }
        let isCovered = covered.map { $0.start <= anchor && $0.end >= end } ?? false
        return ReplayLaterEntries(
            interval: interval,
            carbs: log.carbs.filter { inside($0.at) },
            manualBoluses: boluses.filter { $0.kind != .automatic },
            automaticBoluses: boluses.filter { $0.kind == .automatic },
            unquantifiedBoluses: log.unquantifiedBoluses.filter { inside($0.at) }.count,
            overrides: log.overrides.filter { inside($0.start) },
            isCovered: isCovered
        )
    }
}
