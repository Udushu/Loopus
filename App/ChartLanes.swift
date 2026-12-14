import Domain
import SwiftUI

// Lanes under the Live glucose plot (ADR 0006): treatment markers (PR B) and the basal panel (PR C).
// They share the plot's time axis. The glucose chart reports its plot frame through `PlotXKey`,
// and each lane maps a time to x with the same linear scale.

/// Horizontal position and width of the glucose plot, in the chart's coordinate space.
struct PlotX: Equatable {
    var minX: CGFloat
    var width: CGFloat

    func x(_ date: Date, start: Date, end: Date) -> CGFloat {
        let span = end.timeIntervalSince(start)
        guard span > 0 else { return minX }
        return minX + CGFloat(date.timeIntervalSince(start) / span) * width
    }

    func contains(_ x: CGFloat) -> Bool { x >= minX - 0.5 && x <= minX + width + 0.5 }
}

struct PlotXKey: PreferenceKey {
    static let defaultValue: PlotX? = nil
    static func reduce(value: inout PlotX?, nextValue: () -> PlotX?) {
        value = nextValue() ?? value
    }
}

/// What a tap on a lane selected. Shown in one detail line under the lanes.
enum ChartSelection: Equatable {
    case bolus(BolusRecord)
    case carbs(CarbRecord)

    var isCarbs: Bool {
        if case .carbs = self { return true }
        return false
    }

    var at: Date {
        switch self {
        case .bolus(let b): b.at
        case .carbs(let c): c.at
        }
    }
}

enum LiveFormat {
    static func units(_ v: Double) -> String {
        v < 1 ? String(format: "%.2f", v) : String(format: "%.1f", v)
    }

    static func grams(_ v: Double) -> String { String(format: "%.0f", v) }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    static func duration(minutes m: Double) -> String {
        let total = Int(m.rounded())
        let h = total / 60, mm = total % 60
        if h == 0 { return "\(mm) min" }
        return mm == 0 ? "\(h) h" : "\(h) h \(mm) min"
    }
}

// MARK: - Treatment markers

/// △ carbs, ▼ manual bolus, ▽ bolus of unknown type, short ticks for automatic boluses.
/// Tap a marker to see its details. Amounts are as uploaded by Loop, never "delivered".
struct TreatmentLane: View {
    static let height: CGFloat = 34

    let boluses: [BolusRecord]
    let carbs: [CarbRecord]
    let start: Date
    let end: Date
    let plot: PlotX
    @Binding var selection: ChartSelection?
    @Environment(\.theme) private var theme

    private let carbRow: CGFloat = 9
    private let bolusRow: CGFloat = 25
    private let labelFont = Font.system(size: 10, weight: .semibold)

