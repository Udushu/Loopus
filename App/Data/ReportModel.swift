import AnalyticsCore
import Domain
import Foundation
import Observation

/// What the Reports screen asks for: a preset length or whole custom days.
enum ReportSelection: Hashable {
    case preset(ReportPreset)
    case custom(firstDay: Date, lastDay: Date)
}

/// Everything Reports shows for one window. Computed off the main actor by `AnalyticsCore`;
/// the views only format it (AGENTS.md: the UI never computes clinical statistics).
struct ReportResult: Sendable {
    let interval: HalfOpenDateInterval
    let timeZone: TimeZone
    let report: GlucoseReport
    let previous: GlucoseReport
    let agp: AGP
    let hourly: HourlyDistribution
    let split: WeekdayWeekendSplit
    /// Time in range for each whole local day (ADR 0015). A preset of N days gives today and the N − 1 days before.
    let daily: DailyRange
    /// Daily overlays, newest last. At most `ReportModel.overlayDayLimit` days, so the chart stays fast.
    let traces: [DailyTrace]
    let tracesTruncated: Bool
    let isSynthetic: Bool

    var comparison: GlucoseReportComparison { GlucoseReportComparison(current: report, previous: previous) }
}

/// Runs report work in a cancellable background task and keeps recent results.
@MainActor
@Observable
final class ReportModel {
    nonisolated static let overlayDayLimit = 14

    var selection: ReportSelection = .preset(.days14)
    private(set) var result: ReportResult?
    private(set) var isComputing = false
    private(set) var failure: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var cache: [Key: ReportResult] = [:]
    @ObservationIgnored private var cacheOrder: [Key] = []

    private struct Key: Hashable {
        let selection: ReportSelection
        let inRange: UserRange
        let tightRange: UserRange
        let timeZone: String
        let revision: Date?
        let isSynthetic: Bool
        let versions = [GlucoseReport.metricVersion, AGP.metricVersion, DailyRange.metricVersion, GlucoseTimeline.policyVersion]
    }

