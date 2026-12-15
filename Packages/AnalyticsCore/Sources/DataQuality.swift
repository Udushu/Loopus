import Domain
import Foundation

/// Readings worth a second look (`analysis.quality` v1, ADR 0009). A flag names a pattern in the data.
/// It is not a diagnosis, and no reading is changed or left out because of it.
public struct QualityFlag: Sendable, Hashable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable, Hashable {
        case gap, duplicate, conflict, future, unchanged, spike, dropAndRebound

        public var title: String {
            switch self {
            case .gap: "Gaps"
            case .duplicate: "Repeated readings"
            case .conflict: "Conflicting readings"
            case .future: "Times in the future"
            case .unchanged: "Unchanged for an hour or more"
            case .spike: "Single-reading jumps"
            case .dropAndRebound: "Fast drop and rebound"
            }
        }
    }

    public let kind: Kind
    public let start: Date
    public let end: Date
    /// The lowest and highest value in the flagged readings. Nil for a gap.
    public let lowestMgdL: Double?
    public let highestMgdL: Double?

    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var id: String { "\(kind.rawValue)-\(start.timeIntervalSince1970)" }
}

public struct DataQualityReport: Sendable {
    public static let metricID = "analysis.quality"
    public static let metricVersion = 1
    /// Readings closer together than this are uploads of one measurement.
    public static let sameReading: TimeInterval = 30
    public static let futureTolerance: TimeInterval = 5 * 60
    public static let unchangedDuration: TimeInterval = 60 * 60
    /// A sensor reports a fixed value beyond these limits, so a long run there is not flagged as unchanged.
    public static let sensorLimits: ClosedRange<Double> = 41...399
    public static let spikeMgdL = 30.0
    public static let fastMgdLPerMinute = 3.0
    public static let fastDuration: TimeInterval = 10 * 60
    public static let reboundWithin: TimeInterval = 60 * 60

    /// Oldest first.
    public let flags: [QualityFlag]
    /// Uploaded readings in the window, repeated ones included.
    public let readingCount: Int

    public func count(_ kind: QualityFlag.Kind) -> Int { flags.filter { $0.kind == kind }.count }
    public var gapTime: TimeInterval { flags.filter { $0.kind == .gap }.reduce(0) { $0 + $1.duration } }

    /// `interval` ends now. Readings after it are checked only for times in the future.
    public init(samples: [GlucoseSample], interval: HalfOpenDateInterval, policy: GapPolicy = .default) {
        var found: [QualityFlag] = []
        let sorted = samples.sorted { ($0.measuredAt, $0.id) < ($1.measuredAt, $1.id) }
        let futureLimit = interval.end.addingTimeInterval(Self.futureTolerance)
        for s in sorted where s.measuredAt > futureLimit { found.append(Self.flag(.future, [s])) }
        let inside = Array(sorted.slice(in: interval, by: { $0.measuredAt }))
        readingCount = inside.count

        // One reading per measurement. The others are repeated, or conflicting when a value differs.
        var r: [GlucoseSample] = []
        var i = 0
        while i < inside.count {
            var j = i + 1
            while j < inside.count, inside[j].measuredAt.timeIntervalSince(inside[i].measuredAt) < Self.sameReading { j += 1 }
            if j - i > 1 {
                let value = inside[i].glucose
                let same = inside[i..<j].allSatisfy { $0.glucose == value }
                found.append(Self.flag(same ? .duplicate : .conflict, Array(inside[i..<j])))
            }
            r.append(inside[i])
            i = j
        }

        // Gaps, also at the edges of the window. Without any reading there is nothing to check.
        if !r.isEmpty {
            let times: [Date] = [interval.start] + r.map(\.measuredAt) + [interval.end]
            for (a, b) in zip(times, times.dropFirst()) where b.timeIntervalSince(a) > policy.maxBridgedGap {
                found.append(QualityFlag(kind: .gap, start: a, end: b, lowestMgdL: nil, highestMgdL: nil))
            }
        }

        // Patterns, in runs without a gap.
        var run: [GlucoseSample] = []
        for s in r {
            if let last = run.last, s.measuredAt.timeIntervalSince(last.measuredAt) > policy.maxBridgedGap {
                found += Self.patterns(run)
                run = []
            }
            run.append(s)
        }
        found += Self.patterns(run)
        flags = found.sorted { ($0.start, $0.kind.rawValue) < ($1.start, $1.kind.rawValue) }
    }

    /// `readings` must not be empty.
    private static func flag(_ kind: QualityFlag.Kind, _ readings: [GlucoseSample]) -> QualityFlag {
        let values = readings.map { $0.glucose.mgdL }
        return QualityFlag(kind: kind, start: readings[0].measuredAt, end: readings[readings.count - 1].measuredAt,
                           lowestMgdL: values.min(), highestMgdL: values.max())
    }

    /// Unchanged values, jumps, and fast drops with a rebound, in readings without a gap.
    private static func patterns(_ r: [GlucoseSample]) -> [QualityFlag] {
        var found: [QualityFlag] = []
        func v(_ i: Int) -> Double { r[i].glucose.mgdL }
        func seconds(_ a: Int, _ b: Int) -> TimeInterval { r[b].measuredAt.timeIntervalSince(r[a].measuredAt) }

        var i = 0
        while i < r.count {
            var j = i
            while j + 1 < r.count, v(j + 1) == v(i) { j += 1 }
            if sensorLimits.contains(v(i)), seconds(i, j) >= unchangedDuration { found.append(flag(.unchanged, Array(r[i...j]))) }
            i = j + 1
        }

        if r.count >= 3 {
            for k in 1..<(r.count - 1) {
                let a = v(k) - v(k - 1), b = v(k) - v(k + 1)
                if abs(a) >= spikeMgdL, abs(b) >= spikeMgdL, (a > 0) == (b > 0) { found.append(flag(.spike, Array(r[(k - 1)...(k + 1)]))) }
            }
        }

        /// The first reading about 10 minutes after `a`, when the change up to it is fast in `direction`.
        func fast(_ a: Int, _ direction: Double) -> Int? {
            var b = a + 1
            while b < r.count, seconds(a, b) < fastDuration - 30 { b += 1 }
            guard b < r.count else { return nil }
            return (v(b) - v(a)) * direction >= fastMgdLPerMinute * seconds(a, b) / 60 ? b : nil
        }
        var a = 0
        while a < r.count {
            var next = a + 1
            if let low = fast(a, -1) {
                var k = low
                while k < r.count, seconds(a, k) < reboundWithin {
                    if let end = fast(k, 1), seconds(a, end) <= reboundWithin {
                        found.append(flag(.dropAndRebound, Array(r[a...end])))
                        next = end
                        break
                    }
                    k += 1
                }
            }
            a = next
        }
        return found
    }
}
