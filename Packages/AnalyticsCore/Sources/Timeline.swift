import Foundation
import Domain

/// Policy for connecting adjacent valid readings (spec §6.1 proposed initial policy).
public struct GapPolicy: Sendable, Equatable {
    public static let policyVersion = 1
    /// Adjacent readings further apart than this are not connected; the time between is unknown.
    public var maxBridgedGap: TimeInterval

    public static let `default` = GapPolicy(maxBridgedGap: 10 * 60)

    public init(maxBridgedGap: TimeInterval) {
        self.maxBridgedGap = maxBridgedGap
    }
}

/// A run of readings in which every adjacent pair is within the gap policy.
public struct ContinuousSegment: Sendable, Hashable, Identifiable {
    public let id: Int
    public let samples: [GlucoseSample]
}

public enum Timeline {
    /// Splits time-ordered samples into continuous segments. Charts draw one line per segment,
    /// so a gap is never bridged visually. Input is sorted by time; equal timestamps stay together.
    public static func continuousSegments(_ samples: [GlucoseSample], policy: GapPolicy = .default) -> [ContinuousSegment] {
        let sorted = samples.sorted { $0.measuredAt < $1.measuredAt }
        var segments: [ContinuousSegment] = []
        var current: [GlucoseSample] = []
        for s in sorted {
            if let last = current.last, s.measuredAt.timeIntervalSince(last.measuredAt) > policy.maxBridgedGap {
                segments.append(ContinuousSegment(id: segments.count, samples: current))
                current = []
            }
            current.append(s)
        }
        if !current.isEmpty {
            segments.append(ContinuousSegment(id: segments.count, samples: current))
        }
        return segments
    }
}

/// Sample-weighted band counts. Used only by the Phase 0 demo; the duration-weighted
/// metrics of spec §6.1 replace this in Phase 2. Missing data is never counted as zero:
/// fractions are nil when there are no samples.
public struct SampleBandSummary: Sendable, Equatable {
    public static let metricID = "demo.sampleBandSummary"
    public static let metricVersion = 1

    public let counts: [GlucoseBand: Int]
    public let total: Int

    public init(samples: [GlucoseSample]) {
        var c: [GlucoseBand: Int] = [:]
        for band in GlucoseBand.allCases { c[band] = 0 }
        for s in samples { c[GlucoseBand.classify(s.glucose), default: 0] += 1 }
        counts = c
        total = samples.count
    }

    /// Fraction 0...1 in the band, or nil when no samples exist.
    public func fraction(_ band: GlucoseBand) -> Double? {
        guard total > 0 else { return nil }
        return Double(counts[band] ?? 0) / Double(total)
    }
}

/// Coverage as a count of readings against the readings expected at a nominal interval.
public struct SampleCoverage: Sendable, Equatable {
    public let observed: Int
    public let expected: Int

    public init(observed: Int, window: TimeInterval, nominalInterval: TimeInterval = 5 * 60) {
        self.observed = observed
        self.expected = nominalInterval > 0 ? Int((window / nominalInterval).rounded(.down)) : 0
    }

    /// Percentage 0...100 capped at 100, or nil when nothing is expected.
    public var percent: Double? {
        guard expected > 0 else { return nil }
        return min(100, Double(observed) / Double(expected) * 100)
    }

    /// Expected readings that were not observed, never negative.
    public var missing: Int { max(0, expected - observed) }

    /// Proposed reporting rule (not a clinical cutoff): below 70% is low confidence.
    public var isLowConfidence: Bool {
        guard let percent else { return true }
        return percent < 70
    }
}
