import Domain
import Foundation

/// What the Home Screen widget shows from Loop (ADR 0019): insulin on board with the age of Loop's cycle,
/// and the start of Loop's forecast. Display only, as Loop reported it. Nothing is recommended or delivered,
/// and it is never an alarm. Missing data is never zero.
public struct LoopGlance: Sendable, Equatable {
    /// How far ahead the forecast is drawn.
    public static let forecastSpan: TimeInterval = 3600

    /// Units, as reported. Nil when Loop reported none. Negative values are valid.
    public let iobUnits: Double?
    /// When Loop cycled. Nil without a report.
    public let cycleAt: Date?
    /// Whole minutes since the cycle, never negative. Nil without a report.
    public let ageMinutes: Int?
    /// The same display-only thresholds as the glucose. Stale means the values may be out of date.
    public let freshness: Freshness
    /// Loop's forecast up to `forecastSpan` after its start. Empty when stale, missing, or older than the
    /// newest glucose's stale time: an old forecast is not shown as current.
    public let forecast: [ForecastPoint]

    public var isStale: Bool { freshness == .stale }

    /// The last forecast point drawn. Nil without a forecast.
    public var forecastEnd: ForecastPoint? { forecast.last }

    public init(report: LoopReport?, now: Date, policy: FreshnessPolicy) {
        let report = report.flatMap { $0.cycleAt <= now.addingTimeInterval(5 * 60) ? $0 : nil }
        iobUnits = report?.iobUnits
        cycleAt = report?.cycleAt
        ageMinutes = report.map { max(0, Int(now.timeIntervalSince($0.cycleAt) / 60)) }
        freshness = policy.classify(sourceTimestamp: report?.cycleAt, now: now)

        guard freshness != .stale, let f = report?.forecast else {
            forecast = []
            return
        }
        let end = f.startAt.addingTimeInterval(Self.forecastSpan)
        forecast = f.valuesMgdL.enumerated().compactMap { i, mgdL in
            let at = f.startAt.addingTimeInterval(Double(i) * f.interval)
            return at <= end ? ForecastPoint(date: at, glucose: GlucoseValue(mgdL: mgdL)) : nil
        }
    }
}
