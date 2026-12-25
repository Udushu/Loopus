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
    /// Uploaded profiles by start time (`ReplayContextJoin.ordered`).
    let profiles: [ReplayProfileVersion]
    /// The scheduled basal over `samples`' time, from the profile version then in effect. Reconstructed context.
    let scheduled: [BasalTimeline.Step]
    /// IOB and COB as reported by Loop in the uploads read for the day (PR 4), one point per cycle.
    let iob: ReplayReportedSeries
    let cob: ReplayReportedSeries
    /// The uploads read for the day, by upload time: outside it the lanes show nothing known.
    let uploadsRead: HalfOpenDateInterval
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
    /// What the saved data says about the cycle's time, read now (`replay.context` v1).
    let context: ReplayContext
}

/// A time another screen asked replay to show, and the cycle chosen for it.
struct ReplayFocus: Equatable {
    let requested: Date
    let cycleAt: Date
    /// The nearest cycle is more than half a cycle period away.
    let isGap: Bool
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
    /// Set when a deep link chose the cycle; cleared by the next choice.
    private(set) var focus: ReplayFocus?
    /// The earlier forecasts of the chosen cycle, when asked for (PR 4).
    private(set) var history: ReplayForecastHistory?

    @ObservationIgnored private var dayTask: Task<Void, Never>?
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    /// Earlier forecasts asked for; 0 when the comparison is off.
    @ObservationIgnored private var historyCount = 0
    @ObservationIgnored private var requested: DayKey?
    @ObservationIgnored private var cache: [DayKey: ReplayDay] = [:]
    @ObservationIgnored private var cacheOrder: [DayKey] = []
    @ObservationIgnored private var loader: ReportLoader?
    @ObservationIgnored private var freshness: FreshnessPolicy = .default
    /// A time asked for by another screen, applied once to the first day that contains it.
    @ObservationIgnored private var pendingFocus: Date?

    var cycles: [ReplayCycle] { day?.window.cycles ?? [] }
    var selectedIndex: Int? { selectedID.flatMap { id in cycles.firstIndex { $0.id == id } } }
    var selected: ReplayCycle? { selectedIndex.map { cycles[$0] } }

    static func key(loader: ReportLoader, day: Date, timeZone: TimeZone) -> DayKey {
        DayKey(scope: loader.replay.scope, isSynthetic: loader.isSynthetic, revision: loader.revision,
               timeZone: timeZone.identifier, day: ReportModel.calendar(timeZone).startOfDay(for: day))
    }

    /// Asks for the cycle nearest to `date` when its day is shown.
    func request(focus date: Date) { pendingFocus = date }

    /// Shows the day of `key`. The cycle shown before is kept when the new day has it, else the newest is chosen.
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
        historyTask?.cancel()
        day = nil
        detail = nil
        history = nil
        selectedID = nil
        focus = nil
        failure = nil
        isLoading = false
        cache = [:]
        cacheOrder = []
    }

    func select(_ id: String) {
        guard let day, let cycle = day.window.cycles.first(where: { $0.id == id }), let loader else { return }
        if focus.map({ $0.cycleAt != cycle.anchor.anchorAt }) ?? false { focus = nil }
        selectedID = id
        loadHistory()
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

    /// Shows the forecasts of up to `count` reported cycles before the chosen one; 0 turns the comparison off.
    func showEarlierForecasts(_ count: Int) {
        historyCount = min(max(count, 0), ReplayForecastHistory.maxCount)
        loadHistory()
    }

    /// Reads only the forecasts of the few cycles shown, by their uploads (spec §11.1).
    private func loadHistory() {
        let count = historyCount
        guard count > 0, let day, let i = selectedIndex, let loader else {
            historyTask?.cancel()
            history = nil
            return
        }
        let cycles = day.window.cycles
        let id = cycles[i].id
        if let h = history, h.anchorID == id, h.requested == count { return }
        historyTask?.cancel()
        history = nil
        historyTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                let previous = ReplayForecastHistory.previous(before: i, in: cycles, count: count)
                return try ReplayForecastHistory.build(anchorID: id, requested: count, previous: previous.cycles,
                                                       skippedUploadOnly: previous.skippedUploadOnly) { t in
                    try Task.checkCancellation()
                    return try loader.replay.forecast(t.sourceID)
                }
            }
            let outcome = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, self.selectedID == id, self.historyCount == count, self.day?.key == day.key,
                  case .success(let h) = outcome else { return }
            self.history = h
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
        if let wanted = pendingFocus, d.interval.contains(wanted), let i = Self.nearest(to: wanted, in: d.window.cycles) {
            pendingFocus = nil
            let cycle = d.window.cycles[i]
            focus = ReplayFocus(requested: wanted, cycleAt: cycle.anchor.anchorAt,
                                isGap: abs(cycle.anchor.anchorAt.timeIntervalSince(wanted)) > ReplayBuilder.nominalCyclePeriod / 2)
            select(cycle.id)
        } else if let id = selectedID, d.window.cycles.contains(where: { $0.id == id }) {
            select(id)
        } else if let newest = d.window.cycles.last {
            select(newest.id)
        } else {
            selectedID = nil
            detail = nil
            history = nil
        }
    }

    /// The cycle chosen for a time asked for by another screen: the nearest, or across a gap the nearest
    /// on either side, the earlier on a tie. Its distance is shown, so a gap never looks like a cycle.
    nonisolated static func nearest(to date: Date, in cycles: [ReplayCycle]) -> Int? {
        switch ReplayBuilder.pick(near: date, in: cycles) {
        case .cycle(let i, _): return i
        case .gap(let previous, let next):
            guard let p = previous else { return next }
            guard let n = next else { return p }
            let dp = date.timeIntervalSince(cycles[p].anchor.anchorAt), dn = cycles[n].anchor.anchorAt.timeIntervalSince(date)
            return dp <= dn ? p : n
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
        let read = ReplayBuilder.uploadInterval(for: interval)
        let uploads = try loader.replay.uploads(read)
        try Task.checkCancellation()
        let window = ReplayBuilder.window(uploads: uploads.telemetry, in: interval)
        // A day of history before the first cycle for the longest view, and the outcome window after the last.
        let span = HalfOpenDateInterval(start: interval.start.addingTimeInterval(-24 * 3600),
                                        end: interval.end.addingTimeInterval(ReplayOutcomeEvaluation.window + 15 * 60))!
        let samples = try loader.glucose(span)
        try Task.checkCancellation()
        let log = try loader.treatments(span)
        let coverage = try loader.replay.coverage()
        let profiles = ReplayContextJoin.ordered(try loader.replay.profiles())
        let lastDay = calendar.startOfDay(for: now)
        let oldest = coverage.deviceStatus?.start ?? now.addingTimeInterval(-90 * 86_400)
        return ReplayDay(key: key, interval: interval, window: window, samples: samples, log: log, coverage: coverage,
                         profiles: profiles, scheduled: ReplayContextJoin.scheduledSteps(profiles, in: span),
                         iob: ReplayReportedLanes.iob(uploads.telemetry), cob: ReplayReportedLanes.cob(uploads.telemetry),
                         uploadsRead: read,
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
            reading: ReplayBuilder.anchorReading(at: anchor.anchorAt, in: day.samples, freshness: freshness),
            context: ReplayContextJoin.context(at: anchor.anchorAt, profiles: day.profiles, log: day.log,
                                               treatmentsCovered: day.coverage.treatments)
        )
    }
}
