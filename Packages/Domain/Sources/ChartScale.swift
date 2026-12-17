import Foundation

/// The vertical scale of the Live glucose chart (ADR 0006). Display only.
/// Fixed limits are limits for the usual view, not a filter: a value outside them stretches the scale,
/// so a reading is never cut off.
/// There are no custom limits on purpose: a badly chosen scale could make a low hard to see.
public enum ChartScale: String, CaseIterable, Sendable {
    case automatic
    case upTo16
    case upTo22

    public struct Limits: Sendable, Hashable {
        public let lower: GlucoseValue
        public let upper: GlucoseValue

        /// "2–16" or "36–288", without the unit symbol.
        public func label(in unit: GlucoseUnit) -> String {
            "\(Int(lower.value(in: unit).rounded()))–\(Int(upper.value(in: unit).rounded()))"
        }
    }

    /// Nil when the scale is automatic.
    public var limits: Limits? {
        switch self {
        case .automatic: nil
        case .upTo16: Limits(lower: GlucoseValue(mmolL: 2), upper: GlucoseValue(mmolL: 16))
        case .upTo22: Limits(lower: GlucoseValue(mmolL: 2), upper: GlucoseValue(mmolL: 22))
        }
    }

    /// The limits to draw, in mg/dL.
    /// - Parameters:
    ///   - readings: measured values in view.
    ///   - forecast: forecast values in view.
    ///   - rangeUpper: upper limit of the user's range; the automatic scale always includes it.
    ///   - labelRoom: share of the plot height (0 to 0.4) that a value label needs, or nil without labels.
    public func domain(readings: [GlucoseValue], forecast: [GlucoseValue], rangeUpper: GlucoseValue,
                       labelRoom: Double?) -> ClosedRange<Double> {
        let all = (readings + forecast).map(\.mgdL)
        let room = labelRoom.map { min(max($0, 0), 0.4) }
        if let limits {
            let top = max(limits.upper.mgdL, all.max() ?? limits.upper.mgdL)
            let bottom = min(limits.lower.mgdL, all.min() ?? limits.lower.mgdL)
            // A constant strip below the scale for the low value, so the scale does not move with the readings.
            return (bottom - (room.map { $0 / (1 - $0) } ?? 0) * (top - bottom))...top
        }
        var top = max(rangeUpper.mgdL, 250, all.max() ?? 0) * 1.06
        var bottom = min(40, all.min() ?? 40)
        if let room {
            let space = (top - bottom) * room
            if let low = readings.min() { bottom = min(bottom, low.mgdL - space) }
            if let high = readings.max() { top = max(top, high.mgdL + space) }
        }
        return bottom...top
    }

    /// Axis values in mg/dL that fit in `domain` without touching each other. Earlier candidates win.
    /// - Parameter minimumGap: smallest distance between two labels, as a share of the plot height.
    public func ticks(rangeLower: GlucoseValue, rangeUpper: GlucoseValue, tightUpper: GlucoseValue,
                      in domain: ClosedRange<Double>, minimumGap: Double) -> [Double] {
        let candidates = [rangeLower.mgdL, rangeUpper.mgdL, limits?.upper.mgdL, 250, tightUpper.mgdL, limits?.lower.mgdL]
        let gap = (domain.upperBound - domain.lowerBound) * minimumGap
        var result: [Double] = []
        for case let value? in candidates
        where domain.contains(value) && result.allSatisfy({ abs($0 - value) >= gap }) {
            result.append(value)
        }
        return result.sorted()
    }
}
