import Domain
import Foundation

/// Loop's forecasts against the readings that followed (`analysis.forecast` v1, ADR 0009).
///
/// What was measured includes carbs and insulin that came after the forecast, so the error is not a pure
/// measure of Loop's model. Only forecasts issued before their target time are used.
public struct ForecastEvaluation: Sendable {
    public static let metricID = "analysis.forecast"
    public static let metricVersion = 1
    public static let horizonsMinutes = [15, 30, 60, 120]
    /// Where the target time is in a gap, the nearest reading this close is used.
    public static let matchTolerance: TimeInterval = 150

    public typealias Pair = (forecast: Double, actual: Double)

    /// Errors as forecast minus actual, in mg/dL.
    public struct Errors: Sendable, Hashable {
        public let count: Int
        public let maeMgdL: Double
        public let rmseMgdL: Double
        public let biasMgdL: Double

        /// Nil without pairs.
        public init?(pairs: [Pair]) {
            guard !pairs.isEmpty else { return nil }
            let n = Double(pairs.count)
            var absolute = 0.0, squared = 0.0, signed = 0.0
            for p in pairs {
                let e = p.forecast - p.actual
                absolute += abs(e)
                squared += e * e
                signed += e
            }
            count = pairs.count
            maeMgdL = absolute / n
            rmseMgdL = (squared / n).squareRoot()
            biasMgdL = signed / n
        }
    }

    public struct Horizon: Sendable, Hashable, Identifiable {
        public let minutes: Int
        /// Forecasts that reach this far and whose target time has passed.
        public let eligible: Int
        public let all: Errors?
        /// Only forecasts after which no carbs and no manual bolus were logged before the target time.
        public let undisturbed: Errors?
        public var id: Int { minutes }
        /// Eligible forecasts with a reading to compare with, 0–100. Nil without any.
        public var coveragePercent: Double? { eligible > 0 ? Double(all?.count ?? 0) / Double(eligible) * 100 : nil }
        public var isLowCoverage: Bool { (coveragePercent ?? 0) < GlucoseReport.lowCoveragePercent }
    }

    /// Forecasts issued in the window, one per Loop cycle.
    public let forecastCount: Int
    public let repeatedUploads: Int
    public let firstIssuedAt: Date?
    public let horizons: [Horizon]

    /// Forecasts issued in `interval`, oldest first. Of several uploads of one Loop cycle the last by ID is kept.
    static func onePerCycle(_ forecasts: [LoopForecast], in interval: HalfOpenDateInterval) -> (forecasts: [LoopForecast], repeated: Int) {
        let inWindow = forecasts.filter { interval.contains($0.issuedAt) }
            .sorted { ($0.issuedAt, $0.id) < ($1.issuedAt, $1.id) }
        var unique: [LoopForecast] = []
        unique.reserveCapacity(inWindow.count)
        for f in inWindow {
            if unique.last?.issuedAt == f.issuedAt { unique[unique.count - 1] = f } else { unique.append(f) }
        }
        return (forecasts: unique, repeated: inWindow.count - unique.count)
    }

    /// `interval` ends now: later targets are left out.
    public init(forecasts: [LoopForecast], samples: [GlucoseSample], timeline: GlucoseTimeline, log: TreatmentLog,
                interval: HalfOpenDateInterval) {
        let (unique, repeated) = Self.onePerCycle(forecasts, in: interval)
        forecastCount = unique.count
        repeatedUploads = repeated
        firstIssuedAt = unique.first?.issuedAt

        let readings = GlucoseTimeline.uniqueReadings(samples)
        var disturbances: [Date] = log.carbs.map { $0.at }
        disturbances += log.boluses.filter { $0.kind != .automatic }.map { $0.at }
        disturbances += log.unquantifiedBoluses.map { $0.at }
        disturbances.sort()
        let disturbanceTimes = disturbances

        func actual(_ target: Date) -> Double? {
            if let v = timeline.value(at: target) { return v }
            let i = SortedSearch.firstIndex(count: readings.count) { readings[$0].measuredAt >= target }
            var best: (distance: TimeInterval, mgdL: Double)?
            for k in [i - 1, i] where readings.indices.contains(k) {
                let distance = abs(readings[k].measuredAt.timeIntervalSince(target))
                if distance <= Self.matchTolerance, distance < (best?.distance ?? .infinity) {
                    best = (distance: distance, mgdL: readings[k].glucose.mgdL)
                }
            }
            return best?.mgdL
        }
        func isDisturbed(_ from: Date, _ to: Date) -> Bool {
            let i = SortedSearch.firstIndex(count: disturbanceTimes.count) { disturbanceTimes[$0] > from }
            return i < disturbanceTimes.count && disturbanceTimes[i] <= to
        }

        var rows: [Horizon] = []
        for minutes in Self.horizonsMinutes {
            var eligible = 0
            var all: [Pair] = []
            var quiet: [Pair] = []
            for f in unique {
                let target = f.issuedAt.addingTimeInterval(Double(minutes) * 60)
                guard target < interval.end, let predicted = f.value(at: target) else { continue }
                eligible += 1
                guard let measured = actual(target) else { continue }
                all.append((forecast: predicted, actual: measured))
                if !isDisturbed(f.issuedAt, target) { quiet.append((forecast: predicted, actual: measured)) }
            }
            rows.append(Horizon(minutes: minutes, eligible: eligible, all: Errors(pairs: all), undisturbed: Errors(pairs: quiet)))
        }
        horizons = rows
    }
}
