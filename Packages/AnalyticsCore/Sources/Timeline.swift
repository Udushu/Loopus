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
