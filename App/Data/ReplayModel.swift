import AnalyticsCore
import Domain
import Foundation
import Observation

/// One local day of cycle replay, read once and kept while cycles are chosen (ADR 0017).
struct ReplayDay: Sendable {
    let key: ReplayModel.DayKey
    /// The local day, `[start, start of next day)`.
    let interval: HalfOpenDateInterval
    let window: ReplayWindow
    /// Readings from a day before this one to the end of its last outcome window, oldest first.
    let samples: [GlucoseSample]
    /// Treatments over the same time.
    let log: TreatmentLog
    let coverage: ReplayCoverage
    let isTruncated: Bool
    /// The review time. Nothing at or after it is shown or compared.
    let now: Date
    let timeZone: TimeZone
    /// The first and the last day that can be chosen, as start of day.
    let firstDay: Date
    let lastDay: Date

    enum CoverageState { case covered, partial, unknown }

    /// Partial when the download does not yet reach back to the start of the day.
    var deviceStatusCoverage: CoverageState {
        guard let c = coverage.deviceStatus else { return .unknown }
        return c.start > interval.start ? .partial : .covered
    }
}

/// What is shown for the chosen cycle. Computed on its own, so choosing a cycle never reads the day again.
struct ReplayDetail: Sendable {
    let cycleID: String
    let dayKey: ReplayModel.DayKey
    /// The cycle's own forecast, checked. Nil when none is stored or it was rejected.
    let forecast: ReplayForecast?
    let forecastIssue: ReplayBuilder.ForecastIssue?
    /// False for forecasts cached by a build that could drop elements.
    let forecastSpacingChecked: Bool
    let outcomes: [ReplayOutcome]
    let later: ReplayLaterEntries
    let reading: ReplayAnchorReading?
}

/// Reads one day of replay in a cancellable background task and keeps the last few (ADR 0017).
/// The latest request wins: a result for an older request is dropped.
@MainActor
@Observable
final class ReplayModel {
    static let hourChoices = [3, 6, 12, 24]

    struct DayKey: Hashable, Sendable {
        /// The site, or "demo". Nothing is kept across a change.
        let scope: String
        let isSynthetic: Bool
        let revision: Date?
        let timeZone: String
        /// Start of the local day.
        let day: Date
    }

    private(set) var day: ReplayDay?
    private(set) var isLoading = false
    private(set) var failure: String?
    private(set) var selectedID: String?
    private(set) var detail: ReplayDetail?

    @ObservationIgnored private var dayTask: Task<Void, Never>?
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    @ObservationIgnored private var requested: DayKey?
    @ObservationIgnored private var cache: [DayKey: ReplayDay] = [:]
    @ObservationIgnored private var cacheOrder: [DayKey] = []
    @ObservationIgnored private var loader: ReportLoader?
    @ObservationIgnored private var freshness: FreshnessPolicy = .default

    var cycles: [ReplayCycle] { day?.window.cycles ?? [] }
    var selectedIndex: Int? { selectedID.flatMap { id in cycles.firstIndex { $0.id == id } } }
    var selected: ReplayCycle? { selectedIndex.map { cycles[$0] } }

    static func key(loader: ReportLoader, day: Date, timeZone: TimeZone) -> DayKey {
        DayKey(scope: loader.replay.scope, isSynthetic: loader.isSynthetic, revision: loader.revision,
               timeZone: timeZone.identifier, day: ReportModel.calendar(timeZone).startOfDay(for: day))
    }

