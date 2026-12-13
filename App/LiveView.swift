import AnalyticsCore
import Charts
import Domain
import SwiftUI

struct LiveView: View {
    @Environment(DemoStore.self) private var store
    @State private var hours = 6

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        DemoBadge()
                        CurrentGlucoseHeader(now: context.date)
                        Picker("Chart range", selection: $hours) {
                            ForEach([3, 6, 12, 24], id: \.self) { Text("\($0) h").tag($0) }
                        }
                        .pickerStyle(.segmented)
                        GlucoseChart(hours: hours, now: context.date)
                        TelemetryCards()
                    }
                    .padding()
                }
            }
            .navigationTitle("Live")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Demo state", selection: Bindable(store).scenario) {
                            ForEach(DemoScenario.allCases) { Text($0.title).tag($0) }
                        }
                    } label: {
                        Label("Demo state", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("demoStateMenu")
                }
            }
        }
    }
}

private struct CurrentGlucoseHeader: View {
    @Environment(DemoStore.self) private var store
    let now: Date

    var body: some View {
        let freshness = store.freshnessPolicy.classify(sourceTimestamp: store.latest?.measuredAt, now: now)
        VStack(alignment: .leading, spacing: 6) {
            if let latest = store.latest {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(latest.glucose.formatted(in: store.unit))
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                        .strikethrough(freshness == .stale)
                    Text(store.unit.symbol).font(.title3).foregroundStyle(.secondary)
                    Text(latest.trend.arrow).font(.largeTitle)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Glucose \(latest.glucose.formatted(in: store.unit)) \(store.unit.symbol), \(latest.trend.spokenDescription)")
                .accessibilityIdentifier("currentGlucose")

                Text(latest.trend.spokenDescription).font(.headline)
                if let slope = store.measuredSlope {
                    Text("Measured slope: \(slopeText(slope)) per 5 min")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text("Measured \(latest.measuredAt.formatted(date: .omitted, time: .shortened)), \(ageText(latest.measuredAt))")
                    .font(.subheadline)
            } else {
                Text("No glucose data")
                    .font(.largeTitle.bold())
                    .accessibilityIdentifier("currentGlucose")
                Text("Nothing has been received. Missing data is never shown as zero.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            FreshnessLabel(freshness: freshness)
            Label(store.connectionDescription, systemImage: store.scenario == .offline ? "wifi.slash" : "antenna.radiowaves.left.and.right.slash")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func ageText(_ date: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        return minutes == 0 ? "less than 1 minute ago" : "\(minutes) min ago"
    }

    private func slopeText(_ mgdLPerMinute: Double) -> String {
        let per5 = GlucoseValue(mgdL: abs(mgdLPerMinute) * 5)
        let sign = mgdLPerMinute < 0 ? "−" : "+"
        return "\(sign)\(per5.formatted(in: store.unit)) \(store.unit.symbol)"
    }
}

/// Freshness shown with icon and words, never colour alone. Display only, not an alarm.
struct FreshnessLabel: View {
    let freshness: Freshness
    @Environment(\.theme) private var theme

    var body: some View {
        Label("\(freshness.title) (display only, not an alarm)", systemImage: icon)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .accessibilityIdentifier("freshness")
    }

    private var icon: String {
        switch freshness {
        case .current: "checkmark.circle"
        case .warning: "clock.badge.exclamationmark"
        case .stale: "exclamationmark.triangle"
        case .noData: "questionmark.circle"
        }
    }

    private var color: Color {
        switch freshness {
        case .current: theme.accent
        case .warning, .stale: theme.high
        case .noData: theme.low
        }
    }
}

private struct GlucoseChart: View {
    @Environment(DemoStore.self) private var store
    @Environment(\.theme) private var theme
    private var ranges = StoredRanges()
    let hours: Int
    let now: Date

    init(hours: Int, now: Date) {
        self.hours = hours
        self.now = now
    }

    var body: some View {
        let unit = store.unit
        let samples = store.samples(lastHours: hours, now: now)
        let segments = Timeline.continuousSegments(samples)
        let forecast = store.forecast
        let start = now.addingTimeInterval(-Double(hours) * 3600)
        let end = forecast.last?.date ?? now
        let inRange = ranges.inRange
        let tight = ranges.tightRange
        let yMax = GlucoseValue(mgdL: 400).value(in: unit)

        VStack(alignment: .leading, spacing: 8) {
            Text("Glucose, last \(hours) h").font(.headline)
            if samples.isEmpty {
                ContentUnavailableView("No readings in this range", systemImage: "chart.line.downtrend.xyaxis",
                                       description: Text("Gaps are shown as missing, not as zero."))
                    .frame(height: 220)
            } else {
                Chart {
                    RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end),
                                  yStart: .value("Range low", inRange.lower.value(in: unit)),
                                  yEnd: .value("Range high", inRange.upper.value(in: unit)))
                        .foregroundStyle(theme.range)
                    RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end),
                                  yStart: .value("Tight low", tight.lower.value(in: unit)),
                                  yEnd: .value("Tight high", tight.upper.value(in: unit)))
                        .foregroundStyle(theme.tight)
                    ForEach(segments) { segment in
                        ForEach(segment.samples) { s in
                            LineMark(x: .value("Time", s.measuredAt),
                                     y: .value("Glucose", s.glucose.value(in: unit)),
                                     series: .value("Series", "Observed \(segment.id)"))
                                .foregroundStyle(theme.ink)
                                .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                    }
                    ForEach(forecast) { p in
                        LineMark(x: .value("Time", p.date),
                                 y: .value("Glucose", p.glucose.value(in: unit)),
                                 series: .value("Series", "Forecast"))
                            .foregroundStyle(theme.ink)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    }
                    RuleMark(x: .value("Now", now))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                }
                .chartXScale(domain: start...end)
                .chartYScale(domain: 0...yMax)
                .frame(height: 240)
                .accessibilityElement()
                .accessibilityLabel("Glucose chart, last \(hours) hours")
                .accessibilityValue(summary(samples: samples, segments: segments.count, unit: unit))
                .accessibilityIdentifier("glucoseChart")

                HStack(spacing: 16) {
                    Label("Observed (solid)", systemImage: "line.diagonal").foregroundStyle(theme.ink)
                    if !forecast.isEmpty {
                        Label("Forecast (dashed, demo)", systemImage: "line.diagonal").foregroundStyle(theme.ink)
                    }
                    Label("Range \(inRange.label(in: unit)), tight \(tight.label(in: unit))", systemImage: "rectangle.fill")
                        .foregroundStyle(theme.ink2)
                }
                .font(.caption)
                if segments.count > 1 {
                    Text("\(segments.count - 1) gap(s) longer than 10 minutes are left blank.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func summary(samples: [GlucoseSample], segments: Int, unit: GlucoseUnit) -> String {
        guard let minS = samples.min(by: { $0.glucose < $1.glucose }),
              let maxS = samples.max(by: { $0.glucose < $1.glucose }) else { return "No readings" }
        return "\(samples.count) readings, lowest \(minS.glucose.formatted(in: unit)), highest \(maxS.glucose.formatted(in: unit)) \(unit.symbol), \(max(0, segments - 1)) gaps"
    }
}

private struct TelemetryCards: View {
    @Environment(DemoStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Loop and pump status (demo values)").font(.headline)
            if store.scenario == .noData {
                Text("No device status received.").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))], spacing: 12) {
                    StatCard(title: "IOB", value: "−0.15 U", note: "Negative IOB is valid")
                    StatCard(title: "COB", value: "12 g", note: nil)
                    StatCard(title: "Eventual", value: store.forecast.last.map { "\($0.glucose.formatted(in: store.unit)) \(store.unit.symbol)" } ?? "Unknown", note: "Forecast")
                    StatCard(title: "Loop cycle", value: "3 min ago", note: nil)
                    StatCard(title: "Reservoir", value: "Unknown", note: "Not reported")
                    StatCard(title: "Pod", value: "Unknown", note: "Not reported")
                }
            }
        }
    }
}

struct StatCard: View {
    @Environment(\.theme) private var theme
    let title: String
    let value: String
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold))
            if let note { Text(note).font(.caption2).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .overlay(alignment: .top) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}
