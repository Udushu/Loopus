import Domain
import Foundation

/// What a glance at the current glucose shows: the Home Screen widget (ADR 0019).
/// Display only, retrospective, never an alarm. Missing data is never zero: no reading gives `latest == nil`.
public struct GlucoseGlance: Sendable, Equatable {
    /// How far back the chart reaches.
    public static let chartWindow: TimeInterval = 3 * 3600
    /// Two readings further apart than this give no change per 5 minutes (as on Live).
    public static let maxSlopeGap: TimeInterval = 10 * 60

    /// The newest reading at or before `now`, or nil.
    public let latest: GlucoseSample?
    public let freshness: Freshness
    /// Hidden (nil) when the reading is stale or missing, in the same way as on Live.
    public let rangeStatus: RangeStatus?
    /// The trend reported with the reading. Nil when stale or missing.
    public let trend: GlucoseTrend?
    /// Change over 5 minutes in mg/dL from the last two readings, if they are close. Nil when stale.
    public let changePer5MinutesMgdL: Double?
    /// Whole minutes since the reading, never negative. Nil without a reading.
    public let ageMinutes: Int?
    /// Readings in `[now - chartWindow, now]`, oldest first, one per source ID.
    public let chart: [GlucoseSample]

    public var isStale: Bool { freshness == .stale }

    public init(samples: [GlucoseSample], now: Date, range: UserRange, unit: GlucoseUnit, policy: FreshnessPolicy) {
        var seen = Set<String>()
        let readings = samples
            .filter { $0.measuredAt <= now }
            .sorted { $0.measuredAt < $1.measuredAt }
            .filter { seen.insert($0.id).inserted }
        let from = now.addingTimeInterval(-Self.chartWindow)
        chart = readings.filter { $0.measuredAt >= from }

        let newest = readings.last
        latest = newest
        freshness = policy.classify(sourceTimestamp: newest?.measuredAt, now: now)
        ageMinutes = newest.map { max(0, Int(now.timeIntervalSince($0.measuredAt) / 60)) }

        guard let newest, freshness != .stale else {
            rangeStatus = nil
            trend = nil
            changePer5MinutesMgdL = nil
            return
        }
        rangeStatus = RangeStatus.classify(newest.glucose, range: range, unit: unit)
        trend = newest.trend
        if readings.count >= 2 {
            let previous = readings[readings.count - 2]
            let dt = newest.measuredAt.timeIntervalSince(previous.measuredAt)
            changePer5MinutesMgdL = dt > 0 && dt <= Self.maxSlopeGap
                ? (newest.glucose.mgdL - previous.glucose.mgdL) / (dt / 60) * 5
                : nil
        } else {
            changePer5MinutesMgdL = nil
        }
    }

    /// When the glance can change without new data: every minute for the age label, from `now` for `span`.
    /// The freshness thresholds always fall on a minute boundary of the reading, so they are included.
    public static func redrawDates(latest: Date?, now: Date, span: TimeInterval = 3600) -> [Date] {
        guard let latest, latest <= now else { return [now] }
        // Minutes after the reading, so "4 min ago" changes when the reading is 5 minutes old.
        let elapsed = now.timeIntervalSince(latest)
        let firstStep = (elapsed / 60).rounded(.down) + 1
        var dates = [now]
        var step = firstStep
        while true {
            let date = latest.addingTimeInterval(step * 60)
            if date.timeIntervalSince(now) > span { break }
            dates.append(date)
            step += 1
        }
        return dates
    }
}