    /// Shows the day of `key`. The newest cycle is chosen unless `keeping` names one of the new day.
    func load(loader: ReportLoader, key: DayKey, freshness: FreshnessPolicy) {
        self.loader = loader
        self.freshness = freshness
        // Another site, or demo against real data: drop everything shown and kept (spec §7).
        if let shown = requested, shown.scope != key.scope || shown.isSynthetic != key.isSynthetic {
            clear()
        }
        requested = key
        dayTask?.cancel()
        if let cached = cache[key] {
            show(cached)
            return
        }
        isLoading = true
        failure = nil
        dayTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                try Self.compute(key, loader: loader, now: Date())
            }
            let outcome = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, self.requested == key else { return }
            self.isLoading = false
            switch outcome {
            case .success(let d):
                self.store(d)
                self.show(d)
            case .failure(let error):
                if !(error is CancellationError) {
                    self.day = nil
                    self.detail = nil
                    self.failure = "Could not read the saved data for this day."
                }
            }
        }
    }

    /// Drops what is shown and kept, and stops running reads.
    func clear() {
        dayTask?.cancel()
        detailTask?.cancel()
        day = nil
        detail = nil
        selectedID = nil
        failure = nil
        isLoading = false
        cache = [:]
        cacheOrder = []
    }

    func select(_ id: String) {
        guard let day, let cycle = day.window.cycles.first(where: { $0.id == id }), let loader else { return }
        selectedID = id
        if detail?.cycleID == id, detail?.dayKey == day.key { return }
        detail = nil
        detailTask?.cancel()
        let freshness = freshness
        detailTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                try Self.detail(for: cycle, day: day, loader: loader, freshness: freshness)
            }
            let outcome = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, self.selectedID == id, self.day?.key == day.key,
                  case .success(let d) = outcome else { return }
            self.detail = d
        }
    }

    /// The cycle before or after the chosen one, within the day.
    func step(_ offset: Int) {
        guard let i = selectedIndex else { return }
        let j = i + offset
        guard cycles.indices.contains(j) else { return }
        select(cycles[j].id)
    }

    private func show(_ d: ReplayDay) {
        isLoading = false
        failure = nil
        day = d
        if let id = selectedID, d.window.cycles.contains(where: { $0.id == id }) {
            select(id)
        } else if let newest = d.window.cycles.last {
            select(newest.id)
        } else {
            selectedID = nil
            detail = nil
        }
    }

    private func store(_ d: ReplayDay) {
        cache[d.key] = d
        cacheOrder.removeAll { $0 == d.key }
        cacheOrder.append(d.key)
        while cacheOrder.count > 3 { cache[cacheOrder.removeFirst()] = nil }
    }

    // MARK: Off the main actor

    nonisolated static func compute(_ key: DayKey, loader: ReportLoader, now: Date) throws -> ReplayDay {
        let timeZone = TimeZone(identifier: key.timeZone) ?? .current
        let calendar = ReportModel.calendar(timeZone)
        let interval = ReplayBuilder.day(containing: key.day, calendar: calendar)
        let uploads = try loader.replay.uploads(ReplayBuilder.uploadInterval(for: interval))
        try Task.checkCancellation()
        let window = ReplayBuilder.window(uploads: uploads.telemetry, in: interval)
        // A day of history before the first cycle for the longest view, and the outcome window after the last.
        let span = HalfOpenDateInterval(start: interval.start.addingTimeInterval(-24 * 3600),
                                        end: interval.end.addingTimeInterval(ReplayOutcomeEvaluation.window + 15 * 60))!
        let samples = try loader.glucose(span)
        try Task.checkCancellation()
        let log = try loader.treatments(span)
        let coverage = try loader.replay.coverage()
        let lastDay = calendar.startOfDay(for: now)
        let oldest = coverage.deviceStatus?.start ?? now.addingTimeInterval(-90 * 86_400)
        return ReplayDay(key: key, interval: interval, window: window, samples: samples, log: log, coverage: coverage,
                         isTruncated: uploads.isTruncated, now: now, timeZone: timeZone,
                         firstDay: min(calendar.startOfDay(for: oldest), lastDay), lastDay: lastDay)
    }

    nonisolated static func detail(for cycle: ReplayCycle, day: ReplayDay, loader: ReportLoader,
                                   freshness: FreshnessPolicy) throws -> ReplayDetail {
        var forecast: ReplayForecast?
        var issue: ReplayBuilder.ForecastIssue?
        var checked = true
        if case .stored(let spacingChecked) = cycle.original.forecast {
            checked = spacingChecked
            if let stored = try loader.replay.forecast(cycle.original.sourceID) {
                // Loop's 5-minute spacing is not read from the upload: it is still an assumption.
                switch ReplayBuilder.forecast(sourceID: stored.id, startAt: stored.startAt, interval: stored.interval,
                                              valuesMgdL: stored.valuesMgdL, intervalIsAssumed: true) {
                case .success(let f): forecast = f
                case .failure(let e): issue = e
                }
            }
        }
        let anchor = cycle.anchor
        return ReplayDetail(
            cycleID: cycle.id, dayKey: day.key, forecast: forecast, forecastIssue: issue, forecastSpacingChecked: checked,
            outcomes: ReplayOutcomeEvaluation.outcomes(anchor: anchor, forecast: forecast, samples: day.samples, now: day.now),
            later: ReplayOutcomeEvaluation.laterEntries(after: anchor.anchorAt, log: day.log, covered: day.coverage.treatments, now: day.now),
            reading: ReplayBuilder.anchorReading(at: anchor.anchorAt, in: day.samples, freshness: freshness)
        )
    }
}
