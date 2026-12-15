import Domain
import Foundation

/// A stretch of glucose below 70 or above 180 mg/dL (`glucose.episodes` v1, ADR 0009).
///
/// It starts with at least 15 minutes in a row outside the limit and ends when glucose is back for at
/// least 15 minutes. A gap also ends it: what happened in a gap is unknown. A reporting rule, not an alarm.
public struct GlucoseEpisode: Sendable, Hashable {
    public static let metricID = "glucose.episodes"
    public static let metricVersion = 1
    public static let minimumDuration: TimeInterval = 15 * 60

    public enum Kind: Sendable, Hashable {
        case low, high

        public var limitMgdL: Double { self == .low ? 70 : 180 }
        func isOutside(_ v: Double) -> Bool { self == .low ? v < limitMgdL : v > limitMgdL }
        func moreExtreme(_ a: Double, _ b: Double) -> Double { self == .low ? min(a, b) : max(a, b) }
    }

    public let kind: Kind
    public let start: Date
    public let end: Date
    /// The lowest or highest value seen.
    public let extremeMgdL: Double
    public var duration: TimeInterval { end.timeIntervalSince(start) }

    private struct Span {
        let start: Date
        var end: Date
        let isOutside: Bool
        var extreme: Double
        /// False when a gap lies between this span and the one before.
        let joinsPrevious: Bool
        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    /// Episodes in sorted pieces, oldest first.
    public static func find(_ kind: Kind, in pieces: [GlucosePiece]) -> [GlucoseEpisode] {
        var spans: [Span] = []
        func add(_ start: Date, _ end: Date, _ outside: Bool, _ a: Double, _ b: Double) {
            guard end > start else { return }
            let extreme = kind.moreExtreme(a, b)
            let joins = spans.last?.end == start
            if joins, let last = spans.last, last.isOutside == outside {
                spans[spans.count - 1].end = end
                spans[spans.count - 1].extreme = kind.moreExtreme(last.extreme, extreme)
            } else {
                spans.append(Span(start: start, end: end, isOutside: outside, extreme: extreme, joinsPrevious: joins))
            }
        }
        let limit = kind.limitMgdL
        for p in pieces {
            let a = p.startMgdL, b = p.endMgdL
            let outA = kind.isOutside(a), outB = kind.isOutside(b)
            if outA == outB {
                add(p.start, p.end, outA, a, b)
            } else {
                let crossing = p.start.addingTimeInterval(p.duration * (limit - a) / (b - a))
                add(p.start, crossing, outA, a, limit)
                add(crossing, p.end, outB, limit, b)
            }
        }

        let minimum = minimumDuration - 0.5
        var result: [GlucoseEpisode] = []
        var current: (start: Date, end: Date, extreme: Double)?
        func close() {
            if let c = current { result.append(GlucoseEpisode(kind: kind, start: c.start, end: c.end, extremeMgdL: c.extreme)) }
            current = nil
        }
        for s in spans {
            if !s.joinsPrevious { close() }
            if s.isOutside {
                if let c = current {
                    current = (start: c.start, end: s.end, extreme: kind.moreExtreme(c.extreme, s.extreme))
                } else if s.duration >= minimum {
                    current = (start: s.start, end: s.end, extreme: s.extreme)
                }
            } else if s.duration >= minimum {
                close()
            }
        }
        close()
        return result
    }
}
