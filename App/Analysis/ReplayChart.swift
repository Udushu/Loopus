import AnalyticsCore
import Charts
import Domain
import SwiftUI

/// Measured glucose up to the chosen cycle and that cycle's original forecast (ADR 0017). With Reveal outcome,
/// the readings and entries after the cycle are added, up to two hours and never past now. Only the chosen
/// forecast is drawn. A gap stays a gap. Tap the plot to choose the nearest cycle.
struct ReplayChart: View {
    let day: ReplayDay
    let cycle: ReplayCycle
    let detail: ReplayDetail?
    let hours: Int
    let reveal: Bool
    let unit: GlucoseUnit
    /// Forecasts of earlier cycles, newest first (PR 4). Empty when the comparison is off.
    let earlier: [ReplayEarlierForecast]
    /// IOB and COB lanes as reported by Loop (PR 4).
    let showsLanes: Bool
    let onPick: (Date) -> Void
    @Environment(\.theme) private var theme
    @State private var plotX: PlotX?
    @State private var selection: ChartSelection?
    private var ranges = StoredRanges()

    init(day: ReplayDay, cycle: ReplayCycle, detail: ReplayDetail?, hours: Int, reveal: Bool, unit: GlucoseUnit,
         earlier: [ReplayEarlierForecast] = [], showsLanes: Bool = false, onPick: @escaping (Date) -> Void) {
        self.earlier = earlier
        self.showsLanes = showsLanes
        self.day = day
        self.cycle = cycle
        self.detail = detail
        self.hours = hours
        self.reveal = reveal
        self.unit = unit
        self.onPick = onPick
    }

    private var anchor: Date { cycle.anchor.anchorAt }
    private var start: Date { anchor.addingTimeInterval(-Double(hours) * 3600) }
    private var end: Date { anchor.addingTimeInterval(ReplayOutcomeEvaluation.window) }
    /// Measured values are shown up to here: the cycle, or with Reveal outcome the end of the window or now.
    private var shownUntil: Date { reveal ? max(anchor, min(end, day.now)) : anchor }

    private struct Point: Identifiable {
        let id: String
        let series: String
        let at: Date
        let mgdL: Double
    }

    private struct Gap: Identifiable {
        let id: Int
        let start: Date
        let end: Date
    }

    private var before: [GlucoseSample] { day.samples.filter { $0.measuredAt >= start && $0.measuredAt <= anchor } }
    private var after: [GlucoseSample] {
        reveal ? day.samples.filter { $0.measuredAt > anchor && $0.measuredAt <= shownUntil && $0.measuredAt < day.now } : []
    }

    private func line(_ samples: [GlucoseSample], _ name: String) -> [Point] {
        Timeline.continuousSegments(samples).flatMap { segment in
            segment.samples.map { Point(id: "\(name)-\($0.id)", series: "\(name) \(segment.id)", at: $0.measuredAt, mgdL: $0.glucose.mgdL) }
        }
    }

    private var forecastPoints: [Point] {
        guard let f = detail?.forecast else { return [] }
        return f.valuesMgdL.enumerated().compactMap { i, v in
            let at = f.startAt.addingTimeInterval(Double(i) * f.interval)
            return at >= start && at <= end ? Point(id: "f\(i)", series: "Forecast", at: at, mgdL: v) : nil
        }
    }

    /// Each earlier forecast from its own start and spacing, cut to the view. Never joined to another.
    private var earlierPoints: [Point] {
        earlier.flatMap { e in
            e.forecast.valuesMgdL.enumerated().compactMap { i, v -> Point? in
                let at = e.forecast.startAt.addingTimeInterval(Double(i) * e.forecast.interval)
                return at >= start && at <= end ? Point(id: "e\(e.id)-\(i)", series: "Earlier \(e.id)", at: at, mgdL: v) : nil
            }
        }
    }

    /// Stretches without readings from the left edge to the last shown time. Never bridged by a line.
    private var gaps: [Gap] {
        let shown = (before + after).map(\.measuredAt).sorted()
        var bounds = [start] + shown + [shownUntil]
        bounds = bounds.filter { $0 >= start && $0 <= shownUntil }
        var out: [Gap] = []
        for (a, b) in zip(bounds, bounds.dropFirst()) where b.timeIntervalSince(a) > GapPolicy.default.maxBridgedGap {
            out.append(Gap(id: out.count, start: a, end: b))
        }
        return out
    }

    private func y(_ mgdL: Double) -> Double { GlucoseValue(mgdL: mgdL).value(in: unit) }

