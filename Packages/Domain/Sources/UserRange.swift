import Foundation

/// A user-set glucose range (ADR 0003): "your range" or "your tight range".
/// Limits are stored in mg/dL and are inclusive at both ends. These ranges are display and
/// descriptive settings only. They are not alarm thresholds, Loop targets or therapy settings,
/// and they never replace the fixed standard bands (`GlucoseBand`).
public struct UserRange: Sendable, Hashable, Codable {
    public let lower: GlucoseValue
    public let upper: GlucoseValue

    /// Lowest and highest limits a user range may have, in mg/dL.
    public static let allowedLimits: ClosedRange<Double> = 40...400

    /// Returns nil when `lower` is not below `upper`, or a limit is outside `allowedLimits`.
    public init?(lower: GlucoseValue, upper: GlucoseValue) {
        guard lower < upper,
              Self.allowedLimits.contains(lower.mgdL),
              Self.allowedLimits.contains(upper.mgdL) else { return nil }
        self.lower = lower
        self.upper = upper
    }

    private init(uncheckedLowerMgdL lower: Double, upperMgdL upper: Double) {
        self.lower = GlucoseValue(mgdL: lower)
        self.upper = GlucoseValue(mgdL: upper)
    }

    /// Default "your range": 70–180 mg/dL (3.9–10.0 mmol/L).
    public static let defaultInRange = UserRange(uncheckedLowerMgdL: 70, upperMgdL: 180)

    /// Default "your tight range": 70–140 mg/dL (3.9–7.8 mmol/L).
    public static let defaultTightRange = UserRange(uncheckedLowerMgdL: 70, upperMgdL: 140)

    /// True when the value is within the range, both limits included.
    public func contains(_ value: GlucoseValue) -> Bool {
        value >= lower && value <= upper
    }

    /// True when this range sits entirely inside `other`. Equal limits count as inside.
    public func isInside(_ other: UserRange) -> Bool {
        lower >= other.lower && upper <= other.upper
    }

    /// "3.9–10.0" or "70–180", without the unit symbol.
    public func label(in unit: GlucoseUnit) -> String {
        "\(lower.formatted(in: unit))–\(upper.formatted(in: unit))"
    }
}
