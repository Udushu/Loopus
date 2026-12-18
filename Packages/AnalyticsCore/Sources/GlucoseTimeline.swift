import Foundation
import Domain

/// One straight piece of the glucose timeline: two adjacent readings joined by linear interpolation
/// (spec §6.1). Values are mg/dL. The piece covers `[start, end)`.
public struct GlucosePiece: Sendable, Hashable {
    public let start: Date
    public let end: Date
    public let startMgdL: Double
    public let endMgdL: Double

    public init(start: Date, end: Date, startMgdL: Double, endMgdL: Double) {
        self.start = start
        self.end = end
        self.startMgdL = startMgdL
        self.endMgdL = endMgdL
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }

    /// The interpolated value at `date`, which must lie within the piece (both ends included).
    public func value(at date: Date) -> Double {
        let d = duration
        guard d > 0 else { return startMgdL }
        let f = date.timeIntervalSince(start) / d
        return startMgdL + (endMgdL - startMgdL) * f
    }

    /// The part of the piece inside `interval`, or nil when they do not overlap.
    /// Clipping only shortens a piece; it never extrapolates.
    public func clipped(to interval: HalfOpenDateInterval) -> GlucosePiece? {
        let s = max(start, interval.start)
        let e = min(end, interval.end)
        guard e > s else { return nil }
        if s == start && e == end { return self }
        return GlucosePiece(start: s, end: e, startMgdL: value(at: s), endMgdL: value(at: e))
    }

    /// Time spent with the value inside a range, solved exactly on the straight line.
    ///
    /// On a sloped piece, the value sits on a limit for an instant only, so open and closed limits
    /// give the same time. On a flat piece the limit rules decide: `lowerInclusive` and
    /// `upperInclusive` say whether a value equal to the limit is inside.
    public func time(lower: Double, upper: Double, lowerInclusive: Bool, upperInclusive: Bool) -> TimeInterval {
        let a = startMgdL, b = endMgdL, dt = duration
        guard dt > 0 else { return 0 }
        if a == b {
            let aboveLower = lowerInclusive ? a >= lower : a > lower
            let belowUpper = upperInclusive ? a <= upper : a < upper
            return aboveLower && belowUpper ? dt : 0
        }
        let lo = min(a, b), hi = max(a, b)
        let overlap = min(hi, upper) - max(lo, lower)
        guard overlap > 0 else { return 0 }
        return dt * overlap / (hi - lo)
    }

    /// Time in a standard band, with the exact boundary rules of `GlucoseBand.classify`.
    public func time(in band: GlucoseBand) -> TimeInterval {
        let r = band.limits
        return time(lower: r.lower, upper: r.upper, lowerInclusive: r.lowerInclusive, upperInclusive: r.upperInclusive)
    }

    /// Time inside a user range. Both limits are included (ADR 0003).
    public func time(in range: UserRange) -> TimeInterval {
        time(lower: range.lower.mgdL, upper: range.upper.mgdL, lowerInclusive: true, upperInclusive: true)
    }

    /// Integral of glucose over the piece: dt (a + b) / 2. Units mg/dL · s.
    public var firstMoment: Double { duration * (startMgdL + endMgdL) / 2 }

    /// Integral of glucose squared over the piece: dt (a² + ab + b²) / 3.
    public var secondMoment: Double {
        let a = startMgdL, b = endMgdL
        return duration * (a * a + a * b + b * b) / 3
    }
}

public extension GlucoseBand {
    /// Limits in mg/dL with their boundary rules (spec §6.1).
    var limits: (lower: Double, upper: Double, lowerInclusive: Bool, upperInclusive: Bool) {
        switch self {
        case .veryLow: (-.infinity, 54, false, false)
        case .low: (54, 70, true, false)
        case .inRange: (70, 180, true, true)
        case .high: (180, 250, false, true)
        case .veryHigh: (250, .infinity, false, false)
        }
    }
}

/// The common quality-filtered timeline of spec §6.1, used by every glucose metric.
///
/// - Readings are sorted by time. Readings with equal timestamps keep one, the one with the lowest
///   source ID, so the result does not depend on input order. The others are counted in `duplicateCount`.
/// - Adjacent readings at most `GapPolicy.maxBridgedGap` apart are joined by a straight line.
///   Longer gaps are unknown time, never zero and never bridged.
/// - Pieces are clipped to the requested parts. Nothing is extrapolated past the first or last reading.
///   A reading just outside a part still shapes the line inside it, so callers should pass readings
///   from one gap length before the start to one gap length after the end.
public struct GlucoseTimeline: Sendable {
    public static let policyVersion = GapPolicy.policyVersion

    /// The requested time, as sorted, non-overlapping parts. Usually one interval.
    public let parts: [HalfOpenDateInterval]
    /// Pieces clipped to `parts`, sorted by time.
    public let pieces: [GlucosePiece]
    /// Readings (after removing duplicates) whose time lies inside one of the parts.
    public let readingCount: Int
    /// Readings dropped because another reading had the same timestamp.
    public let duplicateCount: Int
    public let policy: GapPolicy

    private let allPieces: [GlucosePiece]
    /// Readings after removing duplicates, sorted by time.
    private let readings: [GlucoseSample]

