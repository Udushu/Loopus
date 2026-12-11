import Foundation

/// Display unit for glucose. Storage is always mg/dL (see `GlucoseValue`).
public enum GlucoseUnit: String, CaseIterable, Sendable, Codable {
    case mmolL
    case mgdL

    public var symbol: String {
        switch self {
        case .mmolL: "mmol/L"
        case .mgdL: "mg/dL"
        }
    }
}

public enum GlucoseConversion {
    /// mg/dL per mmol/L, used consistently throughout the app (spec §5).
    public static let mgdLPerMmolL: Double = 18.018
}

/// A glucose concentration stored canonically in mg/dL.
/// Conversion to mmol/L happens only at the display boundary.
public struct GlucoseValue: Sendable, Hashable, Codable, Comparable {
    public let mgdL: Double

    public init(mgdL: Double) {
        self.mgdL = mgdL
    }

    public init(mmolL: Double) {
        self.mgdL = mmolL * GlucoseConversion.mgdLPerMmolL
    }

    public var mmolL: Double { mgdL / GlucoseConversion.mgdLPerMmolL }

    public func value(in unit: GlucoseUnit) -> Double {
        switch unit {
        case .mgdL: mgdL
        case .mmolL: mmolL
        }
    }

    /// mg/dL without decimals, mmol/L with one decimal. No unit symbol.
    public func formatted(in unit: GlucoseUnit) -> String {
        switch unit {
        case .mgdL: String(format: "%.0f", mgdL)
        case .mmolL: String(format: "%.1f", mmolL)
        }
    }

    public static func < (lhs: GlucoseValue, rhs: GlucoseValue) -> Bool {
        lhs.mgdL < rhs.mgdL
    }
}

/// Standard consensus reporting bands with exact boundary rules (spec §6.1):
/// <54 very low; 54 to <70 low; 70...180 in range; >180...250 high; >250 very high.
public enum GlucoseBand: Int, CaseIterable, Sendable, Codable, Comparable {
    case veryLow
    case low
    case inRange
    case high
    case veryHigh

    public static func classify(_ value: GlucoseValue) -> GlucoseBand {
        let g = value.mgdL
        if g < 54 { return .veryLow }
        if g < 70 { return .low }
        if g <= 180 { return .inRange }
        if g <= 250 { return .high }
        return .veryHigh
    }

    public var title: String {
        switch self {
        case .veryLow: "Very low"
        case .low: "Low"
        case .inRange: "In range"
        case .high: "High"
        case .veryHigh: "Very high"
        }
    }

    /// Conventional label of the band limits in the given unit.
    public func rangeLabel(in unit: GlucoseUnit) -> String {
        switch unit {
        case .mgdL:
            switch self {
            case .veryLow: "<54"
            case .low: "54–69"
            case .inRange: "70–180"
            case .high: "181–250"
            case .veryHigh: ">250"
            }
        case .mmolL:
            switch self {
            case .veryLow: "<3.0"
            case .low: "3.0–3.8"
            case .inRange: "3.9–10.0"
            case .high: "10.1–13.9"
            case .veryHigh: ">13.9"
            }
        }
    }

    public static func < (lhs: GlucoseBand, rhs: GlucoseBand) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// CGM trend as reported by the source. `unknown` when absent or unrecognised.
public enum GlucoseTrend: String, CaseIterable, Sendable, Codable {
    case doubleUp, singleUp, fortyFiveUp, flat, fortyFiveDown, singleDown, doubleDown, unknown

    public var arrow: String {
        switch self {
        case .doubleUp: "⇈"
        case .singleUp: "↑"
        case .fortyFiveUp: "↗"
        case .flat: "→"
        case .fortyFiveDown: "↘"
        case .singleDown: "↓"
        case .doubleDown: "⇊"
        case .unknown: "?"
        }
    }

    /// Text equivalent so the trend never relies on the arrow glyph alone.
    public var spokenDescription: String {
        switch self {
        case .doubleUp: "Rising quickly"
        case .singleUp: "Rising"
        case .fortyFiveUp: "Rising slowly"
        case .flat: "Steady"
        case .fortyFiveDown: "Falling slowly"
        case .singleDown: "Falling"
        case .doubleDown: "Falling quickly"
        case .unknown: "Trend unknown"
        }
    }

    /// Classifies a measured slope in mg/dL per minute using the common CGM convention.
    public static func fromSlope(mgdLPerMinute s: Double) -> GlucoseTrend {
        guard s.isFinite else { return .unknown }
        switch s {
        case 3...: return .doubleUp
        case 2..<3: return .singleUp
        case 1..<2: return .fortyFiveUp
        case -1..<1: return .flat
        case -2 ..< -1: return .fortyFiveDown
        case -3 ..< -2: return .singleDown
        default: return .doubleDown
        }
    }
}

/// One CGM measurement. `measuredAt` is a UTC instant.
public struct GlucoseSample: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let measuredAt: Date
    public let glucose: GlucoseValue
    public let trend: GlucoseTrend
    public let source: String

    public init(id: String, measuredAt: Date, glucose: GlucoseValue, trend: GlucoseTrend, source: String) {
        self.id = id
        self.measuredAt = measuredAt
        self.glucose = glucose
        self.trend = trend
        self.source = source
    }
}
