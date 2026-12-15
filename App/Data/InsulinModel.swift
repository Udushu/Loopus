import AnalyticsCore
import Domain
import Foundation
import Observation

/// What the Insulin screen asks for. Always whole local days; today is included and partial.
enum InsulinSelection: Hashable {
    case days(Int)
    case custom(firstDay: Date, lastDay: Date)

    static let presets = [7, 14, 30, 90]
}

struct InsulinResult: Sendable {
    let interval: HalfOpenDateInterval
    let timeZone: TimeZone
    let report: InsulinReport
    let isSynthetic: Bool
}

/// Runs the insulin report in a cancellable background task and keeps recent results, like `ReportModel`.
@MainActor
@Observable
final class InsulinModel {
    var selection: InsulinSelection = .days(14)
    private(set) var result: InsulinResult?
    private(set) var isComputing = false
    private(set) var failure: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var cache: [Key: InsulinResult] = [:]
    @ObservationIgnored private var cacheOrder: [Key] = []

    /// Everything that changes the result. `day` makes a new local day a new report.
    struct Key: Hashable {
        let selection: InsulinSelection
        let timeZone: String
        let revision: Date?
        let day: Date
        /// Nil for real data.
        let scenario: DemoScenario?
        let weights: [WeightEntry]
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
        if result?.isSynthetic != loader.isSynthetic { result = nil }
        isComputing = true
        let timeZone = TimeZone(identifier: key.timeZone) ?? .current
        task = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                try Self.compute(selection: key.selection, loader: loader, weights: key.weights, timeZone: timeZone, now: Date())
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
                    self.result = nil
                    self.failure = "Could not read the saved data for this report."
                }
            }
        }
    }

    private func store(_ r: InsulinResult, for key: Key) {
        cache[key] = r
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > 6 {
            cache[cacheOrder.removeFirst()] = nil
        }
    }

    nonisolated static func compute(selection: InsulinSelection, loader: ReportLoader, weights: [WeightEntry],
                                    timeZone: TimeZone, now: Date) throws -> InsulinResult {
        let calendar = ReportModel.calendar(timeZone)
        let interval: HalfOpenDateInterval
        switch selection {
        case .days(let n):
            interval = ReportWindow.wholeDays(n, now: now, calendar: calendar)
        case let .custom(first, last):
            interval = ReportWindow.days(from: first, through: last, now: now, calendar: calendar)
                ?? ReportWindow.wholeDays(1, now: now, calendar: calendar)
        }
        let inputs = try loader.insulin(interval)
        try Task.checkCancellation()
        let report = InsulinReport(inputs: inputs, interval: interval, calendar: calendar, weights: weights)
        try Task.checkCancellation()
        return InsulinResult(interval: interval, timeZone: timeZone, report: report, isSynthetic: loader.isSynthetic)
    }
}
