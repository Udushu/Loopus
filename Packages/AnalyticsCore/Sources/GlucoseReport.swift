import Foundation
import Domain

/// Time spent inside one user range ("your range" or "your tight range", ADR 0003).
public struct RangeTime: Sendable, Equatable {
    public let range: UserRange
    public let duration: TimeInterval
    /// Percentage of observed time, or nil when nothing was observed.
    public let percent: Double?
}

/// Why the GMI is not shown.
public enum GMIUnavailableReason: String, Sendable, Equatable {
    case noData
    case windowTooShort
    case lowCoverage

    public var description: String {
        switch self {
        case .noData: "No glucose readings."
        case .windowTooShort: "Needs a window of at least 14 days."
        case .lowCoverage: "Needs at least 70% coverage."
        }
    }
}

public enum GMIResult: Sendable, Equatable {
    /// GMI in percent. An estimate, not HbA1c.
    case available(Double)
    case unavailable(GMIUnavailableReason)

    public var value: Double? {
        if case .available(let v) = self { return v }
        return nil
    }
}

/// Duration-weighted glucose report over one window (spec §6.1, metric `glucose.report` v1).
///
/// Every percentage is of observed time; missing time is left out and reported on its own.
/// Values that cannot be calculated are nil, never zero. Descriptive only.
public struct GlucoseReport: Sendable, Equatable {
    public static let metricID = "glucose.report"
    public static let metricVersion = 1
    /// Proposed reporting rule, not a clinical cutoff: below this coverage, results are low confidence.
    public static let lowCoveragePercent = 70.0
    /// GMI needs at least 14 days. One hour is allowed off for a DST change inside the window.
    public static let gmiMinimumDuration: TimeInterval = 14 * 86_400 - 3600

    public let parts: [HalfOpenDateInterval]
    public let requestedDuration: TimeInterval
    public let observedDuration: TimeInterval
    public let readingCount: Int
    public let duplicateCount: Int
    public let bandDurations: [GlucoseBand: TimeInterval]
    public let inRange: RangeTime?
    public let tightRange: RangeTime?
    /// Duration-weighted mean, or nil when nothing was observed.
    public let mean: GlucoseValue?
    /// Duration-weighted standard deviation in mg/dL, or nil when nothing was observed.
    public let sdMgdL: Double?
    /// Coefficient of variation in percent, or nil.
    public let cvPercent: Double?
    public let gmi: GMIResult

    public init(timeline: GlucoseTimeline, inRange: UserRange? = nil, tightRange: UserRange? = nil) {
        parts = timeline.parts
        requestedDuration = timeline.requestedDuration
        readingCount = timeline.readingCount
        duplicateCount = timeline.duplicateCount
        let pieces = timeline.pieces
        let observed = timeline.observedDuration
        observedDuration = observed

        var bands: [GlucoseBand: TimeInterval] = [:]
        for band in GlucoseBand.allCases {
            bands[band] = pieces.reduce(0) { $0 + $1.time(in: band) }
        }
        bandDurations = bands

        func rangeTime(_ r: UserRange?) -> RangeTime? {
            guard let r else { return nil }
            let d = pieces.reduce(0) { $0 + $1.time(in: r) }
            return RangeTime(range: r, duration: d, percent: observed > 0 ? d / observed * 100 : nil)
        }
        self.inRange = rangeTime(inRange)
        self.tightRange = rangeTime(tightRange)

        if observed > 0 {
            let m1 = pieces.reduce(0) { $0 + $1.firstMoment } / observed
            let m2 = pieces.reduce(0) { $0 + $1.secondMoment } / observed
            let sd = (max(0, m2 - m1 * m1)).squareRoot()
            mean = GlucoseValue(mgdL: m1)
            sdMgdL = sd
            cvPercent = m1 > 0 ? 100 * sd / m1 : nil
        } else {
            mean = nil
            sdMgdL = nil
            cvPercent = nil
        }

        let coverage = requestedDuration > 0 ? observed / requestedDuration * 100 : nil
        if let m = mean {
            if requestedDuration < Self.gmiMinimumDuration {
                gmi = .unavailable(.windowTooShort)
            } else if (coverage ?? 0) < Self.lowCoveragePercent {
                gmi = .unavailable(.lowCoverage)
            } else {
                gmi = .available(Self.gmi(meanMgdL: m.mgdL))
            }
        } else {
            gmi = .unavailable(.noData)
        }
    }

    /// GMI (%) = 3.31 + 0.02392 × mean glucose in mg/dL. An estimate, not HbA1c.
    public static func gmi(meanMgdL: Double) -> Double {
        3.31 + 0.02392 * meanMgdL
    }

    /// The single interval when the report has one part.
    public var interval: HalfOpenDateInterval? { parts.count == 1 ? parts[0] : nil }

    public var missingDuration: TimeInterval { max(0, requestedDuration - observedDuration) }

    /// Observed time as a percentage of requested time, or nil when nothing was requested.
    public var coveragePercent: Double? {
        requestedDuration > 0 ? min(100, observedDuration / requestedDuration * 100) : nil
    }

    public var isLowConfidence: Bool {
        guard let c = coveragePercent else { return true }
        return c < Self.lowCoveragePercent
    }

    public var hasObservations: Bool { observedDuration > 0 }

    /// Percentage of observed time in a standard band, or nil when nothing was observed.
    /// The five bands add up to 100 before rounding.
    public func bandPercent(_ band: GlucoseBand) -> Double? {
        guard observedDuration > 0 else { return nil }
        return (bandDurations[band] ?? 0) / observedDuration * 100
    }
}

/// Two reports with the same settings, side by side (spec §6.1 "Date comparison").
/// Differences are current minus previous. No causal claim is made.
public struct GlucoseReportComparison: Sendable, Equatable {
    public let current: GlucoseReport
    public let previous: GlucoseReport

    public init(current: GlucoseReport, previous: GlucoseReport) {
        self.current = current
        self.previous = previous
    }

    /// Difference in percentage points, or nil when either side is unavailable.
    public func bandDifference(_ band: GlucoseBand) -> Double? {
        guard let a = current.bandPercent(band), let b = previous.bandPercent(band) else { return nil }
        return a - b
    }

    public var inRangeDifference: Double? {
        guard let a = current.inRange?.percent, let b = previous.inRange?.percent else { return nil }
        return a - b
    }

    public var tightRangeDifference: Double? {
        guard let a = current.tightRange?.percent, let b = previous.tightRange?.percent else { return nil }
        return a - b
    }

    /// Difference of means in mg/dL.
    public var meanDifferenceMgdL: Double? {
        guard let a = current.mean, let b = previous.mean else { return nil }
        return a.mgdL - b.mgdL
    }

    public var sdDifferenceMgdL: Double? {
        guard let a = current.sdMgdL, let b = previous.sdMgdL else { return nil }
        return a - b
    }

    /// Difference in CV, percentage points.
    public var cvDifference: Double? {
        guard let a = current.cvPercent, let b = previous.cvPercent else { return nil }
        return a - b
    }

    public var coverageDifference: Double? {
        guard let a = current.coveragePercent, let b = previous.coveragePercent else { return nil }
        return a - b
    }
}
