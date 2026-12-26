import AnalyticsCore
import Charts
import Domain
import SwiftUI
import WidgetKit

/// Draws a `GlanceEntry` (ADR 0019). Every value comes from `GlucoseGlance` and `LoopGlance` (AnalyticsCore);
/// the view only lays them out and draws the chart. Stale and missing states are in words and icons, never
/// colour alone. The colours follow the app's palette, Light/Dark/System setting and chart colours.
struct GlanceWidgetView: View {
    let entry: GlanceEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var theme: Theme { entry.style.theme }
    /// Clear and Tinted Home Screens draw the widget in one colour: bands become outlines.
    private var isPlain: Bool { renderingMode != .fullColor }

    var body: some View {
        appearance(content)
            .containerBackground(for: .widget) { theme.plate }
    }

    /// Only the app's Light or Dark setting overrides the mode; System leaves it to iOS.
    @ViewBuilder
    private func appearance(_ view: some View) -> some View {
        if let scheme = entry.style.appearance.colorScheme {
            view.environment(\.colorScheme, scheme)
        } else {
            view
        }
    }

    @ViewBuilder
    private var content: some View {
        switch entry.content {
        case .notConnected:
            MessageView(theme: theme, icon: "link", title: "Connect Nightscout in Loopus",
                        detail: family == .systemSmall ? nil : "Open Loopus › Settings to add your site.")
        case .glance(let data):
            if data.glance.latest == nil {
                MessageView(theme: theme, icon: "drop", title: "No recent reading",
                            detail: family == .systemSmall
                                ? "Nothing in the last 3 hours."
                                : "Nothing in the last 3 hours. Missing data is never shown as zero.")
            } else if family == .systemSmall {
                SmallGlance(data: data, now: entry.date, theme: theme, isPlain: isPlain, isDemo: entry.isDemo)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Spoken.text(data))
            } else {
                MediumGlance(data: data, now: entry.date, theme: theme, isPlain: isPlain, isDemo: entry.isDemo)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Spoken.text(data))
            }
        }
    }
}

// MARK: - Layouts

/// Reading on the left; 3 hours of glucose, the now line and 1 hour of Loop's forecast on the right.
private struct MediumGlance: View {
    let data: GlanceData
    let now: Date
    let theme: Theme
    let isPlain: Bool
    let isDemo: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                ReadingHeader(glance: data.glance, unit: data.unit, theme: theme, numeralSize: 46, ringSide: 38)
                Text(unitLine)
                    .font(.caption)
                    .foregroundStyle(theme.ink2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 3)
                Spacer(minLength: 4)
                StatusLines(glance: data.glance, theme: theme, isPlain: isPlain, compact: false)
                IOBLine(loop: data.loop, theme: theme)
                    .padding(.top, 2)
            }
            .frame(width: 128, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .topLeading)

            VStack(spacing: 3) {
                GlanceChart(data: data, theme: theme, now: now, past: GlucoseGlance.chartWindow,
                            future: LoopGlance.forecastSpan, detailed: true, isPlain: isPlain)
                TimeLabels(now: now, past: GlucoseGlance.chartWindow, future: LoopGlance.forecastSpan, theme: theme)
            }
            .overlay(alignment: .topTrailing) {
                if isDemo { DemoBadge(theme: theme) }
            }
        }
    }

    private var unitLine: String {
        guard let change = data.glance.changePer5MinutesMgdL else { return data.unit.symbol }
        let sign = change < 0 ? "−" : "+"
        return "\(data.unit.symbol) · \(sign)\(GlucoseValue(mgdL: abs(change)).formatted(in: data.unit)) / 5 min"
    }
}

