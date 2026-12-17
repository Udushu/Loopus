import Foundation

/// A place on the map. Both values are from 0 to 1, with y down.
public struct AtlasPoint: Sendable, Hashable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Days drawn so that the distance between two marks follows how different the days were (ADR 0014).
///
/// The layout is metric multidimensional scaling (SMACOF). It was chosen over t-SNE and UMAP because those can
/// pull days apart into groups that are not in the data. It has no random part: the same days give the same map.
/// A flat drawing of many differences is never exact, so lists of closest days use the differences themselves.
public struct AtlasMap: Sendable {
    public struct Segment: Sendable, Hashable {
        public let from: AtlasPoint
        public let to: AtlasPoint
    }

    /// A height line. `level` is the share of the highest density.
    public struct Contour: Sendable, Identifiable {
        public let level: Double
        public let segments: [Segment]
        public var id: Double { level }
    }

    public static let levels = [0.1, 0.25, 0.4, 0.55, 0.7, 0.85]
    static let iterations = 300
    static let gridCount = 64
    /// Empty edge around the days.
    static let margin = 0.1

    public let points: [AtlasPoint]
    public let contours: [Contour]
    /// Share of the differences that the flat map cannot show: 0 is exact (Kruskal's stress 1).
    public let stress: Double

    /// `orientation` only decides which way round the map is drawn: higher values go to the right.
    init(distances: [[Double]], orientation: [Double]) {
        var xy = Self.start(distances)
        for _ in 0..<Self.iterations { xy = Self.improved(xy, distances) }
        stress = Self.stress(xy, distances)
        let placed = Self.fitted(Self.turned(xy, orientation))
        points = placed
        contours = Self.contours(placed)
    }

    // MARK: Layout

    /// FastMap: each axis runs between the two items that are furthest apart.
    static func start(_ distances: [[Double]]) -> [AtlasPoint] {
        let n = distances.count
        var squared = distances.map { row in row.map { $0 * $0 } }
        var axes: [[Double]] = []
        for _ in 0..<2 {
            var a = 0, b = 0, longest = 0.0
            for i in 0..<n {
                for j in 0..<n where j > i && squared[i][j] > longest {
                    a = i
                    b = j
                    longest = squared[i][j]
                }
            }
            var values = [Double](repeating: 0, count: n)
            if longest > 0 {
                let line = longest.squareRoot()
                for k in 0..<n { values[k] = (squared[a][k] + longest - squared[b][k]) / (2 * line) }
                for i in 0..<n {
                    for j in 0..<n {
                        let step = values[i] - values[j]
                        squared[i][j] = max(0, squared[i][j] - step * step)
                    }
                }
            }
            axes.append(values)
        }
        return (0..<n).map { AtlasPoint(x: axes[0][$0], y: axes[1][$0]) }
    }

