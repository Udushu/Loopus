import AnalyticsCore
import Domain
import Foundation
import Observation

enum AnalysisSegment: String, CaseIterable, Identifiable {
    case windows, meals, forecast, changes, quality

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Changes of settings and what is needed to compare the days around one of them.
struct SettingsHistory: Sendable {
    /// Changes inside the chosen range, newest first.
    let shown: [SettingsChange]
    /// Every known change, oldest first. The limits of a comparison depend on all of them.
    let all: [SettingsChange]
    let profiles: ProfileHistory
    /// The oldest downloaded treatment time.
    let dataStart: Date?
    let now: Date
}

enum AnalysisContent: Sendable {
    case windows([TimeWindowReport])
    /// The comparison by basal before the meal, and the timeline for the chart of one meal.
    case meals(MealReport, MealBasalComparison, GlucoseTimeline)
    case forecast(ForecastEvaluation)
    case changes(SettingsHistory)
    case quality(DataQualityReport)
}

struct AnalysisResult: Sendable {
    let segment: AnalysisSegment
    let interval: HalfOpenDateInterval
    let timeZone: TimeZone
    let content: AnalysisContent
    let isSynthetic: Bool
}

struct ComparisonResult: Sendable {
    let search: ChangeWindows.Search
    /// Nil when there is not one whole day on each side.
    let comparison: SettingsComparison?
}

struct SitesResult: Sendable {
    let report: SiteReport
    let timeZone: TimeZone
}

struct AtlasResult: Sendable {
    let report: AtlasReport
    let timeZone: TimeZone
}

/// Runs one part of the analysis at a time in a cancellable background task and keeps recent
/// results, like `InsulinModel`.
@MainActor
@Observable
final class AnalysisModel {
    static let rangeChoices = [14, 30, 90]
    /// Sites are always compared over this time: a shorter one holds too few of them.
    nonisolated static let siteDays = 90
    /// Atlas uses all the time the cache keeps.
    nonisolated static let atlasDays = 90

    private(set) var result: AnalysisResult?
    private(set) var isComputing = false
    private(set) var failure: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var cache: [Key: AnalysisResult] = [:]
    @ObservationIgnored private var cacheOrder: [Key] = []

    /// Everything that changes the result. Settings that a segment does not use are left out.
    struct Key: Hashable {
        let segment: AnalysisSegment
        let days: Int
        let windows: [TimeWindow]
        let meals: MealOptions
        let insulinType: InsulinType
        let inRange: UserRange?
        let tightRange: UserRange?
        let timeZone: String
        let revision: Date?
        let day: Date
        /// Nil for real data.
        let scenario: DemoScenario?

        init(segment: AnalysisSegment, days: Int, windows: [TimeWindow], meals: MealOptions, insulinType: InsulinType,
             inRange: UserRange, tightRange: UserRange,
             timeZone: TimeZone, revision: Date?, scenario: DemoScenario?) {
            self.segment = segment
            self.days = days
            self.windows = segment == .windows ? windows : []
            self.meals = segment == .meals ? meals : .default
            self.insulinType = segment == .meals ? insulinType : .default
            self.inRange = segment == .windows ? inRange : nil
            self.tightRange = segment == .windows ? tightRange : nil
            self.timeZone = timeZone.identifier
            self.revision = revision
            self.day = ReportModel.calendar(timeZone).startOfDay(for: Date())
            self.scenario = scenario
        }
    }

