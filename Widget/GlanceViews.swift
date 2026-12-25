import AnalyticsCore
import Charts
import Domain
import SwiftUI
import WidgetKit

/// Draws a `GlanceEntry`. Every value comes from `GlucoseGlance` (AnalyticsCore); nothing is calculated here
/// but the chart's axes. Stale and missing states are in words and icons, never colour alone.
struct GlanceWidgetView: View {
    let entry: GlanceEntry
    @Environment(\.widgetFamily) private var family

    private var theme: Theme { Theme(palette: entry.palette) }

    var body: some View {
        Group {
            switch entry.content {
            case .notConnected:
                MessageView(theme: theme, icon: "link", title: "Connect Nightscout in Loopus",
                            detail: family == .systemMedium ? "Open Loopus › Settings to add your site." : nil)
            case let .glance(glance, unit, range):
                if glance.latest == nil {
                    MessageView(theme: theme, icon: "drop", title: "No recent reading",
                                detail: family == .systemMedium
                                    ? "Nothing in the last 3 hours. Missing data is never shown as zero."
                                    : "Nothing in the last 3 hours.")
                } else if family == .systemMedium {
                    HStack(alignment: .top, spacing: 12) {
                        ReadingColumn(glance: glance, unit: unit, theme: theme)
                            .frame(width: 118, alignment: .leading)
                        GlanceChart(glance: glance, unit: unit, range: range, end: entry.date, theme: theme)
                    }
                } else {
                    ReadingColumn(glance: glance, unit: unit, theme: theme)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if entry.isDemo {
                Text("Demo")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(theme.ink2)
            }
        }
    }
}

/// The reading, its trend, the range words and its age. Stale: struck through and grey, no trend or range words.
struct ReadingColumn: View {
    let glance: GlucoseGlance
    let unit: GlucoseUnit
    let theme: Theme

    var body: some View {
        if let latest = glance.latest {
            let stale = glance.isStale
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(latest.glucose.formatted(in: unit))
                        .font(.system(size: 46, weight: .thin))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(stale ? theme.ink2 : theme.ink)
                        .strikethrough(stale, color: theme.ink2)
                    if let trend = glance.trend, trend != .unknown {
                        Text(trend.arrow)
                            .font(.title2.weight(.medium))
                            .foregroundStyle(theme.ink)
                    }
                }
                Text(unit.symbol)
                    .font(.caption)
                    .foregroundStyle(theme.ink2)
                Spacer(minLength: 4)
                if stale {
                    Label("Stale", systemImage: "clock.badge.exclamationmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.ink)
                    Text("Measured \(latest.measuredAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(theme.ink2)
                } else {
                    if let status = glance.rangeStatus {
                        RangeWords(status: status, theme: theme)
                    }
                    ageLine
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(latest))
        }
    }

    /// Current: grey age. Getting old (between the two thresholds): a clock and the accent colour.
    @ViewBuilder
    private var ageLine: some View {
        let text = ageText
        if glance.freshness == .warning {
            Label(text, systemImage: "clock")
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.accent)
        } else {
            Text(text)
                .font(.caption)
                .foregroundStyle(theme.ink2)
        }
    }

    private var ageText: String {
        guard let age = glance.ageMinutes else { return "" }
        return age == 0 ? "Less than 1 min ago" : "\(age) min ago"
    }

    private func spoken(_ latest: GlucoseSample) -> String {
        var parts = ["Glucose \(latest.glucose.formatted(in: unit)) \(unit.symbol)"]
        if glance.isStale {
            parts.append("stale, measured \(latest.measuredAt.formatted(date: .omitted, time: .shortened))")
        } else {
            if let status = glance.rangeStatus { parts.append(status.shortTitle.lowercased()) }
            if let trend = glance.trend, trend != .unknown { parts.append(trend.spokenDescription.lowercased()) }
            if let age = glance.ageMinutes {
                parts.append(age == 0 ? "less than 1 minute ago" : "\(age) minutes ago")
            }
            if glance.freshness == .warning { parts.append("getting old") }
        }
        return parts.joined(separator: ", ")
    }
}

/// "In range", or "Above range" with the same icon and colour as Live.
private struct RangeWords: View {
    let status: RangeStatus
    let theme: Theme

    var body: some View {
        HStack(spacing: 4) {
            if status.isHigh { Image(systemName: "arrow.up.to.line") }
            if status.isLow { Image(systemName: "arrow.down.to.line") }
            Text(status.shortTitle)
        }
        .font(.caption.weight(status == .inRange ? .medium : .semibold))
        .foregroundStyle(status.isHigh ? theme.high : status.isLow ? theme.low : theme.ink2)
        .padding(.horizontal, status.isVery ? 5 : 0)
        .padding(.vertical, status.isVery ? 2 : 0)
        .background {
            if status.isVery {
                RoundedRectangle(cornerRadius: 3).fill(status.isLow ? theme.lowWash : theme.highWash)
            }
        }
    }
}

/// The last 3 hours over the in range. A gap of more than 10 minutes breaks the line; nothing is filled in.
private struct GlanceChart: View {
    let glance: GlucoseGlance
    let unit: GlucoseUnit
    let range: UserRange
    let end: Date
    let theme: Theme

    private struct Point: Identifiable {
        let id: String
        let date: Date
        let value: Double
        let run: Int
    }

    private var points: [Point] {
        var run = 0
        var previous: Date?
        return glance.chart.map { s in
            if let previous, s.measuredAt.timeIntervalSince(previous) > GlucoseGlance.maxSlopeGap { run += 1 }
            previous = s.measuredAt
            return Point(id: s.id, date: s.measuredAt, value: s.glucose.value(in: unit), run: run)
        }
    }

    private var yDomain: ClosedRange<Double> {
        let values = glance.chart.map { $0.glucose.value(in: unit) }
        let lo = min(values.min() ?? .infinity, range.lower.value(in: unit))
        let hi = max(values.max() ?? -.infinity, range.upper.value(in: unit))
        let pad = (hi - lo) * 0.12
        return (lo - pad)...(hi + pad)
    }

    var body: some View {
        let start = end.addingTimeInterval(-GlucoseGlance.chartWindow)
        let line = glance.isStale ? theme.ink2 : theme.ink
        Chart {
            RectangleMark(xStart: .value("From", start), xEnd: .value("To", end),
                          yStart: .value("Lower", range.lower.value(in: unit)), yEnd: .value("Upper", range.upper.value(in: unit)))
                .foregroundStyle(theme.range)
            ForEach(points) { p in
                LineMark(x: .value("Time", p.date), y: .value("Glucose", p.value), series: .value("Run", p.run))
                    .foregroundStyle(line)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
            }
            if let last = points.last {
                PointMark(x: .value("Time", last.date), y: .value("Glucose", last.value))
                    .foregroundStyle(line)
                    .symbolSize(36)
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: yDomain)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour)) { _ in
                AxisGridLine().foregroundStyle(theme.hair)
                AxisValueLabel(format: .dateTime.hour()).foregroundStyle(theme.ink2)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [range.lower.value(in: unit), range.upper.value(in: unit)]) { value in
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(v, format: .number.precision(.fractionLength(unit == .mmolL ? 1 : 0)))
                            .font(.caption2)
                            .foregroundStyle(theme.ink2)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chart of the last 3 hours, \(glance.chart.count) readings")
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

#Preview("Small", as: .systemSmall) {
    GlanceWidget()
} timeline: {
    DemoGlance.entry(now: .now)
    DemoGlance.staleEntry(now: .now)
    GlanceEntry(date: .now, content: .notConnected, palette: .default, isDemo: false)
}

#Preview("Medium", as: .systemMedium) {
    GlanceWidget()
} timeline: {
    DemoGlance.entry(now: .now)
    DemoGlance.entry(now: .now, unit: .mgdL)
    DemoGlance.staleEntry(now: .now)
}