/// Reading and ring, the last hour with 30 minutes of forecast, the range words and insulin on board.
private struct SmallGlance: View {
    let data: GlanceData
    let now: Date
    let theme: Theme
    let isPlain: Bool
    let isDemo: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReadingHeader(glance: data.glance, unit: data.unit, theme: theme, numeralSize: 42, ringSide: 36)
            Text(isDemo ? "\(data.unit.symbol) · Demo" : data.unit.symbol)
                .font(.caption)
                .foregroundStyle(theme.ink2)
                .padding(.top, 2)
            Spacer(minLength: 4)
            GlanceChart(data: data, theme: theme, now: now, past: 3600, future: 30 * 60, detailed: false, isPlain: isPlain)
                .frame(height: 34)
            Spacer(minLength: 4)
            StatusLines(glance: data.glance, theme: theme, isPlain: isPlain, compact: true)
            IOBLine(loop: data.loop, theme: theme)
                .padding(.top, 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Reading

/// The thin numeral and the freshness ring from Live. Stale: struck through and grey, the age in the ring.
private struct ReadingHeader: View {
    let glance: GlucoseGlance
    let unit: GlucoseUnit
    let theme: Theme
    let numeralSize: CGFloat
    let ringSide: CGFloat

    var body: some View {
        if let latest = glance.latest {
            HStack(alignment: .center, spacing: 4) {
                Text(latest.glucose.formatted(in: unit))
                    .font(.system(size: numeralSize, weight: .thin))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(glance.isStale ? theme.ink2 : theme.ink)
                    .strikethrough(glance.isStale, color: theme.ink2)
                Spacer(minLength: 2)
                WidgetRing(freshness: glance.freshness, trend: glance.trend, ageMinutes: glance.ageMinutes ?? 0,
                           theme: theme, side: ringSide)
            }
        }
    }
}

/// The open ring of Live: the gap is centred at about 10 o'clock, wider when the reading gets old, dashed
/// and with the age inside when it is stale.
private struct WidgetRing: View {
    let freshness: Freshness
    let trend: GlucoseTrend?
    let ageMinutes: Int
    let theme: Theme
    let side: CGFloat

    var body: some View {
        let style = ringStyle
        ZStack {
            Circle()
                .trim(from: 0, to: (360 - style.gap) / 360)
                .stroke(theme.accent, style: StrokeStyle(lineWidth: style.lineWidth, lineCap: style.dashed ? .butt : .round,
                                                         dash: style.dashed ? [3, 3.5] : []))
                .rotationEffect(.degrees(215 + style.gap / 2))
                .padding(style.lineWidth / 2 + 1)
            if freshness == .stale {
                Text("\(ageMinutes)m")
                    .font(.system(size: side * 0.28, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 4)
            } else if let trend {
                TrendGlyph(trend: trend, size: side * 0.38, theme: theme)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private var ringStyle: (gap: Double, lineWidth: CGFloat, dashed: Bool) {
        switch freshness {
        case .current, .noData: (48, 3, false)
        case .warning: (95, 3, false)
        case .stale: (150, 2, true)
        }
    }
}

/// The trend arrow of Live.
private struct TrendGlyph: View {
    let trend: GlucoseTrend
    let size: CGFloat
    let theme: Theme

    var body: some View {
        Group {
            switch trend {
            case .unknown:
                Image(systemName: "questionmark")
            case .doubleUp, .doubleDown:
                HStack(spacing: -size * 0.35) {
                    Image(systemName: "arrow.right")
                    Image(systemName: "arrow.right")
                }
                .rotationEffect(.degrees(angle))
            default:
                Image(systemName: "arrow.right").rotationEffect(.degrees(angle))
            }
        }
        .font(.system(size: size, weight: .medium))
        .foregroundStyle(theme.ink)
    }

    private var angle: Double {
        switch trend {
        case .doubleUp, .singleUp: -90
        case .fortyFiveUp: -45
        case .flat, .unknown: 0
        case .fortyFiveDown: 45
        case .singleDown, .doubleDown: 90
        }
    }
}

// MARK: - Words

/// "In range · 2 min ago", a flag when outside the range, or "Stale" with the time of the reading.
private struct StatusLines: View {
    let glance: GlucoseGlance
    let theme: Theme
    let isPlain: Bool
    /// The small widget: one line.
    let compact: Bool

    var body: some View {
        if let latest = glance.latest {
            if glance.isStale {
                let time = latest.measuredAt.formatted(date: .omitted, time: .shortened)
                if compact {
                    Label("Stale · \(time)", systemImage: "clock.badge.exclamationmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.ink)
                        .labelStyle(.titleOnly)
                        .lineLimit(1)
                } else {
                    Label("Stale", systemImage: "clock.badge.exclamationmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.ink)
                    Text("Measured \(time)")
                        .font(.caption)
                        .foregroundStyle(theme.ink2)
                        .lineLimit(1)
                }
            } else if let status = glance.rangeStatus, status != .inRange {
                if compact {
                    HStack(spacing: 4) {
                        RangeFlag(status: status, theme: theme, isPlain: isPlain)
                        age(short: true)
                    }
                } else {
                    RangeFlag(status: status, theme: theme, isPlain: isPlain)
                        .padding(.bottom, 2)
                    age(short: false)
                }
            } else {
                HStack(spacing: 4) {
                    Text("In range ·")
                        .foregroundStyle(theme.ink2)
                    age(short: false)
                }
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        }
    }

    /// Grey; getting old (between the two thresholds): a clock and the accent colour, as before.
    @ViewBuilder
    private func age(short: Bool) -> some View {
        let text = ageText(short: short)
        if glance.freshness == .warning {
            Label(text, systemImage: "clock")
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.accent)
                .labelStyle(TightLabel())
        } else {
            Text(text)
                .font(.caption)
                .foregroundStyle(theme.ink2)
        }
    }

    private func ageText(short: Bool) -> String {
        guard let m = glance.ageMinutes else { return "" }
        if short { return m == 0 ? "<1m" : "\(m)m" }
        return m == 0 ? "<1 min ago" : "\(m) min ago"
    }
}

/// "Above range" with the same icon and colours as Live. An outline on Clear and Tinted Home Screens.
private struct RangeFlag: View {
    let status: RangeStatus
    let theme: Theme
    let isPlain: Bool

    var body: some View {
        let colour = status.isHigh ? theme.high : theme.low
        HStack(spacing: 3) {
            Image(systemName: status.isHigh ? "arrow.up.to.line" : "arrow.down.to.line")
            Text(status.shortTitle)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(colour)
        .lineLimit(1)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background {
            let shape = RoundedRectangle(cornerRadius: 4)
            if isPlain {
                shape.stroke(colour, lineWidth: 1)
            } else {
                shape.fill(status.isHigh ? theme.highWash : theme.lowWash)
            }
        }
    }
}

/// Insulin on board as Loop reported it, with the age of Loop's cycle. On every widget (owner, 2026-12-26).
/// When Loop has not cycled within the stale time: a warning icon, because the value may be out of date.
private struct IOBLine: View {
    let loop: LoopGlance
    let theme: Theme

    var body: some View {
        Group {
            if loop.freshness == .noData {
                Text("IOB not reported")
                    .foregroundStyle(theme.ink2)
            } else if loop.isStale {
                HStack(spacing: 3) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.high)
                    Text("IOB \(value) · Loop \(age)")
                        .foregroundStyle(theme.ink)
                }
                .font(.caption.weight(.semibold))
            } else {
                HStack(spacing: 3) {
                    Text("IOB").foregroundStyle(theme.ink2)
                    Text(value)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.ink)
                    Text("· Loop \(age)").foregroundStyle(theme.ink2)
                }
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// Two decimals, as on Live. Negative values are valid and keep their sign.
    private var value: String {
        guard let units = loop.iobUnits else { return "not reported" }
        return IOBText.units(units)
    }

    private var age: String {
        "\(loop.ageMinutes ?? 0)m"
    }
}

private enum IOBText {
    static func units(_ v: Double) -> String {
        let text = String(format: "%.2f", abs(v))
        return (v < 0 && text != "0.00" ? "−" : "") + text + " U"
    }
}

// MARK: - Chart

/// Glucose over the range band, with hairline edges and the tight range. The line takes the colour of the
/// zone it is in (ADR 0020), or one colour in monochrome. A gap of more than 10 minutes is hatched, never
/// filled in. Loop's forecast is dashed after the now line, in the colour of the zone where it ends.
private struct GlanceChart: View {
    let data: GlanceData
    let theme: Theme
    let now: Date
    let past: TimeInterval
    let future: TimeInterval
    /// Medium: the range values and the forecast's end value.
    let detailed: Bool
    let isPlain: Bool

    private struct LinePoint: Identifiable {
        let id: String
        let series: String
        let date: Date
        let value: Double
        let colour: Color
    }

    private var start: Date { now.addingTimeInterval(-past) }
    private var end: Date { now.addingTimeInterval(future) }
    private var unit: GlucoseUnit { data.unit }
    private var stale: Bool { data.glance.isStale }
    private var readings: [GlucoseSample] { data.glance.chart.filter { $0.measuredAt >= start } }

    private var observed: [LinePoint] {
        var segments: [[GlucoseSample]] = []
        for s in readings {
            if let last = segments.last?.last, s.measuredAt.timeIntervalSince(last.measuredAt) <= GlucoseGlance.maxSlopeGap {
                segments[segments.count - 1].append(s)
            } else {
                segments.append([s])
            }
        }
        var points: [LinePoint] = []
        for (si, segment) in segments.enumerated() {
            let line = segment.map { RangeLine.Point(x: $0.measuredAt.timeIntervalSince1970, mgdL: $0.glucose.mgdL) }
            for run in RangeLine.runs(line, range: data.range) {
                let colour = stale ? theme.ink2 : theme.line(run.zone)
                for (k, p) in run.points.enumerated() {
                    points.append(LinePoint(id: "o\(si)-\(run.id)-\(k)", series: "o\(si)-\(run.id)",
                                            date: Date(timeIntervalSince1970: p.x),
                                            value: GlucoseValue(mgdL: p.mgdL).value(in: unit), colour: colour))
                }
            }
        }
        return points
    }

    /// Hidden when the reading is stale: an old forecast is not shown next to "now".
    private var forecast: [ForecastPoint] {
        guard !stale else { return [] }
        return data.loop.forecast.filter { $0.date >= start && $0.date <= end }
    }

    private var forecastColour: Color {
        guard let last = forecast.last else { return theme.ink }
        return theme.line(RangeStatus.classify(last.glucose, range: data.range, unit: unit).zone)
    }

    /// Spans without readings, hatched: more than 10 minutes between readings, and since the last one.
    private var gaps: [(from: Date, to: Date)] {
        guard let first = readings.first, let last = readings.last else { return [(start, now)] }
        var result: [(Date, Date)] = []
        if first.measuredAt.timeIntervalSince(start) > GlucoseGlance.maxSlopeGap { result.append((start, first.measuredAt)) }
        for (a, b) in zip(readings, readings.dropFirst()) where b.measuredAt.timeIntervalSince(a.measuredAt) > GlucoseGlance.maxSlopeGap {
            result.append((a.measuredAt, b.measuredAt))
        }
        if now.timeIntervalSince(last.measuredAt) > GlucoseGlance.maxSlopeGap { result.append((last.measuredAt, now)) }
        return result
    }

    private var lower: Double { data.range.lower.value(in: unit) }
    private var upper: Double { data.range.upper.value(in: unit) }

    private var tight: (lower: Double, upper: Double)? {
        let lo = max(data.tightRange.lower.value(in: unit), lower)
        let hi = min(data.tightRange.upper.value(in: unit), upper)
        return lo < hi ? (lo, hi) : nil
    }

    private var yDomain: ClosedRange<Double> {
        let values = readings.map { $0.glucose.value(in: unit) } + forecast.map { $0.glucose.value(in: unit) }
        let span = upper - lower
        let lo = min(values.min() ?? lower, lower - span * 0.25)
        let hi = max(values.max() ?? upper, upper + span * 0.3)
        let pad = (hi - lo) * 0.04
        return (lo - pad)...(hi + pad)
    }

    var body: some View {
        let edge = theme.accentSoft
        let edgeStyle = StrokeStyle(lineWidth: 1, dash: isPlain ? [2, 3] : [])
        let points = observed
        let fc = forecast
        Chart {
            if !isPlain {
                RectangleMark(xStart: .value("From", start), xEnd: .value("To", end),
                              yStart: .value("Lower", lower), yEnd: .value("Upper", upper))
                    .foregroundStyle(theme.range)
                if let tight {
                    RectangleMark(xStart: .value("From", start), xEnd: .value("To", end),
                                  yStart: .value("Tight lower", tight.lower), yEnd: .value("Tight upper", tight.upper))
                        .foregroundStyle(theme.tight)
                }
            }
            RuleMark(y: .value("Upper", upper))
                .foregroundStyle(edge)
                .lineStyle(edgeStyle)
            RuleMark(y: .value("Lower", lower))
                .foregroundStyle(edge)
                .lineStyle(edgeStyle)
            RuleMark(x: .value("Now", now))
                .foregroundStyle(theme.ink2)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [1, 2.5]))
            ForEach(points) { p in
                LineMark(x: .value("Time", p.date), y: .value("Glucose", p.value), series: .value("Part", p.series))
                    .foregroundStyle(p.colour)
                    .lineStyle(StrokeStyle(lineWidth: detailed ? 2 : 1.6, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
            }
            if !stale, let last = points.last {
                PointMark(x: .value("Time", last.date), y: .value("Glucose", last.value))
                    .foregroundStyle(last.colour)
                    .symbolSize(detailed ? 30 : 18)
            }
            ForEach(fc) { p in
                LineMark(x: .value("Time", p.date), y: .value("Glucose", p.glucose.value(in: unit)),
                         series: .value("Part", "forecast"))
                    .foregroundStyle(forecastColour)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3, 3]))
                    .interpolationMethod(.linear)
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: yDomain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let anchor = proxy.plotFrame {
                    let plot = geo[anchor]
                    ZStack(alignment: .topLeading) {
                        Canvas { context, _ in
                            hatch(context, proxy: proxy, plot: plot)
                        }
                        if detailed {
                            edgeLabels(proxy: proxy, plot: plot)
                            forecastLabel(fc, proxy: proxy, plot: plot)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                }
            }
        }
    }

    private func hatch(_ context: GraphicsContext, proxy: ChartProxy, plot: CGRect) {
        for gap in gaps {
            guard let x0 = proxy.position(forX: max(gap.from, start)),
                  let x1 = proxy.position(forX: min(gap.to, now)) else { continue }
            let rect = CGRect(x: plot.minX + x0 + 1, y: plot.minY, width: x1 - x0 - 2, height: plot.height)
            guard rect.width > 1 else { continue }
            context.drawLayer { layer in
                layer.clip(to: Path(rect))
                var path = Path()
                var x = rect.minX - rect.height
                while x < rect.maxX {
                    path.move(to: CGPoint(x: x, y: rect.maxY))
                    path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                    x += 4
                }
                layer.stroke(path, with: .color(theme.ink2.opacity(0.5)), lineWidth: 0.8)
            }
        }
    }

    @ViewBuilder
    private func edgeLabels(proxy: ChartProxy, plot: CGRect) -> some View {
        if let yU = proxy.position(forY: upper) {
            ChartLabel(text: data.range.upper.formatted(in: unit), colour: theme.ink2, weight: .medium)
                .offset(x: plot.minX + 2, y: plot.minY + yU - 13)
        }
        if let yL = proxy.position(forY: lower) {
            ChartLabel(text: data.range.lower.formatted(in: unit), colour: theme.ink2, weight: .medium)
                .offset(x: plot.minX + 2, y: plot.minY + yL + 1)
        }
    }

    /// The forecast's end value, above its end, or below it when the line comes down to it or the end is near the top.
    @ViewBuilder
    private func forecastLabel(_ fc: [ForecastPoint], proxy: ChartProxy, plot: CGRect) -> some View {
        if let last = fc.last,
           let x = proxy.position(forX: last.date),
           let y = proxy.position(forY: last.glucose.value(in: unit)) {
            let highest = fc.map(\.glucose.mgdL).max() ?? last.glucose.mgdL
            let below = highest > last.glucose.mgdL + 4 || y < 14
            ChartLabel(text: last.glucose.formatted(in: unit), colour: forecastColour, weight: .semibold)
                .frame(width: 40, alignment: .trailing)
                .offset(x: plot.minX + x - 40, y: plot.minY + (below ? y + 3 : y - 15))
        }
    }
}

private struct ChartLabel: View {
    let text: String
    let colour: Color
    let weight: Font.Weight

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: weight))
            .monospacedDigit()
            .foregroundStyle(colour)
            .fixedSize()
    }
}

/// Clock hours of the past, "now" under the now line and "+1 h" at the end. The chart has no axes, so its plot
/// spans its whole width and these labels share its time scale.
private struct TimeLabels: View {
    let now: Date
    let past: TimeInterval
    let future: TimeInterval
    let theme: Theme

    var body: some View {
        GeometryReader { geo in
            let start = now.addingTimeInterval(-past)
            let w = geo.size.width
            let x = { (d: Date) -> CGFloat in w * d.timeIntervalSince(start) / (past + future) }
            ZStack(alignment: .topLeading) {
                ForEach(hours(from: start), id: \.self) { h in
                    label(h.formatted(.dateTime.hour()), colour: theme.ink2, weight: .medium)
                        .frame(width: 40)
                        .offset(x: x(h) - 20)
                }
                label("now", colour: theme.ink, weight: .semibold)
                    .frame(width: 40)
                    .offset(x: x(now) - 20)
                label("+1 h", colour: theme.ink2, weight: .medium)
                    .frame(width: 40, alignment: .trailing)
                    .offset(x: w - 40)
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }

    /// Whole hours after the start, clear of the left edge and of "now".
    private func hours(from start: Date) -> [Date] {
        let calendar = Calendar.current
        guard var h = calendar.nextDate(after: start, matching: DateComponents(minute: 0, second: 0),
                                        matchingPolicy: .nextTime) else { return [] }
        var result: [Date] = []
        while h < now.addingTimeInterval(-40 * 60) {
            if h.timeIntervalSince(start) > 12 * 60 { result.append(h) }
            h = h.addingTimeInterval(3600)
        }
        return result
    }

    private func label(_ text: String, colour: Color, weight: Font.Weight) -> some View {
        Text(text)
            .font(.system(size: 10, weight: weight))
            .foregroundStyle(colour)
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - Small parts

private struct DemoBadge: View {
    let theme: Theme

    var body: some View {
        Text("Demo")
            .font(.caption2.weight(.medium))
            .foregroundStyle(theme.ink2)
    }
}

/// A clock icon close to its text.
private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}

/// No site, or no reading: words, never a zero.
private struct MessageView: View {
    let theme: Theme
    let icon: String
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(theme.accent)
            Spacer(minLength: 0)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.ink)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(theme.ink2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// What VoiceOver reads for the whole widget.
private enum Spoken {
    static func text(_ data: GlanceData) -> String {
        let glance = data.glance, unit = data.unit
        guard let latest = glance.latest else { return "No recent reading" }
        var parts = ["Glucose \(latest.glucose.formatted(in: unit)) \(unit.symbol)"]
        if glance.isStale {
            parts.append("stale, measured \(latest.measuredAt.formatted(date: .omitted, time: .shortened))")
        } else {
            if let status = glance.rangeStatus { parts.append(status.shortTitle.lowercased()) }
            if let trend = glance.trend, trend != .unknown { parts.append(trend.spokenDescription.lowercased()) }
            if let age = glance.ageMinutes { parts.append(age == 0 ? "less than 1 minute ago" : "\(age) minutes ago") }
            if glance.freshness == .warning { parts.append("getting old") }
        }
        let loop = data.loop
        if loop.freshness == .noData {
            parts.append("insulin on board not reported")
        } else {
            let iob = loop.iobUnits.map { "insulin on board \($0 < 0 ? "minus " : "")\(String(format: "%.2f", abs($0))) units" }
                ?? "insulin on board not reported"
            parts.append("\(iob), Loop \(loop.ageMinutes ?? 0) minutes ago")
            if loop.isStale { parts.append("Loop status may be out of date") }
        }
        if !glance.isStale, let end = loop.forecastEnd {
            parts.append("Loop forecast \(end.glucose.formatted(in: unit)) at \(end.date.formatted(date: .omitted, time: .shortened))")
        }
        return parts.joined(separator: ", ")
    }
}

#Preview("Small", as: .systemSmall) {
    GlanceWidget()
} timeline: {
    DemoGlance.entry(now: .now)
    DemoGlance.staleEntry(now: .now)
    GlanceEntry(date: .now, content: .notConnected, style: .default, isDemo: false)
}

#Preview("Medium", as: .systemMedium) {
    GlanceWidget()
} timeline: {
    DemoGlance.entry(now: .now)
    DemoGlance.entry(now: .now, unit: .mgdL, style: WidgetStyle(palette: .harbour, appearance: .dark, chartColours: .monochrome))
    DemoGlance.staleEntry(now: .now)
}