    /// Recomputes when the key changed. A preset window ends at the time it is computed.
    func update(loader: ReportLoader, inRange: UserRange, tightRange: UserRange, timeZone: TimeZone = .current) {
        let key = Key(selection: selection, inRange: inRange, tightRange: tightRange,
                      timeZone: timeZone.identifier, revision: loader.revision, isSynthetic: loader.isSynthetic)
        if let cached = cache[key] {
            task?.cancel()
            isComputing = false
            result = cached
            failure = nil
            return
        }
        task?.cancel()
        isComputing = true
        let selection = selection
        task = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                try Self.compute(selection: selection, loader: loader, inRange: inRange, tightRange: tightRange,
                                 timeZone: timeZone, now: Date())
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
                self.failure = nil
                self.store(r, for: key)
            case .failure(let error):
                if !(error is CancellationError) {
                    self.failure = "Could not read the saved data for this report."
                }
            }
        }
    }

    private func store(_ r: ReportResult, for key: Key) {
        cache[key] = r
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > 8 {
            cache[cacheOrder.removeFirst()] = nil
        }
    }

    nonisolated static func calendar(_ timeZone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }

    nonisolated static func interval(for selection: ReportSelection, now: Date, calendar: Calendar) -> HalfOpenDateInterval {
        switch selection {
        case .preset(let p):
            return ReportWindow.last(p.days, now: now, calendar: calendar)
        case let .custom(first, last):
            return ReportWindow.days(from: first, through: last, now: now, calendar: calendar)
                ?? ReportWindow.last(1, now: now, calendar: calendar)
        }
    }

    /// Whole local days for the daily figures. A custom window already is.
    nonisolated static func dailyInterval(for selection: ReportSelection, now: Date, calendar: Calendar) -> HalfOpenDateInterval {
        switch selection {
        case .preset(let p): ReportWindow.wholeDays(p.days, now: now, calendar: calendar)
        case .custom: interval(for: selection, now: now, calendar: calendar)
        }
    }

    nonisolated static func compute(selection: ReportSelection, loader: ReportLoader, inRange: UserRange,
                                    tightRange: UserRange, timeZone: TimeZone, now: Date) throws -> ReportResult {
        let calendar = Self.calendar(timeZone)
        let interval = Self.interval(for: selection, now: now, calendar: calendar)
        let previousInterval = ReportWindow.previous(interval)
        let fetch = ReportWindow.fetchInterval(for: HalfOpenDateInterval(start: previousInterval.start, end: interval.end)!)
        let dailyInterval = Self.dailyInterval(for: selection, now: now, calendar: calendar)
        let dailyFetch = DailyRange.fetchInterval(for: dailyInterval, calendar: calendar)
        // One read covers both windows, with a gap length either side for clipping, and the daily figures.
        let allSamples = try loader.glucose(HalfOpenDateInterval(start: min(fetch.start, dailyFetch.start),
                                                                 end: max(fetch.end, dailyFetch.end))!)
        // Days read only for the running figure must not change the count of repeated readings.
        let samples = allSamples.filter { fetch.contains($0.measuredAt) }
        try Task.checkCancellation()

        let timeline = GlucoseTimeline(samples: samples, interval: interval)
        let report = GlucoseReport(timeline: timeline, inRange: inRange, tightRange: tightRange)
        let previous = GlucoseReport(timeline: GlucoseTimeline(samples: samples, interval: previousInterval),
                                     inRange: inRange, tightRange: tightRange)
        try Task.checkCancellation()
        let agp = AGP(timeline: timeline, calendar: calendar)
        try Task.checkCancellation()
        let hourly = HourlyDistribution(timeline: timeline, calendar: calendar)
        let split = WeekdayWeekendSplit(timeline: timeline, calendar: calendar, inRange: inRange, tightRange: tightRange)
        try Task.checkCancellation()
        let daily = DailyRange(samples: allSamples, interval: dailyInterval, calendar: calendar, inRange: inRange, tightRange: tightRange)
        try Task.checkCancellation()
        let days = ReportWindow.localDays(in: interval, calendar: calendar)
        let shownDays = days.suffix(overlayDayLimit)
        let overlayStart = shownDays.first?.start ?? interval.start
        let traces = DailyTrace.traces(
            timeline.restricted(to: [HalfOpenDateInterval(start: overlayStart, end: interval.end)!]), calendar: calendar)
        return ReportResult(interval: interval, timeZone: timeZone, report: report, previous: previous, agp: agp,
                            hourly: hourly, split: split, daily: daily, traces: traces, tracesTruncated: days.count > shownDays.count,
                            isSynthetic: loader.isSynthetic)
    }

    // MARK: Export

    /// Writes the three CSV files for the current window into a new temporary folder with complete
    /// file protection. The caller deletes the folder when the share sheet closes.
    nonisolated static func writeExport(_ result: ReportResult, loader: ReportLoader) async throws -> [URL] {
        try await Task.detached(priority: .userInitiated) {
            let interval = result.interval
            let samples = try loader.glucose(interval)
            let treatments = try loader.treatments(interval)
            let zone = result.timeZone
            let files = [
                ("glucose", CSVExport.glucose(samples, in: interval, timeZone: zone)),
                ("treatments", CSVExport.treatments(treatments, in: interval, timeZone: zone)),
                ("summary", CSVExport.summary(result.report, timeZone: zone, generatedAt: Date(), isSynthetic: result.isSynthetic)),
            ]
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("LoopusExport-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let day = DateFormatter()
            day.calendar = Calendar(identifier: .gregorian)
            day.locale = Locale(identifier: "en_US_POSIX")
            day.timeZone = zone
            day.dateFormat = "yyyy-MM-dd"
            let span = "\(day.string(from: interval.start))_to_\(day.string(from: interval.end.addingTimeInterval(-1)))"
            let prefix = result.isSynthetic ? "loopus-demo" : "loopus"
            var urls: [URL] = []
            for (name, text) in files {
                let url = folder.appendingPathComponent("\(prefix)-\(name)-\(span).csv")
                try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
                urls.append(url)
            }
            return urls
        }.value
    }

    nonisolated static func deleteExport(_ urls: [URL]) {
        guard let folder = urls.first?.deletingLastPathComponent(),
              folder.lastPathComponent.hasPrefix("LoopusExport-") else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
