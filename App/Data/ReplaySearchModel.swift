import AnalyticsCore
import Domain
import Foundation
import Observation

/// What one finished search found.
struct ReplaySearchFound: Sendable {
    let scope: String
    let isSynthetic: Bool
    let range: HalfOpenDateInterval
    let query: ReplaySearchQuery
    let matches: [ReplaySearchMatch]
    /// Matches past `ReplaySearchModel.shownLimit`, not listed.
    let notShown: Int
    let cyclesSearched: Int
    /// Some cache reads stopped at their limit: cycles may be missing.
    let isTruncated: Bool
    let timeZone: TimeZone
}

/// Searches the cycles of one range in the cache with `replay.search` v1 (ADR 0017, PR 5). Off the main actor, a
/// few days at a time, cancellable. A new search, another range or another site cancels the running one.
@MainActor
@Observable
final class ReplaySearchModel {
    static let dayChoices = [1, 3, 7, 14, 30, 90]
    static let thresholdChoicesMgdL: [Double] = [20, 30, 40, 60, 80, 100]
    /// At most this many results are listed; the rest are counted.
    static let shownLimit = 500

    private(set) var result: ReplaySearchFound?
    private(set) var isSearching = false
    /// Days of the range done, while searching.
    private(set) var progress: (done: Int, of: Int)?
    private(set) var failure: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    /// Starts a search, cancelling any running one.
    func search(loader: ReportLoader, days: Int, query: ReplaySearchQuery, timeZone: TimeZone, now: Date = Date()) {
        cancel()
        generation += 1
        let mine = generation
        isSearching = true
        failure = nil
        result = nil
        let calendar = ReportModel.calendar(timeZone)
        let limit = Self.shownLimit
        let onProgress: @MainActor @Sendable (Int, Int) -> Void = { [weak self] done, total in
            guard let self, self.generation == mine else { return }
            self.progress = (done, total)
        }
        task = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { () throws -> ReplaySearchFound in
                let oldest = try loader.replay.coverage().deviceStatus?.start
                let range = ReplaySearch.range(days: days, endingOn: now, oldest: oldest, calendar: calendar)
                let chunks = ReplaySearch.chunks(range, calendar: calendar)
                var matches: [ReplaySearchMatch] = []
                var cycles = 0
                var truncated = false
                for (n, chunk) in chunks.enumerated() {
                    try Task.checkCancellation()
                    let read = ReplayBuilder.uploadInterval(for: chunk)
                    let uploads = try loader.replay.uploads(read)
                    truncated = truncated || uploads.isTruncated
                    let window = ReplayBuilder.window(uploads: uploads.telemetry, in: chunk)
                    cycles += window.cycles.count
                    let samples = try loader.glucose(HalfOpenDateInterval(
                        start: chunk.start.addingTimeInterval(-ReplaySearch.gapAtAnchor - 60),
                        end: chunk.end.addingTimeInterval(ReplayOutcomeEvaluation.window + 15 * 60))!)
                        .sorted { $0.measuredAt < $1.measuredAt }
                    var forecasts: [String: LoopForecast] = [:]
                    if query.criteria.contains(.forecastError) {
                        for f in try loader.replay.forecasts(read, 30) where forecasts[f.id] == nil { forecasts[f.id] = f }
                    }
                    try Task.checkCancellation()
                    matches += try ReplaySearch.matches(in: window, query: query, samples: samples, forecasts: forecasts, now: now)
                    await onProgress(n + 1, chunks.count)
                }
                return ReplaySearchFound(scope: loader.replay.scope, isSynthetic: loader.isSynthetic, range: range, query: query,
                              matches: Array(matches.prefix(limit)), notShown: max(0, matches.count - limit),
                              cyclesSearched: cycles, isTruncated: truncated, timeZone: timeZone)
            }
            let outcome = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, self.generation == mine else { return }
            self.isSearching = false
            self.progress = nil
            switch outcome {
            case .success(let r): self.result = r
            case .failure(let error):
                if !(error is CancellationError) { self.failure = "Could not read the saved data for this range." }
            }
        }
    }

    /// Stops the running search, if any. What was found before stays only if the search had finished.
    func cancel() {
        task?.cancel()
        task = nil
        generation += 1
        isSearching = false
        progress = nil
    }

    /// Drops everything shown: another range, criteria or site.
    func clear() {
        cancel()
        result = nil
        failure = nil
    }
}