    private static func length(_ a: AtlasPoint, _ b: AtlasPoint) -> Double {
        let dx = a.x - b.x, dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// One SMACOF step. It never makes the stress larger.
    static func improved(_ xy: [AtlasPoint], _ distances: [[Double]]) -> [AtlasPoint] {
        let n = xy.count
        var result: [AtlasPoint] = []
        result.reserveCapacity(n)
        for i in 0..<n {
            var x = 0.0, y = 0.0
            for j in 0..<n where j != i {
                let now = length(xy[i], xy[j])
                guard now > 1e-12 else { continue }
                let pull = distances[i][j] / now
                x += pull * (xy[i].x - xy[j].x)
                y += pull * (xy[i].y - xy[j].y)
            }
            result.append(AtlasPoint(x: x / Double(n), y: y / Double(n)))
        }
        return result
    }

    static func stress(_ xy: [AtlasPoint], _ distances: [[Double]]) -> Double {
        var wrong = 0.0, total = 0.0
        for i in xy.indices {
            for j in xy.indices where j > i {
                let e = distances[i][j] - length(xy[i], xy[j])
                wrong += e * e
                total += distances[i][j] * distances[i][j]
            }
        }
        return total > 0 ? (wrong / total).squareRoot() : 0
    }

    private static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    /// The widest direction becomes horizontal, with higher `orientation` on the right and later days up.
    /// Directions on the map have no meaning of their own. The fixed rule only keeps the map from turning over
    /// when a day is added.
    static func turned(_ xy: [AtlasPoint], _ orientation: [Double]) -> [AtlasPoint] {
        let mx = mean(xy.map { $0.x }), my = mean(xy.map { $0.y })
        var xx = 0.0, yy = 0.0, cross = 0.0
        for p in xy {
            let x = p.x - mx, y = p.y - my
            xx += x * x
            yy += y * y
            cross += x * y
        }
        let angle = 0.5 * atan2(2 * cross, xx - yy)
        let c = cos(angle), s = sin(angle)
        let turned = xy.map { p -> AtlasPoint in
            let x = p.x - mx, y = p.y - my
            return AtlasPoint(x: c * x + s * y, y: c * y - s * x)
        }
        let middle = mean(orientation)
        var right = 0.0, down = 0.0
        for (i, p) in turned.enumerated() {
            right += p.x * (orientation[i] - middle)
            down += p.y * Double(i)
        }
        let signX = right < 0 ? -1.0 : 1.0, signY = down > 0 ? -1.0 : 1.0
        return turned.map { AtlasPoint(x: $0.x * signX, y: $0.y * signY) }
    }

    /// Scaled the same way in both directions, centred in the unit square.
    static func fitted(_ xy: [AtlasPoint]) -> [AtlasPoint] {
        let xs = xy.map { $0.x }, ys = xy.map { $0.y }
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return [] }
        let width = max(right - left, bottom - top)
        let scale = width > 0 ? (1 - 2 * margin) / width : 0
        let cx = (left + right) / 2, cy = (top + bottom) / 2
        return xy.map { AtlasPoint(x: 0.5 + ($0.x - cx) * scale, y: 0.5 + ($0.y - cy) * scale) }
    }

    // MARK: Height lines

    /// How many days lie near each grid point: a Gaussian around each day, as a share of the highest value.
    static func density(_ points: [AtlasPoint]) -> [[Double]] {
        let centre = AtlasPoint(x: mean(points.map { $0.x }), y: mean(points.map { $0.y }))
        let squares = points.map { p -> Double in
            let d = length(p, centre)
            return d * d
        }
        let spread = (mean(squares) / 2).squareRoot()
        // Silverman's rule for two dimensions, a little narrower so that two hills do not melt into one.
        let width = max(0.03, 0.7 * spread * pow(Double(max(1, points.count)), -1.0 / 6))
        var grid: [[Double]] = []
        var highest = 0.0
        for r in 0..<gridCount {
            var row: [Double] = []
            for c in 0..<gridCount {
                let place = AtlasPoint(x: Double(c) / Double(gridCount - 1), y: Double(r) / Double(gridCount - 1))
                var sum = 0.0
                for p in points {
                    let d = length(p, place) / width
                    sum += exp(-0.5 * d * d)
                }
                highest = max(highest, sum)
                row.append(sum)
            }
            grid.append(row)
        }
        guard highest > 0 else { return grid }
        return grid.map { row in row.map { $0 / highest } }
    }

    static func contours(_ points: [AtlasPoint]) -> [Contour] {
        let grid = density(points)
        return levels.map { Contour(level: $0, segments: segments(grid, level: $0)) }
    }

    private struct Corner {
        let x: Double
        let y: Double
        let value: Double
    }

    /// Marching squares. A saddle is cut into two separate lines.
    static func segments(_ grid: [[Double]], level: Double) -> [Segment] {
        guard let columns = grid.first?.count, grid.count > 1, columns > 1 else { return [] }
        let stepX = 1 / Double(columns - 1), stepY = 1 / Double(grid.count - 1)
        func corner(_ r: Int, _ c: Int) -> Corner { Corner(x: Double(c) * stepX, y: Double(r) * stepY, value: grid[r][c]) }
        var result: [Segment] = []
        for r in 0..<(grid.count - 1) {
            for c in 0..<(columns - 1) {
                let corners = [corner(r, c), corner(r, c + 1), corner(r + 1, c + 1), corner(r + 1, c)]
                var crossings: [AtlasPoint] = []
                for k in 0..<4 {
                    let a = corners[k], b = corners[(k + 1) % 4]
                    guard (a.value >= level) != (b.value >= level) else { continue }
                    let share = (level - a.value) / (b.value - a.value)
                    crossings.append(AtlasPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share))
                }
                for k in stride(from: 0, to: crossings.count - 1, by: 2) {
                    result.append(Segment(from: crossings[k], to: crossings[k + 1]))
                }
            }
        }
        return result
    }
}
