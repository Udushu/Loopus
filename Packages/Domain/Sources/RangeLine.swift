import Foundation

/// Where a value sits against "your range". Both limits belong to the range. Display only (ADR 0020).
public enum RangeZone: Sendable, Hashable, CaseIterable {
    case below
    case within
    case above
}

extension RangeStatus {
    /// The zone without the "very" step.
    public var zone: RangeZone {
        isLow ? .below : isHigh ? .above : .within
    }
}

/// Splits a glucose line where it crosses the limits of a range, so that each part can have its own colour.
/// The added points lie on the straight line that the chart draws anyway. They are for drawing only and are
/// never readings (ADR 0020).
public enum RangeLine {
    public struct Point: Sendable, Hashable {
        /// Any linear time axis, for example minutes.
        public let x: Double
        public let mgdL: Double

        public init(x: Double, mgdL: Double) {
            self.x = x
            self.mgdL = mgdL
        }
    }

    /// A stretch of the line in one zone. Neighbouring runs share their end point, so the line has no hole.
    public struct Run: Sendable, Hashable, Identifiable {
        public let id: Int
        public let zone: RangeZone
        public let points: [Point]
    }

    /// The runs of one continuous line, in the order of `points`. Do not pass a line with a gap in it.
    public static func runs(_ points: [Point], range: UserRange) -> [Run] {
        guard let first = points.first else { return [] }
        let lower = range.lower.mgdL, upper = range.upper.mgdL
        func zone(_ mgdL: Double) -> RangeZone {
            mgdL < lower ? .below : mgdL > upper ? .above : .within
        }
        guard points.count > 1 else { return [Run(id: 0, zone: zone(first.mgdL), points: points)] }

        var result: [Run] = []
        var current = [first]
        var currentZone: RangeZone?
        func close() {
            if let z = currentZone { result.append(Run(id: result.count, zone: z, points: current)) }
        }
        for (a, b) in zip(points, points.dropFirst()) {
            // The limits strictly between the two values, in the order the line meets them.
            let crossed = [lower, upper].filter { ($0 > a.mgdL && $0 < b.mgdL) || ($0 < a.mgdL && $0 > b.mgdL) }
            let ordered: [Double] = a.mgdL < b.mgdL ? crossed : crossed.reversed()
            let stops = ordered.map { Point(x: a.x + (b.x - a.x) * ($0 - a.mgdL) / (b.mgdL - a.mgdL), mgdL: $0) } + [b]
            var from = a
            for to in stops {
                // No limit lies inside this piece, so its middle gives the zone of all of it.
                let z = zone((from.mgdL + to.mgdL) / 2)
                if let open = currentZone, open != z {
                    close()
                    current = [from]
                }
                currentZone = z
                current.append(to)
                from = to
            }
        }
        close()
        return result
    }
}
