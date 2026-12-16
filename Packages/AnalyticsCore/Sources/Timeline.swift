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

/// The lowest and highest measured readings of a set. Observed values only, never interpolated.
public struct GlucoseExtremes: Sendable, Hashable {
    public let lowest: GlucoseSample
    public let highest: GlucoseSample

    /// Nil without readings. When several readings share a value, the newest counts.
    public init?(_ samples: [GlucoseSample]) {
        guard var low = samples.first else { return nil }
        var high = low
        for s in samples.dropFirst() {
            let g = s.glucose.mgdL
            if g < low.glucose.mgdL || (g == low.glucose.mgdL && s.measuredAt > low.measuredAt) { low = s }
            if g > high.glucose.mgdL || (g == high.glucose.mgdL && s.measuredAt > high.measuredAt) { high = s }
        }
        lowest = low
        highest = high
    }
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