    func update(loader: ReportLoader, key: Key) {
        task?.cancel()
        if let cached = cache[key] {
            isComputing = false
            result = cached
            failure = nil
            return
        }
        // Never show demo results for a real site, or the reverse.
        if result?.isSynthetic != loader.isSynthetic || result?.segment != key.segment { result = nil }
        isComputing = true
        failure = nil
        task = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                try Self.compute(key, loader: loader, now: Date())
            }
            let outcome = await withTaskCancellationHandler {
                await work.result
            } onCancel: {
                work.cancel()
            }
            guard let self, !Task.isCancelled else { return }
            self.isComputing = false
            switch outcome {
            case .success(let r):
                self.result = r
                self.store(r, for: key)
            case .failure(let error):
                if !(error is CancellationError) {
                    self.result = nil
                    self.failure = "Could not read the saved data for this analysis."
                }
            }
        }
    }

    private func store(_ r: AnalysisResult, for key: Key) {
        cache[key] = r
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > 8 {
            cache[cacheOrder.removeFirst()] = nil
        }
    }

    nonisolated static func compute(_ key: Key, loader: ReportLoader, now: Date) throws -> AnalysisResult {
        let timeZone = TimeZone(identifier: key.timeZone) ?? .current
        let calendar = ReportModel.calendar(timeZone)
        let interval = ReportWindow.wholeDays(key.days, now: now, calendar: calendar)
        let content: AnalysisContent
        switch key.segment {
        case .windows:
            content = .windows(try windows(key, loader, interval, calendar))
        case .meals:
            content = try meals(key, loader, interval)
        case .forecast:
            let forecasts = try loader.forecasts(interval)
            try Task.checkCancellation()
            let fetch = ReportWindow.fetchInterval(for: interval)
            let samples = try loader.glucose(fetch)
            try Task.checkCancellation()
            content = .forecast(ForecastEvaluation(forecasts: forecasts, samples: samples,
                                                   timeline: GlucoseTimeline(samples: samples, interval: fetch),
                                                   log: try loader.treatments(interval), interval: interval))
        case .changes:
            // Profiles are read from the beginning whatever the window is, so a short one is enough.
            let recent = HalfOpenDateInterval(start: now.addingTimeInterval(-3600), end: now)!
            let inputs = try loader.insulin(recent)
            let all = SettingsChange.find(in: inputs.profiles, calendar: calendar)
            let shown = all.filter { $0.day.start >= interval.start }
            content = .changes(SettingsHistory(shown: shown.reversed(), all: all, profiles: inputs.profiles,
                                               dataStart: inputs.covered?.start, now: now))
        case .quality:
            // Readings after now are read too: a time in the future is one of the checks.
            let open = HalfOpenDateInterval(start: interval.start, end: .distantFuture)!
            content = .quality(DataQualityReport(samples: try loader.glucose(open), interval: interval))
        }
        try Task.checkCancellation()
        return AnalysisResult(segment: key.segment, interval: interval, timeZone: timeZone, content: content, isSynthetic: loader.isSynthetic)
    }

    nonisolated private static func windows(_ key: Key, _ loader: ReportLoader, _ interval: HalfOpenDateInterval, _ calendar: Calendar) throws -> [TimeWindowReport] {
        let fetch = ReportWindow.fetchInterval(for: interval)
        let timeline = GlucoseTimeline(samples: try loader.glucose(fetch), interval: fetch)
        try Task.checkCancellation()
        let inputs = try loader.insulin(interval)
        let basal = BasalReconstruction(inputs: inputs, interval: interval)
        var reports: [TimeWindowReport] = []
        for window in key.windows {
            try Task.checkCancellation()
            reports.append(TimeWindowReport(window: window, timeline: timeline, basal: basal, inputs: inputs, interval: interval,
                                            calendar: calendar, inRange: key.inRange, tightRange: key.tightRange))
        }
        return reports
    }

    nonisolated private static func meals(_ key: Key, _ loader: ReportLoader, _ interval: HalfOpenDateInterval) throws -> AnalysisContent {
        // Early enough for the insulin still active before the first meal.
        let lookback = MealReport.insulinLookback(key.insulinType)
        let wide = HalfOpenDateInterval(start: interval.start.addingTimeInterval(-lookback), end: interval.end)!
        let fetch = ReportWindow.fetchInterval(for: wide)
        let samples = try loader.glucose(fetch)
        let timeline = GlucoseTimeline(samples: samples, interval: fetch)
        try Task.checkCancellation()
        let inputs = try loader.insulin(wide)
        try Task.checkCancellation()
        let basal = BasalReconstruction(inputs: inputs, interval: wide)
        let reported = try loader.reportedIOB(wide)
        try Task.checkCancellation()
        func report(_ options: MealOptions) -> MealReport {
            MealReport(samples: samples, timeline: timeline, basal: basal, inputs: inputs, interval: interval, options: options,
                       insulinType: key.insulinType, reportedIOB: reported)
        }
        let shown = report(key.meals)
        try Task.checkCancellation()
        // The comparison always follows meals for the same time, whatever is chosen for the list.
        let long = MealOptions(groupingMinutes: key.meals.groupingMinutes, observationHours: MealBasalComparison.observationHours) ?? key.meals
        let comparison = MealBasalComparison(report: long == key.meals ? shown : report(long))
        return .meals(shown, comparison, timeline)
    }

    /// Pod sites compared with each other. Calculated when the screen opens.
    nonisolated static func sites(loader: ReportLoader, inRange: UserRange, timeZone: TimeZone, now: Date) throws -> SitesResult {
        let calendar = ReportModel.calendar(timeZone)
        let interval = ReportWindow.wholeDays(siteDays, now: now, calendar: calendar)
        let fetch = ReportWindow.fetchInterval(for: interval)
        let timeline = GlucoseTimeline(samples: try loader.glucose(fetch), interval: fetch)
        try Task.checkCancellation()
        let forecasts = try loader.forecasts(interval)
        try Task.checkCancellation()
        let inputs = try loader.insulin(interval)
        try Task.checkCancellation()
        let report = SiteReport(timeline: timeline, forecasts: forecasts, basal: BasalReconstruction(inputs: inputs, interval: interval),
                                inputs: inputs, interval: interval, calendar: calendar, inRange: inRange)
        return SitesResult(report: report, timeZone: timeZone)
    }

    /// Whole days compared with each other. Calculated when the screen opens; nothing is stored.
    nonisolated static func atlas(loader: ReportLoader, timeZone: TimeZone, now: Date) throws -> AtlasResult {
        let calendar = ReportModel.calendar(timeZone)
        // Today is not used, so one more day gives 90 whole ones.
        let interval = ReportWindow.wholeDays(atlasDays + 1, now: now, calendar: calendar)
        let fetch = ReportWindow.fetchInterval(for: interval)
        let timeline = GlucoseTimeline(samples: try loader.glucose(fetch), interval: fetch)
        try Task.checkCancellation()
        let inputs = try loader.insulin(interval)
        try Task.checkCancellation()
        let report = AtlasReport(timeline: timeline, basal: BasalReconstruction(inputs: inputs, interval: interval), inputs: inputs,
                                 interval: interval, calendar: calendar)
        return AtlasResult(report: report, timeZone: timeZone)
    }

    /// The days before and after one change. Calculated when its screen opens.
    nonisolated static func compare(_ change: SettingsChange, in history: SettingsHistory, days: Int, loader: ReportLoader,
                                    inRange: UserRange, tightRange: UserRange, timeZone: TimeZone) throws -> ComparisonResult {
        let calendar = ReportModel.calendar(timeZone)
        let search = ChangeWindows.find(for: change, in: history.all, history: history.profiles, requestedDays: days,
                                        dataStart: history.dataStart, now: history.now, calendar: calendar)
        guard let windows = search.windows else { return ComparisonResult(search: search, comparison: nil) }
        let span = HalfOpenDateInterval(start: windows.before.start, end: windows.after.end)!
        let samples = try loader.glucose(ReportWindow.fetchInterval(for: span))
        try Task.checkCancellation()
        let inputs = try loader.insulin(span)
        try Task.checkCancellation()
        let comparison = SettingsComparison(change: change, windows: windows, samples: samples, inputs: inputs, calendar: calendar,
                                            inRange: inRange, tightRange: tightRange)
        return ComparisonResult(search: search, comparison: comparison)
    }
}