    public init(samples: [GlucoseSample], interval: HalfOpenDateInterval, policy: GapPolicy = .default) {
        self.init(samples: samples, parts: [interval], policy: policy)
    }

    public init(samples: [GlucoseSample], parts: [HalfOpenDateInterval], policy: GapPolicy = .default) {
        let unique = Self.uniqueReadings(samples)
        let duplicates = samples.count - unique.count
        var pieces: [GlucosePiece] = []
        pieces.reserveCapacity(unique.count)
        for (a, b) in zip(unique, unique.dropFirst()) {
            let dt = b.measuredAt.timeIntervalSince(a.measuredAt)
            if dt > 0, dt <= policy.maxBridgedGap {
                pieces.append(GlucosePiece(start: a.measuredAt, end: b.measuredAt,
                                           startMgdL: a.glucose.mgdL, endMgdL: b.glucose.mgdL))
            }
        }
        self.init(allPieces: pieces, readings: unique, duplicateCount: duplicates,
                  parts: parts, policy: policy)
    }

    private init(allPieces: [GlucosePiece], readings: [GlucoseSample], duplicateCount: Int,
                 parts: [HalfOpenDateInterval], policy: GapPolicy) {
        let normalizedParts = Self.normalized(parts)
        self.allPieces = allPieces
        self.readings = readings
        self.duplicateCount = duplicateCount
        self.policy = policy
        self.parts = normalizedParts
        var clipped: [GlucosePiece] = []
        var partIndex = 0
        for piece in allPieces {
            // Parts and pieces are both sorted; skip the parts that end before this piece.
            while partIndex < normalizedParts.count, normalizedParts[partIndex].end <= piece.start { partIndex += 1 }
            var i = partIndex
            while i < normalizedParts.count, normalizedParts[i].start < piece.end {
                if let c = piece.clipped(to: normalizedParts[i]) { clipped.append(c) }
                i += 1
            }
        }
        pieces = clipped
        readingCount = readings.filter { r in normalizedParts.contains { $0.contains(r.measuredAt) } }.count
    }

    /// Readings by time, one per timestamp: the one with the lowest source ID.
    public static func uniqueReadings(_ samples: [GlucoseSample]) -> [GlucoseSample] {
        let sorted = samples.sorted { ($0.measuredAt, $0.id) < ($1.measuredAt, $1.id) }
        var unique: [GlucoseSample] = []
        unique.reserveCapacity(sorted.count)
        for s in sorted where unique.last?.measuredAt != s.measuredAt { unique.append(s) }
        return unique
    }

    /// The measured readings inside `interval` and inside the parts, sorted by time, one per timestamp.
    /// As measured, never interpolated. For the reading callout on charts (ADR 0016).
    public func readings(in interval: HalfOpenDateInterval) -> [GlucoseSample] {
        var result: [GlucoseSample] = []
        var i = SortedSearch.firstIndex(count: readings.count) { readings[$0].measuredAt >= interval.start }
        while i < readings.count, readings[i].measuredAt < interval.end {
            let t = readings[i].measuredAt
            if parts.contains(where: { $0.contains(t) }) { result.append(readings[i]) }
            i += 1
        }
        return result
    }

    /// The pieces inside `interval`, clipped to it. Faster than `restricted` for many short intervals.
    public func pieces(in interval: HalfOpenDateInterval) -> [GlucosePiece] {
        var result: [GlucosePiece] = []
        var i = SortedSearch.firstIndex(count: pieces.count) { pieces[$0].end > interval.start }
        while i < pieces.count, pieces[i].start < interval.end {
            if let clipped = pieces[i].clipped(to: interval) { result.append(clipped) }
            i += 1
        }
        return result
    }

    /// The same readings, limited to the overlap of the current parts with `newParts`.
    public func restricted(to newParts: [HalfOpenDateInterval]) -> GlucoseTimeline {
        var overlap: [HalfOpenDateInterval] = []
        for a in parts {
            for b in newParts {
                if let i = a.intersection(b) { overlap.append(i) }
            }
        }
        return GlucoseTimeline(allPieces: allPieces, readings: readings, duplicateCount: duplicateCount,
                               parts: overlap, policy: policy)
    }

    public var requestedDuration: TimeInterval { parts.reduce(0) { $0 + $1.duration } }
    public var observedDuration: TimeInterval { pieces.reduce(0) { $0 + $1.duration } }

    /// The interpolated value at `date`, or nil when `date` is in a gap or outside the parts.
    /// A reading time that ends one piece and starts the next gives the same value either way.
    public func value(at date: Date) -> Double? {
        guard parts.contains(where: { $0.contains(date) }) else { return nil }
        // Binary search for the last piece that starts at or before `date`.
        var lo = 0, hi = pieces.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if pieces[mid].start <= date { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return nil }
        let p = pieces[lo - 1]
        return date <= p.end ? p.value(at: date) : nil
    }

    /// Sorted, merged parts with zero-length parts removed.
    private static func normalized(_ parts: [HalfOpenDateInterval]) -> [HalfOpenDateInterval] {
        let sorted = parts.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
        var merged: [HalfOpenDateInterval] = []
        for p in sorted {
            if let last = merged.last, p.start <= last.end {
                merged[merged.count - 1] = HalfOpenDateInterval(start: last.start, end: max(last.end, p.end))!
            } else {
                merged.append(p)
            }
        }
        return merged
    }
}