    var body: some View {
        let past = line(before, "Before")
        let later = line(after, "After")
        let forecast = forecastPoints
        let older = earlierPoints
        let domain = ReportFormat.yDomain((past + later + forecast + older).map(\.mgdL), unit: unit)
        let iobRuns = showsLanes ? day.iob.within(start, shownUntil) : []
        let cobRuns = showsLanes ? day.cob.within(start, shownUntil) : []
        let laneEnd = shownUntil.addingTimeInterval(1)
        let boluses = day.log.boluses(from: start, to: laneEnd)
        let carbs = day.log.carbs(from: start, to: laneEnd)
        let temps = BasalTimeline.tempSteps(day.log, from: start, to: shownUntil)
        let scheduled = day.scheduled.filter { $0.end > start && $0.start < shownUntil }
        let suspensions = BasalTimeline.suspensions(day.log).filter { ($0.end ?? shownUntil) > start && $0.start < shownUntil }
        let hasTreatments = !boluses.isEmpty || !carbs.isEmpty
        let hasBasal = !temps.isEmpty || !scheduled.isEmpty || !suspensions.isEmpty

        VStack(alignment: .leading, spacing: 6) {
            VStack(spacing: 0) {
                Chart {
                    RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end),
                                  yStart: .value("Range low", ranges.inRange.lower.value(in: unit)),
                                  yEnd: .value("Range high", ranges.inRange.upper.value(in: unit)))
                        .foregroundStyle(theme.range)
                    ForEach(gaps) { g in
                        RectangleMark(xStart: .value("Gap start", g.start), xEnd: .value("Gap end", g.end),
                                      yStart: .value("Bottom", domain.lowerBound), yEnd: .value("Top", domain.upperBound))
                            .foregroundStyle(theme.hair.opacity(0.45))
                    }
                    ForEach(past) { p in
                        LineMark(x: .value("Time", p.at), y: .value("Glucose", y(p.mgdL)), series: .value("Series", p.series))
                            .foregroundStyle(theme.ink)
                            .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    }
                    ForEach(later) { p in
                        LineMark(x: .value("Time", p.at), y: .value("Glucose", y(p.mgdL)), series: .value("Series", p.series))
                            .foregroundStyle(theme.ink2)
                            .lineStyle(StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                    }
                    ForEach(older) { p in
                        LineMark(x: .value("Time", p.at), y: .value("Glucose", y(p.mgdL)), series: .value("Series", p.series))
                            .foregroundStyle(theme.ink2.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [1.5, 2.5]))
                    }
                    ForEach(earlier) { e in
                        // Labelled by its cycle time at its first value in view.
                        if let first = older.first(where: { $0.series == "Earlier \(e.id)" }) {
                            PointMark(x: .value("Time", first.at), y: .value("Glucose", y(first.mgdL)))
                                .symbolSize(10)
                                .foregroundStyle(theme.ink2)
                                .annotation(position: .bottom, spacing: 1) {
                                    Text(AnalysisFormat.time(e.cycleAt, day.timeZone)).font(.caption2).foregroundStyle(theme.ink2)
                                }
                        }
                    }
                    ForEach(forecast) { p in
                        LineMark(x: .value("Time", p.at), y: .value("Glucose", y(p.mgdL)), series: .value("Series", p.series))
                            .foregroundStyle(theme.ink)
                            .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [3, 3]))
                    }
                    RuleMark(x: .value("Cycle", anchor))
                        .foregroundStyle(theme.ink2)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, alignment: .center) {
                            Text(cycle.anchor.kind == .reportedCycle ? AnalysisFormat.time(anchor, day.timeZone) : "upload")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.ink2)
                        }
                    if let r = detail?.reading, r.sample.measuredAt >= start {
                        PointMark(x: .value("Time", r.sample.measuredAt), y: .value("Glucose", y(r.sample.glucose.mgdL)))
                            .foregroundStyle(theme.ink)
                            .symbolSize(40)
                    }
                }
                .chartXScale(domain: start...end)
                .chartYScale(domain: domain)
                .chartXAxis {
                    AxisMarks(preset: .aligned, values: .stride(by: .hour, count: hours >= 12 ? 3 : 1)) { _ in
                        AxisTick().foregroundStyle(theme.hair)
                        AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute())
                            .foregroundStyle(theme.ink2)
                    }
                }
                .chartYAxis { ReportFormat.glucoseAxis(theme, unit: unit) }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        if let frame = proxy.plotFrame {
                            let plot = geo[frame]
                            Color.clear.preference(key: PlotXKey.self, value: PlotX(minX: plot.minX, width: plot.width))
                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .gesture(SpatialTapGesture().onEnded { value in
                                    if let date = proxy.value(atX: value.location.x - plot.minX, as: Date.self) { onPick(date) }
                                })
                        }
                    }
                }
                .environment(\.timeZone, day.timeZone)
                .frame(height: 220)
                .accessibilityElement()
                .accessibilityLabel("Glucose and the forecast of the chosen cycle")
                .accessibilityValue(summary(forecast: forecast))
                .accessibilityIdentifier("replayChart")

                if hasTreatments {
                    Color.clear
                        .frame(height: TreatmentLane.height)
                        .overlay {
                            if let plotX {
                                TreatmentLane(boluses: boluses, carbs: carbs, start: start, end: end, plot: plotX,
                                              selection: $selection, hint: "Amounts as uploaded.")
                            }
                        }
                }
                if showsLanes {
                    reportedLane(isIOB: true, runs: iobRuns)
                    reportedLane(isIOB: false, runs: cobRuns)
                }
                if hasBasal {
                    Color.clear
                        .frame(height: BasalLane.height)
                        .overlay {
                            if let plotX {
                                BasalLane(temps: temps, scheduled: scheduled, suspensions: suspensions, start: start, end: end,
                                          now: shownUntil, plot: plotX, selection: $selection)
                            }
                        }
                }
            }
            .onPreferenceChange(PlotXKey.self) { value in plotX = value }
            if let selection {
                ChartSelectionDetail(selection: selection) { self.selection = nil }
            }
            Footnote(legend(hasTreatments: hasTreatments, hasBasal: hasBasal, hasSchedule: !scheduled.isEmpty))
        }
        .onChange(of: cycle.id) { selection = nil }
    }

    private func reportedLane(isIOB: Bool, runs: [[ReplayReportedPoint]]) -> some View {
        let format: (Double) -> String = isIOB ? { ReplayFormat.signedUnits($0) } : { LiveFormat.grams($0) }
        let spoken: (Double) -> String = isIOB
            ? { "\($0 < 0 ? "minus " : "")\(LiveFormat.units(abs($0))) units" }
            : { "\(LiveFormat.grams($0)) grams" }
        return Color.clear
            .frame(height: ReportedLane.height)
            .overlay {
                if let plotX {
                    ReportedLane(title: isIOB ? "IOB" : "COB", unitLabel: isIOB ? "U" : "g", runs: runs, start: start, end: end,
                                 shownUntil: shownUntil, plot: plotX, format: format, spoken: spoken)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(isIOB ? "replayIOBLane" : "replayCOBLane")
    }

    private func legend(hasTreatments: Bool, hasBasal: Bool, hasSchedule: Bool) -> String {
        var parts = ["Solid: measured up to the cycle (vertical line).", "Dashed: this cycle's own forecast."]
        if reveal { parts.append("Thin: measured after the cycle, up to 2 hours.") }
        parts.append("Grey: no readings. Lines never cross a gap.")
        if hasTreatments { parts.append("△ carbs, ▼ bolus, as uploaded.") }
        if hasBasal { parts.append("Steps: logged temp basals, U/h on their own scale.") }
        if hasSchedule {
            parts.append("Dashed steps: the scheduled basal of the profile then in effect, as found in the saved data now.")
        } else if hasBasal {
            parts.append("No profile is known for this time, so no schedule is shown.")
        }
        if hasBasal { parts.append("Neither is delivered insulin.") }
        if !earlier.isEmpty {
            parts.append("Dotted, lighter: the forecasts of earlier cycles, each from its own start and labelled by its cycle time. Shown for comparison, not scored.")
        }
        if showsLanes {
            parts.append("IOB and COB: the values Loop reported, one step per cycle, at their own times; a hollow dot has only its upload time. Hatched: no value reported. IOB below zero is valid.")
        }
        if !reveal { parts.append("Later readings and entries are hidden until you reveal the outcome.") }
        return parts.joined(separator: " ")
    }

    private func summary(forecast: [Point]) -> String {
        var parts: [String] = []
        parts.append(cycle.anchor.kind == .reportedCycle ? "Cycle at \(AnalysisFormat.time(anchor, day.timeZone))"
                                                         : "Upload at \(AnalysisFormat.time(anchor, day.timeZone)), no cycle time")
        if let r = detail?.reading {
            parts.append("reading before it \(r.sample.glucose.formatted(in: unit)) \(unit.symbol)")
        } else {
            parts.append("no reading before it")
        }
        if let last = forecast.last {
            parts.append("forecast \(GlucoseValue(mgdL: last.mgdL).formatted(in: unit)) at \(AnalysisFormat.time(last.at, day.timeZone))")
        } else {
            parts.append("no forecast")
        }
        if reveal { parts.append("\(after.count) readings after the cycle shown") }
        parts.append("\(gaps.count) gaps")
        return parts.joined(separator: ", ")
    }
}
