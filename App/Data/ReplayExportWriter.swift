import AnalyticsCore
import Domain
import Foundation

/// Writes the cycle export (ADR 0017, PR 6) into a new temporary folder with complete file protection, as the
/// report export does (ADR 0007). The caller deletes the folder when the share sheet closes.
enum ReplayExportWriter {
    enum Scope: String, CaseIterable, Identifiable, Sendable {
        case cycle
        case day

        var id: String { rawValue }
        var title: String { self == .cycle ? "This cycle" : "This day" }
    }

    /// - Parameter notes: the owner's notes by cycle ID, passed only when the owner included them.
    nonisolated static func write(scope: Scope, cycle: ReplayCycle, day: ReplayDay, loader: ReportLoader, unit: GlucoseUnit,
                                  notes: [String: String]?) async throws -> [URL] {
        try await Task.detached(priority: .userInitiated) {
            let cycles: [ReplayCycle]
            let range: HalfOpenDateInterval
            switch scope {
            case .cycle:
                cycles = [cycle]
                range = HalfOpenDateInterval(start: cycle.anchor.anchorAt, end: cycle.anchor.anchorAt.addingTimeInterval(1))!
            case .day:
                cycles = day.window.cycles
                range = day.interval
            }
            // All the points of each original forecast, read once for the uploads of the range.
            var stored: [String: LoopForecast] = [:]
            if cycles.contains(where: { if case .stored = $0.original.forecast { true } else { false } }) {
                let read = ReplayBuilder.uploadInterval(for: range)
                for f in try loader.replay.forecasts(read, 1_000) where stored[f.id] == nil { stored[f.id] = f }
            }
            var rows: [ReplayExportCycle] = []
            for c in cycles {
                try Task.checkCancellation()
                var forecast: ReplayForecast?
                var rejected = false
                if case .stored = c.original.forecast, let f = stored[c.original.sourceID] {
                    switch ReplayBuilder.forecast(sourceID: f.id, startAt: f.startAt, interval: f.interval, valuesMgdL: f.valuesMgdL,
                                                  intervalIsAssumed: true) {
                    case .success(let checked): forecast = checked
                    case .failure: rejected = true
                    }
                }
                rows.append(ReplayExportCycle(
                    cycle: c, forecast: forecast, forecastRejected: rejected,
                    outcomes: ReplayOutcomeEvaluation.outcomes(anchor: c.anchor, forecast: forecast, samples: day.samples, now: day.now),
                    note: notes?[c.id]))
            }
            let context = ReplayExport.Context(
                range: range, timeZone: day.timeZone, generatedAt: Date(), isSynthetic: loader.isSynthetic, displayUnit: unit,
                coverage: day.coverage.deviceStatus, treatmentsCoverage: day.coverage.treatments, includeNotes: notes != nil,
                isTruncated: scope == .day && day.isTruncated)
            let files = ReplayExport.files(rows, context: context)

            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("LoopusExport-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = DateFormatter()
            name.calendar = Calendar(identifier: .gregorian)
            name.locale = Locale(identifier: "en_US_POSIX")
            name.timeZone = day.timeZone
            name.dateFormat = scope == .cycle ? "yyyy-MM-dd'_'HHmmss" : "yyyy-MM-dd"
            let stamp = name.string(from: scope == .cycle ? cycle.anchor.anchorAt : day.interval.start)
            let prefix = loader.isSynthetic ? "loopus-demo-replay" : "loopus-replay"
            var urls: [URL] = []
            for file in files {
                let url = folder.appendingPathComponent("\(prefix)-\(file.name)-\(stamp).csv")
                try Data(file.text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
                urls.append(url)
            }
            return urls
        }.value
    }
}