    var body: some View {
        Canvas { context, size in
            var lastEnd: [CGFloat] = [-.infinity, -.infinity]
            func label(_ s: String, x: CGFloat, row: Int, y: CGFloat) {
                let text = context.resolve(Text(s).font(labelFont).foregroundStyle(theme.ink))
                let w = text.measure(in: size).width
                let x0 = x + 7
                guard x0 > lastEnd[row] + 4, x0 + w <= size.width else { return }
                context.draw(text, at: CGPoint(x: x0, y: y), anchor: .leading)
                lastEnd[row] = x0 + w
            }

            for c in carbs {
                let x = plot.x(c.at, start: start, end: end)
                guard plot.contains(x) else { continue }
                var p = Path()
                p.move(to: CGPoint(x: x, y: carbRow - 4.5))
                p.addLine(to: CGPoint(x: x + 4.5, y: carbRow + 3.5))
                p.addLine(to: CGPoint(x: x - 4.5, y: carbRow + 3.5))
                p.closeSubpath()
                context.fill(p, with: .color(theme.ground))
                context.stroke(p, with: .color(theme.ink), style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
                label("\(LiveFormat.grams(c.grams)) g", x: x, row: 0, y: carbRow)
            }
            for b in boluses where b.kind == .automatic {
                let x = plot.x(b.at, start: start, end: end)
                guard plot.contains(x) else { continue }
                var p = Path()
                p.move(to: CGPoint(x: x, y: bolusRow - 4))
                p.addLine(to: CGPoint(x: x, y: bolusRow + 3))
                context.stroke(p, with: .color(theme.ink2), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }
            for b in boluses where b.kind != .automatic {
                let x = plot.x(b.at, start: start, end: end)
                guard plot.contains(x) else { continue }
                var p = Path()
                p.move(to: CGPoint(x: x, y: bolusRow + 4.5))
                p.addLine(to: CGPoint(x: x + 4.5, y: bolusRow - 3.5))
                p.addLine(to: CGPoint(x: x - 4.5, y: bolusRow - 3.5))
                p.closeSubpath()
                if b.kind == .manual {
                    context.fill(p, with: .color(theme.ink))
                } else {
                    context.fill(p, with: .color(theme.ground))
                    context.stroke(p, with: .color(theme.ink), style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
                }
                label("\(LiveFormat.units(b.units)) U", x: x, row: 1, y: bolusRow)
            }
            if let selection {
                let x = plot.x(selection.at, start: start, end: end)
                let y = selection.isCarbs ? carbRow : bolusRow
                let ring = Path(ellipseIn: CGRect(x: x - 9, y: y - 9, width: 18, height: 18))
                context.stroke(ring, with: .color(theme.accent), lineWidth: 1.5)
            }
        }
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .onTapGesture { location in select(at: location) }
        .accessibilityElement()
        .accessibilityLabel("Boluses and carbs on the chart")
        .accessibilityValue(summary)
        .accessibilityHint("The list is under Boluses and carbs, below the Loop values.")
        .accessibilityIdentifier("treatmentLane")
    }

    private func select(at location: CGPoint) {
        var best: (ChartSelection, CGFloat)?
        let preferCarbs = location.y < (carbRow + bolusRow) / 2
        for c in carbs {
            let d = abs(plot.x(c.at, start: start, end: end) - location.x) + (preferCarbs ? 0 : 8)
            if d < (best?.1 ?? 22) { best = (.carbs(c), d) }
        }
        for b in boluses {
            let d = abs(plot.x(b.at, start: start, end: end) - location.x) + (preferCarbs ? 8 : 0)
            if d < (best?.1 ?? 22) { best = (.bolus(b), d) }
        }
        let picked = best?.0
        selection = (picked == selection) ? nil : picked
    }

    private var summary: String {
        let manual = boluses.filter { $0.kind != .automatic }
        let automatic = boluses.count - manual.count
        var parts = ["\(manual.count) bolus\(manual.count == 1 ? "" : "es") not marked automatic",
                     "\(automatic) automatic",
                     "\(carbs.count) carb entr\(carbs.count == 1 ? "y" : "ies")"]
        if let last = manual.last {
            parts.append("latest bolus \(LiveFormat.units(last.units)) units at \(LiveFormat.time(last.at))")
        }
        return parts.joined(separator: ", ") + ". Uploaded by Loop."
    }
}

/// One line under the lanes for the tapped marker. Tap it to close.
struct ChartSelectionDetail: View {
    let selection: ChartSelection
    let onClose: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: onClose) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.footnote.weight(.semibold)).foregroundStyle(theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(theme.ink2)
                }
                Spacer(minLength: 0)
                Image(systemName: "xmark").font(.footnote).foregroundStyle(theme.ink2)
            }
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Hairline() }
            .overlay(alignment: .bottom) { Hairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Closes the details.")
        .accessibilityIdentifier("chartSelectionDetail")
    }

    private var title: String {
        switch selection {
        case .bolus(let b): "Bolus \(LiveFormat.units(b.units)) U · \(b.kind.title.lowercased())"
        case .carbs(let c): "Carbs \(LiveFormat.grams(c.grams)) g"
        }
    }

    private var detail: String {
        switch selection {
        case .bolus(let b):
            "\(LiveFormat.time(b.at)) · uploaded by Loop"
        case .carbs(let c):
            "\(LiveFormat.time(c.at))\(c.absorptionMinutes.map { " · absorption \(LiveFormat.duration(minutes: $0))" } ?? "") · uploaded by Loop"
        }
    }
}
