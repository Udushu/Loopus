import AnalyticsCore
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
    case basal(BasalTimeline.Step, scheduled: Double?)
    case scheduledBasal(BasalTimeline.Step)
    case suspended(BasalTimeline.Suspension)

    var isCarbs: Bool {
        if case .carbs = self { return true }
        return false
    }

    /// Time of a treatment marker; nil for basal selections, which the basal lane draws itself.
    var markerTime: Date? {
        switch self {
        case .bolus(let b): b.at
        case .carbs(let c): c.at
        case .basal, .scheduledBasal, .suspended: nil
        }
    }
}

enum LiveFormat {
    static func units(_ v: Double) -> String {
        v < 1 ? String(format: "%.2f", v) : String(format: "%.1f", v)
    }

    static func grams(_ v: Double) -> String { String(format: "%.0f", v) }

    static func rate(_ v: Double) -> String { String(format: "%.2f", v) }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    /// Without AM or PM, for a time that is always near, such as the end of a temp basal.
    static func shortTime(_ d: Date) -> String {
        d.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    }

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
    var hint = "The list is under Boluses and carbs, below the Loop values."
    @Environment(\.theme) private var theme

    private let carbRow: CGFloat = 9
    private let bolusRow: CGFloat = 25
    private let labelFont = Font.system(size: 11, weight: .semibold)

    var body: some View {
        Canvas { context, size in
            var lastEnd: [CGFloat] = [-.infinity, -.infinity]
            // What the upper row already holds: carb markers with their labels, and raised bolus labels.
            var upperRow: [ClosedRange<CGFloat>] = []
            // Marker positions per row. A label is drawn only where it clears the next marker. A bolus label
            // without that room goes above its marker when the upper row is free there. Otherwise the marker
            // has no label: tap it for the amount.
            let carbXs = carbs.map { plot.x($0.at, start: start, end: end) }.filter(plot.contains).sorted()
            let bolusXs = boluses.filter { $0.kind != .automatic }
                .map { plot.x($0.at, start: start, end: end) }.filter(plot.contains).sorted()
            func label(_ s: String, x: CGFloat, row: Int, y: CGFloat) {
                let text = context.resolve(Text(s).font(labelFont).foregroundStyle(theme.ink))
                let w = text.measure(in: size).width
                let x0 = x + 7
                let next = (row == 0 ? carbXs : bolusXs).first { $0 > x + 0.5 }
                guard x0 > lastEnd[row] + 4, x0 + w <= size.width, x0 + w + 8 < (next ?? .infinity) else {
                    if row == 1 { raisedLabel(text, width: w, x: x) }
                    return
                }
                // A ground backing keeps automatic-bolus ticks from running through the label.
                let h = text.measure(in: size).height
                context.fill(Path(CGRect(x: x0 - 2, y: y - h / 2, width: w + 4, height: h)), with: .color(theme.ground))
                context.draw(text, at: CGPoint(x: x0, y: y), anchor: .leading)
                lastEnd[row] = x0 + w
                if row == 0 { upperRow.append(x0...(x0 + w)) }
            }
            func raisedLabel(_ text: GraphicsContext.ResolvedText, width w: CGFloat, x: CGFloat) {
                let x0 = max(0, x - w / 2)
                let taken = (x0 - 4)...(x0 + w + 4)
                guard x0 + w <= size.width, !upperRow.contains(where: { $0.overlaps(taken) }) else { return }
                context.draw(text, at: CGPoint(x: x0, y: carbRow), anchor: .leading)
                upperRow.append(x0...(x0 + w))
            }
            upperRow = carbXs.map { ($0 - 5)...($0 + 5) }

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
            if let selection, let at = selection.markerTime {
                let x = plot.x(at, start: start, end: end)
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
        .accessibilityHint(hint)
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
        case .basal(let step, _): "Temp basal \(LiveFormat.rate(step.rate)) U/h · set by Loop"
        case .scheduledBasal(let step): "Scheduled basal \(LiveFormat.rate(step.rate)) U/h"
        case .suspended: "Pump suspended"
        }
    }

    private var detail: String {
        switch selection {
        case .bolus(let b):
            "\(LiveFormat.time(b.at)) · uploaded by Loop"
        case .carbs(let c):
            "\(LiveFormat.time(c.at))\(c.absorptionMinutes.map { " · absorption \(LiveFormat.duration(minutes: $0))" } ?? "") · uploaded by Loop"
        case .basal(let step, let scheduled):
            "\(LiveFormat.time(step.start))–\(LiveFormat.time(step.end))\(scheduled.map { " · scheduled \(LiveFormat.rate($0)) U/h" } ?? "")"
        case .scheduledBasal(let step):
            "\(LiveFormat.time(step.start))–\(LiveFormat.time(step.end)) · from the profile, no temp basal reported"
        case .suspended(let s):
            "From \(LiveFormat.time(s.start))\(s.end.map { " to \(LiveFormat.time($0))" } ?? ", not resumed yet") · \(s.end != nil && !s.endIsReported ? "end not reported" : "as reported by Loop")"
        }
    }
}

// MARK: - Basal panel (PR C)

/// Basal on the plot's time axis: temp basals set by Loop as a stepped area, the profile's
/// scheduled basal as a dashed step line, suspensions hatched. Own 0 / 1 / 2 U/h labels.
/// Rates are as set or scheduled, not delivered. Tap a step for its rate and time.
struct BasalLane: View {
    static let height: CGFloat = 50

