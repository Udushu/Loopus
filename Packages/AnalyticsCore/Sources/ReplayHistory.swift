import Domain
import Foundation

/// One earlier cycle's own forecast, drawn beside the chosen one (ADR 0017, PR 4).
public struct ReplayEarlierForecast: Sendable, Hashable, Identifiable {
    public let cycleAt: Date
    public let forecast: ReplayForecast

    public var id: String { forecast.sourceID }

    public init(cycleAt: Date, forecast: ReplayForecast) {
        self.cycleAt = cycleAt
        self.forecast = forecast
    }
}

/// The forecasts of the reported cycles just before a chosen one. Displayed, never scored, averaged or blended.
public struct ReplayForecastHistory: Sendable, Hashable {
    public static let defaultCount = 3
    public static let maxCount = 6

    /// The chosen cycle.
    public let anchorID: String
    /// How many earlier cycles were asked for.
    public let requested: Int
    /// Newest first, each from its own start and spacing.
    public let forecasts: [ReplayEarlierForecast]
    /// Reported cycles found before the chosen one, at most `requested`. Fewer near the start of a day.
    public let cyclesFound: Int
    /// Upload-only anchors passed over: their forecast's issue time is not known.
    public let skippedUploadOnly: Int
    /// Of the cycles found, those with no stored forecast.
    public let notStored: Int
    /// Of the cycles found, those whose stored forecast was rejected (RP06).
    public let rejected: Int

    /// The reported cycles before `index`, newest first, at most `count`, and the upload-only anchors passed over.
    public static func previous(before index: Int, in cycles: [ReplayCycle], count: Int) -> (cycles: [ReplayCycle], skippedUploadOnly: Int) {
        let wanted = min(max(count, 0), maxCount)
        var found: [ReplayCycle] = []
        var skipped = 0
        var i = min(index, cycles.count) - 1
        while i >= 0, found.count < wanted {
            if cycles[i].anchor.kind == .reportedCycle { found.append(cycles[i]) } else { skipped += 1 }
            i -= 1
        }
        return (found, skipped)
    }

    /// Reads and checks the forecast of each of `previous`. `load` returns the stored forecast of an upload, or nil.
    public static func build(anchorID: String, requested: Int, previous: [ReplayCycle], skippedUploadOnly: Int,
                             load: (ReplayTelemetry) throws -> LoopForecast?) rethrows -> ReplayForecastHistory {
        var forecasts: [ReplayEarlierForecast] = []
        var notStored = 0, rejected = 0
        for cycle in previous {
            guard case .stored = cycle.original.forecast, let stored = try load(cycle.original) else {
                notStored += 1
                continue
            }
            switch ReplayBuilder.forecast(sourceID: stored.id, startAt: stored.startAt, interval: stored.interval,
                                          valuesMgdL: stored.valuesMgdL, intervalIsAssumed: true) {
            case .success(let f): forecasts.append(ReplayEarlierForecast(cycleAt: cycle.anchor.anchorAt, forecast: f))
            case .failure: rejected += 1
            }
        }
        return ReplayForecastHistory(anchorID: anchorID, requested: requested, forecasts: forecasts, cyclesFound: previous.count,
                                     skippedUploadOnly: skippedUploadOnly, notStored: notStored, rejected: rejected)
    }
}

/// A value Loop reported in one upload, at the value's own time.
public struct ReplayReportedPoint: Sendable, Hashable {
    public let at: Date
    public let value: Double
    /// The upload gave no time for the value, so its upload time is used.
    public let atIsUploadTime: Bool

    public init(at: Date, value: Double, atIsUploadTime: Bool) {
        self.at = at
        self.value = value
        self.atIsUploadTime = atIsUploadTime
    }
}

/// Reported values in runs. Between runs nothing was reported: the gap is never filled or bridged.
public struct ReplayReportedSeries: Sendable, Hashable {
    /// Oldest first; each run has at least one point and no step longer than the gap limit.
    public let runs: [[ReplayReportedPoint]]

    public static let empty = ReplayReportedSeries(runs: [])

    public var isEmpty: Bool { runs.isEmpty }

    /// The runs cut to `[start, end]`, a run that crosses an edge kept only inside.
    public func within(_ start: Date, _ end: Date) -> [[ReplayReportedPoint]] {
        runs.map { $0.filter { $0.at >= start && $0.at <= end } }.filter { !$0.isEmpty }
    }
}

/// IOB and COB as reported by Loop, one point per cycle (ADR 0017, PR 4). Not reconstructed, not smoothed.
public enum ReplayReportedLanes {
    /// Points further apart than this are not joined: Loop reported nothing in between.
    public static let maxGap = GapPolicy.default.maxBridgedGap

    public static func iob(_ uploads: [ReplayTelemetry]) -> ReplayReportedSeries {
        series(originals(uploads).compactMap { t in t.iobTime.map { ReplayReportedPoint(at: $0.at, value: t.iob!, atIsUploadTime: $0.basis == .uploadTimeFallback) } })
    }

    public static func cob(_ uploads: [ReplayTelemetry]) -> ReplayReportedSeries {
        series(originals(uploads).compactMap { t in t.cobTime.map { ReplayReportedPoint(at: $0.at, value: t.cob!, atIsUploadTime: $0.basis == .uploadTimeFallback) } })
    }

    /// One upload per cycle, the one shown in replay (`replay.grouping`). Repeats are not drawn twice.
    static func originals(_ uploads: [ReplayTelemetry]) -> [ReplayTelemetry] {
        let all = HalfOpenDateInterval(start: .distantPast, end: .distantFuture)!
        return ReplayBuilder.window(uploads: uploads, in: all).cycles.map(\.original)
    }

    /// Sorted by time; of points at the same time the first is kept. A new run starts after a gap.
    static func series(_ points: [ReplayReportedPoint]) -> ReplayReportedSeries {
        let sorted = points.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
        var runs: [[ReplayReportedPoint]] = []
        for p in sorted {
            if let last = runs.last?.last {
                if p.at == last.at { continue }
                if p.at.timeIntervalSince(last.at) <= maxGap {
                    runs[runs.count - 1].append(p)
                    continue
                }
            }
            runs.append([p])
        }
        return ReplayReportedSeries(runs: runs)
    }
}
