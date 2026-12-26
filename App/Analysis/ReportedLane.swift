import AnalyticsCore
import Domain
import SwiftUI

/// IOB or COB as reported by Loop, one step per cycle under the replay chart (ADR 0017, PR 4). It shares the
/// chart's time axis through `PlotX`. Each run is drawn as steps from one reported value to the next. Time with no
/// reported value is hatched: nothing is filled in, and no line crosses it. Values below zero (IOB) are drawn below
/// the zero line, on the lane's own scale.
struct ReportedLane: View {
    static let height: CGFloat = 46

    let title: String
    let unitLabel: String
    let runs: [[ReplayReportedPoint]]
    let start: Date
    let end: Date
    /// Nothing after this is drawn or hatched: the cycle, or the end of the revealed outcome.
    let shownUntil: Date
    let plot: PlotX
    let format: (Double) -> String
    let spoken: (Double) -> String
    @Environment(\.theme) private var theme

    private let top: CGFloat = 13
    private let bottom: CGFloat = 43

    private var values: [Double] { runs.flatMap { $0 }.map(\.value) }
    /// Zero is always on the scale. The top and bottom are whole numbers, at least 1 above zero.
    private var range: (low: Double, high: Double) {
        let high = max(1, (values.max() ?? 1).rounded(.up))
        let low = min(0, (values.min() ?? 0).rounded(.down))
        return (low, high)
    }

    /// Visible time not covered by a run.
    private var unknown: [(Date, Date)] {
        var spans: [(Date, Date)] = []
        var cursor = start
        for run in runs {
            guard let first = run.first?.at, let last = run.last?.at else { continue }
            if first > cursor { spans.append((cursor, min(first, shownUntil))) }
            cursor = max(cursor, last)
        }
        if cursor < shownUntil { spans.append((cursor, shownUntil)) }
        return spans.filter { $0.1 > $0.0 }
    }

    var body: some View {
        let r = range
        Canvas { context, size in
            func y(_ v: Double) -> CGFloat {
                let span = r.high - r.low
                return bottom - CGFloat((v - r.low) / span) * (bottom - top)
            }
            func x(_ d: Date) -> CGFloat { min(max(plot.x(d, start: start, end: end), plot.minX), plot.minX + plot.width) }

            // Zero line and the top and bottom of the scale, labelled on the trailing side like the glucose axis.
            for v in Set([r.low, 0, r.high]).sorted() {
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y(v)))
                line.addLine(to: CGPoint(x: plot.minX + plot.width, y: y(v)))
                context.stroke(line, with: .color(theme.hair), style: StrokeStyle(lineWidth: v == 0 ? 1 : 0.5, dash: v == 0 ? [] : [2, 2]))
                if v != 0 || r.low < 0 {
                    context.draw(Text(format(v)).font(.caption2).foregroundStyle(theme.ink2),
                                 at: CGPoint(x: plot.minX + plot.width + 3, y: y(v)), anchor: .leading)
                }
            }
            context.draw(Text("\(title), reported by Loop (\(unitLabel))").font(.caption2.weight(.semibold)).foregroundStyle(theme.ink2),
                         at: CGPoint(x: plot.minX, y: 0), anchor: .topLeading)

            // Unknown time: diagonal hatching, clipped to the span.
            for (a, b) in unknown {
                let rect = CGRect(x: x(a), y: top, width: max(0, x(b) - x(a)), height: bottom - top)
                guard rect.width > 0.5 else { continue }
                var hatch = Path()
                var hx = rect.minX - rect.height
                while hx < rect.maxX {
                    hatch.move(to: CGPoint(x: hx, y: rect.maxY))
                    hatch.addLine(to: CGPoint(x: hx + rect.height, y: rect.minY))
                    hx += 6
                }
                var clipped = context
                clipped.clip(to: Path(rect))
                clipped.stroke(hatch, with: .color(theme.hair), lineWidth: 0.75)
            }

            // Steps within each run, a dot at each reported value.
            for run in runs {
                var path = Path()
                for (i, p) in run.enumerated() {
                    let point = CGPoint(x: x(p.at), y: y(p.value))
                    if i == 0 { path.move(to: point) } else {
                        path.addLine(to: CGPoint(x: point.x, y: y(run[i - 1].value)))
                        path.addLine(to: point)
                    }
                }
                context.stroke(path, with: .color(theme.ink), lineWidth: 1.2)
                for p in run {
                    let c = CGPoint(x: x(p.at), y: y(p.value))
                    let dot = Path(ellipseIn: CGRect(x: c.x - 1.6, y: c.y - 1.6, width: 3.2, height: 3.2))
                    // A value timed by its upload is drawn hollow.
                    if p.atIsUploadTime { context.stroke(dot, with: .color(theme.ink), lineWidth: 0.8) } else { context.fill(dot, with: .color(theme.ink)) }
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityElement()
        .accessibilityLabel("\(title) reported by Loop")
        .accessibilityValue(summary)
    }

    private var summary: String {
        let points = runs.flatMap { $0 }
        guard let lo = points.min(by: { $0.value < $1.value }), let hi = points.max(by: { $0.value < $1.value }),
              let last = points.last else { return "No reported values in this view" }
        var parts = ["\(points.count) reported values", "from \(spoken(lo.value)) to \(spoken(hi.value))", "last \(spoken(last.value))"]
        let gaps = unknown.count
        if gaps > 0 { parts.append("\(gaps) \(gaps == 1 ? "stretch" : "stretches") with no value") }
        return parts.joined(separator: ", ")
    }
}