    let temps: [BasalTimeline.Step]
    let scheduled: [BasalTimeline.Step]
    let suspensions: [BasalTimeline.Suspension]
    let start: Date
    let end: Date
    let now: Date
    let plot: PlotX
    @Binding var selection: ChartSelection?
    @Environment(\.theme) private var theme

    private let top: CGFloat = 14
    private let bottom: CGFloat = 48
    private var maxRate: Double {
        let highest = (temps.map(\.rate) + scheduled.map(\.rate)).max() ?? 0
        return max(2, highest.rounded(.up))
    }

    var body: some View {
        Canvas { context, size in
            let rMax = maxRate
            func y(_ rate: Double) -> CGFloat { bottom - CGFloat(min(rate, rMax) / rMax) * (bottom - top) }
            func x(_ d: Date) -> CGFloat { min(max(plot.x(d, start: start, end: end), plot.minX), plot.minX + plot.width) }

            // Own scale: baseline and labels on the trailing side, like the glucose axis.
            for r in [0.0, rMax / 2, rMax] {
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y(r)))
                line.addLine(to: CGPoint(x: plot.minX + plot.width, y: y(r)))
                context.stroke(line, with: .color(theme.hair), lineWidth: r == 0 ? 1 : 0.5)
                let label = context.resolve(Text(String(format: r == r.rounded() ? "%.0f" : "%.1f", r))
                    .font(.system(size: 10)).foregroundStyle(theme.ink2))
                context.draw(label, at: CGPoint(x: plot.minX + plot.width + 5, y: y(r)), anchor: .leading)
            }
            let title = context.resolve(Text("BASAL U/H · SET BY LOOP").font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.ink2))
            context.draw(title, at: CGPoint(x: plot.minX, y: 5), anchor: .leading)
            if !scheduled.isEmpty {
                let w = title.measure(in: size).width
                var dash = Path()
                dash.move(to: CGPoint(x: plot.minX + w + 10, y: 5))
                dash.addLine(to: CGPoint(x: plot.minX + w + 24, y: 5))
                context.stroke(dash, with: .color(theme.ink2), style: StrokeStyle(lineWidth: 1.2, dash: [2, 2.5]))
                let sched = context.resolve(Text("SCHEDULED").font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.ink2))
                context.draw(sched, at: CGPoint(x: plot.minX + w + 28, y: 5), anchor: .leading)
            }

            // Temp basals: area and top edge, one shape per contiguous run.
            for step in temps {
                let x0 = x(step.start), x1 = x(step.end)
                guard x1 > x0 else { continue }
                let rect = CGRect(x: x0, y: y(step.rate), width: x1 - x0, height: bottom - y(step.rate))
                context.fill(Path(rect), with: .color(theme.ink.opacity(0.13)))
                var edge = Path()
                edge.move(to: CGPoint(x: x0, y: y(step.rate)))
                edge.addLine(to: CGPoint(x: x1, y: y(step.rate)))
                context.stroke(edge, with: .color(theme.ink), lineWidth: 1.2)
            }
            // Scheduled basal: dashed step line.
            var sched = Path()
            for (i, step) in scheduled.enumerated() {
                let p0 = CGPoint(x: x(step.start), y: y(step.rate))
                if i == 0 || scheduled[i - 1].end != step.start { sched.move(to: p0) } else { sched.addLine(to: p0) }
                sched.addLine(to: CGPoint(x: x(step.end), y: y(step.rate)))
            }
            context.stroke(sched, with: .color(theme.ink2), style: StrokeStyle(lineWidth: 1.2, dash: [2, 2.5]))
            // Suspensions: hatched across the lane.
            for s in suspensions {
                let x0 = x(s.start), x1 = x(s.end ?? now)
                guard x1 > x0 else { continue }
                let rect = CGRect(x: x0, y: top, width: x1 - x0, height: bottom - top)
                context.drawLayer { layer in
                    layer.clip(to: Path(rect))
                    var hatch = Path()
                    var hx = x0 - (bottom - top)
                    while hx < x1 {
                        hatch.move(to: CGPoint(x: hx, y: bottom))
                        hatch.addLine(to: CGPoint(x: hx + (bottom - top), y: top))
                        hx += 5
                    }
                    layer.stroke(hatch, with: .color(theme.ink2.opacity(0.45)), lineWidth: 1)
                }
            }
            if case .basal(let step, _)? = selection {
                let x0 = x(step.start), x1 = x(step.end)
                let rect = CGRect(x: x0 - 1, y: y(step.rate) - 3, width: max(2, x1 - x0) + 2, height: bottom - y(step.rate) + 3)
                context.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .color(theme.accent), lineWidth: 1.5)
            }
        }
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .onTapGesture { location in select(at: location) }
        .accessibilityElement()
        .accessibilityLabel("Basal, units per hour")
        .accessibilityValue(summary)
        .accessibilityIdentifier("basalPanel")
    }

    private func select(at location: CGPoint) {
        guard plot.contains(location.x), plot.width > 0 else { selection = nil; return }
        let t = start.addingTimeInterval(Double((location.x - plot.minX) / plot.width) * end.timeIntervalSince(start))
        let scheduledRate = scheduled.first { $0.start <= t && t < $0.end }?.rate
        let picked: ChartSelection? = if let step = temps.first(where: { $0.start <= t && t < $0.end }) {
            .basal(step, scheduled: scheduledRate)
        } else if let s = suspensions.first(where: { $0.start <= t && t < ($0.end ?? now) }) {
            .suspended(s)
        } else if let step = scheduled.first(where: { $0.start <= t && t < $0.end }) {
            .scheduledBasal(step)
        } else {
            nil
        }
        selection = (picked == selection) ? nil : picked
    }

    private var summary: String {
        var parts: [String] = []
        if let last = temps.last {
            parts.append("latest temp basal set by Loop \(String(format: "%.2f", last.rate)) units per hour from \(LiveFormat.time(last.start))")
        } else {
            parts.append("no temp basal in this window")
        }
        if !scheduled.isEmpty {
            let rates = Set(scheduled.map(\.rate)).sorted().map { String(format: "%.2f", $0) }
            parts.append("scheduled \(rates.joined(separator: ", ")) units per hour")
        }
        if !suspensions.isEmpty { parts.append("\(suspensions.count) suspension\(suspensions.count == 1 ? "" : "s")") }
        return parts.joined(separator: ", ") + ". Rates are as set, not delivered."
    }
}
