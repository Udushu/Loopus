import Foundation

/// Where the current reading sits against "your range" (ADR 0003, ADR 0006). Display only:
/// it is not an alarm, never triggers sound, haptics or notifications, and is never a Loop target.
///
/// "Very low" and "very high" use the fixed standard limits (below 3.0 mmol/L / 54 mg/dL,
/// above 13.9 mmol/L / 250 mg/dL) and apply only when the reading is also outside your range.
///
/// Values are compared as they are shown: rounded to 0.1 mmol/L or 1 mg/dL. A reading shown
/// as "10.0" is never called "above 10.0".
public enum RangeStatus: Sendable, Hashable {
    case veryLow
    case low
    case inRange
    case high
    case veryHigh

    public static func classify(_ value: GlucoseValue, range: UserRange, unit: GlucoseUnit) -> RangeStatus {
        let v = shown(value, unit)
        let lower = shown(range.lower, unit)
        let upper = shown(range.upper, unit)
        if v < lower {
            return v < shown(GlucoseValue(mgdL: 54), unit) ? .veryLow : .low
        }
        if v > upper {
            return v > shown(GlucoseValue(mgdL: 250), unit) ? .veryHigh : .high
        }
        return .inRange
    }

    /// The words shown on Live, for example "Above your range (10.0)".
    public func title(range: UserRange, unit: GlucoseUnit) -> String {
        switch self {
        case .veryLow: "Very low (below \(GlucoseValue(mgdL: 54).formatted(in: unit)))"
        case .low: "Below your range (\(range.lower.formatted(in: unit)))"
        case .inRange: "In your range (\(range.label(in: unit)))"
        case .high: "Above your range (\(range.upper.formatted(in: unit)))"
        case .veryHigh: "Very high (above \(GlucoseValue(mgdL: 250).formatted(in: unit)))"
        }
    }

    /// Two words for small spaces such as the Home Screen widget (ADR 0019). The icon and colour say the
    /// same, never colour alone.
    public var shortTitle: String {
        switch self {
        case .veryLow: "Very low"
        case .low: "Below range"
        case .inRange: "In range"
        case .high: "Above range"
        case .veryHigh: "Very high"
        }
    }

    /// The words VoiceOver reads in the header, with the unit spelled out by the caller.
    public func spoken(range: UserRange, unit: GlucoseUnit) -> String {
        switch self {
        case .veryLow: "very low, below \(GlucoseValue(mgdL: 54).formatted(in: unit))"
        case .low: "below your range of \(range.lower.formatted(in: unit)) to \(range.upper.formatted(in: unit))"
        case .inRange: "in your range of \(range.lower.formatted(in: unit)) to \(range.upper.formatted(in: unit))"
        case .high: "above your range of \(range.lower.formatted(in: unit)) to \(range.upper.formatted(in: unit))"
        case .veryHigh: "very high, above \(GlucoseValue(mgdL: 250).formatted(in: unit))"
        }
    }

    public var isLow: Bool { self == .veryLow || self == .low }
    public var isHigh: Bool { self == .high || self == .veryHigh }
    /// Very low and very high are shown with a wash behind the words.
    public var isVery: Bool { self == .veryLow || self == .veryHigh }

    /// The value exactly as Live shows it, so the status always agrees with the numeral.
    private static func shown(_ value: GlucoseValue, _ unit: GlucoseUnit) -> Double {
        Double(value.formatted(in: unit)) ?? value.value(in: unit)
    }
}
