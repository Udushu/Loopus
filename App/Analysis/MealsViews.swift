import AnalyticsCore
import Charts
import Domain
import SwiftUI

/// Glucose after logged meals (spec A01). Only meals that can be compared enter the medians.
struct MealsSection: View {
    let report: MealReport
    let comparison: MealBasalComparison
    let timeline: GlucoseTimeline
    let result: AnalysisResult
    @Bindable var settings: AnalysisSettings
    @State private var showsAll = false
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme

    private static let firstCount = 12

    private var unit: GlucoseUnit { store.unit }

    private var cells: [StripCell] {
        let n = report.comparable.count
        return [
            StripCell(label: "Compared", value: "\(n)", note: "of \(AnalysisFormat.count(report.finished.count, "meal", "meals"))"),
            StripCell(label: "Median rise", value: AnalysisFormat.signed(report.medianRiseMgdL, unit), note: n > 0 ? unit.symbol : "unavailable"),
            StripCell(label: "Median peak", value: report.medianTimeToPeak.map { ReportFormat.duration($0) } ?? "—", note: n > 0 ? "after the meal" : "unavailable"),
            StripCell(label: "Back at start", value: n > 0 ? "\(report.returnedCount)" : "—",
                      note: n > 0 ? "of \(n), within \(report.options.observationHours) h" : "unavailable"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "After meals", caption: "logged carbs")
            if report.meals.isEmpty {
                UnavailableNote(title: "No meals logged", detail: "There are no carb entries in this range.")
            } else {
                RuledStrip(cells: cells, perRow: 2)
                Footnote("Compared: finished meals with a start value, no gap and no other meal close by.")
            }
            VStack(spacing: 0) {
                option("Follow each meal for", selection: hours, choices: MealOptions.observationChoices, id: "mealHours") { "\($0) h" }
                option("One meal if entries are within", selection: grouping, choices: MealOptions.groupingChoices, id: "mealGrouping") {
                    $0 == 0 ? "never" : "\($0) min"
                }
            }
            if !report.meals.isEmpty {
                VStack(spacing: 0) {
                    Hairline()
                    DetailRow(title: "Basal before meals, and lows", id: "mealBasalRow") { MealBasalView(comparison: comparison) }
                    Hairline()
                }
                list
            }
        }
    }

    private var list: some View {
        let meals = showsAll ? report.meals : Array(report.meals.prefix(Self.firstCount))
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Each meal", caption: "newest first")
            LazyVStack(spacing: 0) {
                Hairline()
                ForEach(meals) { meal in
                    NavigationLink {
                        MealDetailView(meal: meal, timeline: timeline, timeZone: result.timeZone)
                    } label: {
                        MealRow(meal: meal, unit: unit, timeZone: result.timeZone)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(meal.isComparable ? "comparableMeal" : "otherMeal")
                    Hairline()
                }
            }
            if report.meals.count > meals.count {
                Button("Show all \(report.meals.count) meals") { showsAll = true }.font(.footnote)
            }
        }
    }

    private var hours: Binding<Int> {
        Binding(get: { settings.mealOptions.observationHours }, set: { value in
            if let o = MealOptions(groupingMinutes: settings.mealOptions.groupingMinutes, observationHours: value) { settings.mealOptions = o }
        })
    }

    private var grouping: Binding<Int> {
        Binding(get: { settings.mealOptions.groupingMinutes }, set: { value in
            if let o = MealOptions(groupingMinutes: value, observationHours: settings.mealOptions.observationHours) { settings.mealOptions = o }
        })
    }

    private func option(_ title: String, selection: Binding<Int>, choices: [Int], id: String, label: @escaping (Int) -> String) -> some View {
        VStack(spacing: 0) {
            Hairline()
            HStack {
                Text(title).font(.subheadline).foregroundStyle(theme.ink)
                Spacer()
                Picker(title, selection: selection) {
                    ForEach(choices, id: \.self) { Text(label($0)).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(theme.ink2)
                .accessibilityIdentifier(id)
            }
        }
    }
}

enum MealFormat {
    static func flag(_ flag: MealFlag) -> String {
        switch flag {
        case .overlapsMeal: "Another meal is close by"
        case .noBaseline: "No reading just before the meal"
        case .gap(let seconds): "No readings for \(ReportFormat.duration(seconds))"
        case .startedLow: "Started below 70 mg/dL (3.9 mmol/L)"
        case .override: "An override was on"
        case .suspension: "Pump reported as suspended"
        case .bolusAmountUnknown: "A bolus without an amount"
        case .logged(let kind): "Logged: \(kind.title.lowercased())"
        }
    }

    static func back(_ r: ReturnToBaseline) -> String {
        switch r {
        case .at(let s): "after \(ReportFormat.duration(s))"
        case .by(let s): "by \(ReportFormat.duration(s))"
        case .notWithinWindow: "not in this time"
        case .neverAbove: "never above"
        case .unknown: "—"
        }
    }

    static func title(_ m: MealEpisode) -> String {
        let grams = "\(LiveFormat.grams(m.grams)) g"
        return m.entryCount > 1 ? "\(grams) in \(m.entryCount) entries" : grams
    }
}

private struct MealRow: View {
    let meal: MealEpisode
    let unit: GlucoseUnit
    let timeZone: TimeZone
    @Environment(\.theme) private var theme

    private var summary: String {
        if !meal.isFinished { return "Still running: no result yet" }
        guard let rise = meal.riseMgdL, let time = meal.timeToPeak else { return "Rise unavailable" }
        return "Rise \(AnalysisFormat.signed(rise, unit)) \(unit.symbol), peak after \(ReportFormat.duration(time))"
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(AnalysisFormat.dayTime(meal.at, timeZone)), \(MealFormat.title(meal))")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                Text(summary)
                if !meal.flags.isEmpty {
                    Label(meal.flags.map { MealFormat.flag($0) }.joined(separator: ". "), systemImage: "flag")
                }
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(theme.ink2)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.ink2).accessibilityHidden(true)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

struct MealDetailView: View {
    let meal: MealEpisode
    let timeline: GlucoseTimeline
    let timeZone: TimeZone
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme

    private var unit: GlucoseUnit { store.unit }

    private var cells: [StripCell] {
        let area = meal.areaAboveBaseline.map { GlucoseValue(mgdL: $0 / 60).formatted(in: unit) }
        return [
            StripCell(label: "Start", value: AnalysisFormat.glucose(meal.baselineMgdL, unit), note: meal.baselineMgdL == nil ? "unavailable" : unit.symbol),
            StripCell(label: "Peak", value: AnalysisFormat.glucose(meal.peak?.mgdL, unit),
                      note: meal.timeToPeak.map { "after \(ReportFormat.duration($0))" } ?? "unavailable"),
            StripCell(label: "Rise", value: AnalysisFormat.signed(meal.riseMgdL, unit), note: meal.riseMgdL == nil ? "unavailable" : unit.symbol),
            StripCell(label: "Back at start", value: MealFormat.back(meal.returnToBaseline), note: meal.returnToBaseline == .unknown ? "unavailable" : nil),
            StripCell(label: "Area above start", value: area ?? "—", note: area == nil ? "unavailable" : "\(unit.symbol) × h"),
            StripCell(label: "Coverage", value: meal.isFinished ? ReportFormat.percent(meal.observedDuration / meal.interval.duration * 100) : "—",
                      note: meal.isFinished ? "of \(ReportFormat.duration(meal.interval.duration))" : "still running"),
        ]
    }

    var body: some View {
        AnalysisScreen(title: "Meal", note: "\(AnalysisFormat.day(meal.at, timeZone)). \(meal.entryCount > 1 ? "First carbs" : "Carbs") at \(AnalysisFormat.time(meal.at, timeZone)): \(MealFormat.title(meal)).") {
            MealChart(meal: meal, timeline: timeline, unit: unit, timeZone: timeZone)
            RuledStrip(cells: cells, perRow: 2)
            ReplayLinkRow(at: meal.at, title: "Loop cycle at the carbs")
            if !meal.flags.isEmpty {
                SectionTitle(title: "Keep in mind")
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(meal.flags, id: \.self) { flag in
                        Label(MealFormat.flag(flag), systemImage: "flag").font(.subheadline).foregroundStyle(theme.ink)
                    }
                }
                if !meal.isComparable { Footnote("This meal is not in the medians.") }
            }
            MealEntryList(meal: meal, timeZone: timeZone)
            InsulinBeforeMeal(meal: meal, timeZone: timeZone)
        }
    }
}

private struct MealChart: View {
    let meal: MealEpisode
    let timeline: GlucoseTimeline
    let unit: GlucoseUnit
    let timeZone: TimeZone
    @Environment(\.theme) private var theme
    @State private var plotX: PlotX?
    @State private var selection: ChartSelection?
    /// The reading under the finger (ADR 0016).
    @State private var pickedReading: GlucoseSample?
    private var ranges = StoredRanges()

    init(meal: MealEpisode, timeline: GlucoseTimeline, unit: GlucoseUnit, timeZone: TimeZone) {
        self.meal = meal
        self.timeline = timeline
        self.unit = unit
        self.timeZone = timeZone
    }

    /// Clock time in the analysis time zone, and the time from the first carb entry.
    private func calloutTime(_ date: Date) -> String {
        let m = Int(minute(date).rounded())
        let offset = m == 0 ? "at 0 h" : m > 0 ? "\(LiveFormat.duration(minutes: Double(m))) after" : "\(LiveFormat.duration(minutes: Double(-m))) before"
        return "\(AnalysisFormat.time(date, timeZone)) · \(offset)"
    }

    /// Minutes before the meal at which the axis starts: the bolus lead, and a margin so that a marker at
    /// its edge is not cut off.
    private static let leadMinutes = MealEpisode.bolusLead / 60 + 3

    /// The time on the axis: from just before the bolus lead to the end of the observation window.
    private var span: HalfOpenDateInterval {
        HalfOpenDateInterval(start: meal.at.addingTimeInterval(-Self.leadMinutes * 60), end: meal.interval.end)!
    }

    private struct Point: Identifiable {
        let id: Int
        let run: Int
        let minute: Double
        let mgdL: Double
    }

    private func minute(_ d: Date) -> Double { d.timeIntervalSince(meal.at) / 60 }

    /// The line, one run per stretch without a gap.
    private var points: [Point] {
        var out: [Point] = []
        var run = 0
        var end: Date?
        for p in timeline.pieces(in: span) {
            if p.start != end {
                run += 1
                out.append(Point(id: out.count, run: run, minute: minute(p.start), mgdL: p.startMgdL))
            }
            out.append(Point(id: out.count, run: run, minute: minute(p.end), mgdL: p.endMgdL))
            end = p.end
        }
        return out
    }

    private struct LinePoint: Identifiable {
        let id: Int
        let series: String
        let zone: RangeZone
        let minute: Double
        let mgdL: Double
    }

    /// The line again, split where it crosses your range, so that each part has its colour (ADR 0020).
    private func linePoints(_ points: [Point]) -> [LinePoint] {
        var out: [LinePoint] = []
        for (run, part) in Dictionary(grouping: points, by: \.run).sorted(by: { $0.key < $1.key }) {
            let line = part.map { RangeLine.Point(x: $0.minute, mgdL: $0.mgdL) }
            for zoneRun in RangeLine.runs(line, range: ranges.inRange) {
                for p in zoneRun.points {
                    out.append(LinePoint(id: out.count, series: "\(run)-\(zoneRun.id)", zone: zoneRun.zone, minute: p.x, mgdL: p.mgdL))
                }
            }
        }
        return out
    }

    private func y(_ mgdL: Double) -> Double { GlucoseValue(mgdL: mgdL).value(in: unit) }

    private var summary: String {
        guard let start = meal.baselineMgdL, let peak = meal.peak, let time = meal.timeToPeak else { return "Start or peak unavailable" }
        return "From \(AnalysisFormat.glucose(start, unit)) to a peak of \(AnalysisFormat.glucose(peak.mgdL, unit)) \(unit.symbol) after \(ReportFormat.duration(time))"
    }

    var body: some View {
        let points = points
        if points.isEmpty {
            UnavailableNote(title: "No readings", detail: "There are no glucose readings around this meal.")
        } else {
            chart(points)
        }
    }

    private func chart(_ points: [Point]) -> some View {
        let last = meal.interval.duration / 60
        let domain = ReportFormat.yDomain(points.map(\.mgdL), unit: unit)
        // Measured readings on the drawn line only: a reading without a neighbour within the gap
        // limit is not drawn, so it is not picked either.
        let pieces = timeline.pieces(in: span)
        let readings = timeline.readings(in: span).filter { r in
            pieces.contains { $0.start == r.measuredAt || $0.end == r.measuredAt }
        }
        return VStack(alignment: .leading, spacing: 6) {
            Chart {
                RectangleMark(xStart: .value("Start", -Self.leadMinutes), xEnd: .value("End", last),
                              yStart: .value("Range low", ranges.inRange.lower.value(in: unit)),
                              yEnd: .value("Range high", ranges.inRange.upper.value(in: unit)))
                    .foregroundStyle(theme.range)
                RuleMark(x: .value("Meal", 0.0)).foregroundStyle(theme.ink2).lineStyle(StrokeStyle(lineWidth: 1))
                if let start = meal.baselineMgdL {
                    RuleMark(y: .value("Start value", y(start))).foregroundStyle(theme.ink2).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                ForEach(linePoints(points)) { p in
                    LineMark(x: .value("Time", p.minute), y: .value("Glucose", y(p.mgdL)), series: .value("Run", p.series))
                        .foregroundStyle(theme.line(p.zone))
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }
                if let peak = meal.peak {
                    PointMark(x: .value("Time", minute(peak.at)), y: .value("Glucose", y(peak.mgdL)))
                        .foregroundStyle(theme.line(RangeStatus.classify(GlucoseValue(mgdL: peak.mgdL), range: ranges.inRange, unit: unit).zone))
                        .symbolSize(50)
                }
            }
            .chartXScale(domain: -Self.leadMinutes...last)
            .chartYScale(domain: domain)
            .chartXAxis {
                AxisMarks(values: Array(stride(from: 0.0, through: last, by: 60))) { value in
                    AxisGridLine().foregroundStyle(theme.hair)
                    AxisValueLabel { Text("\(Int((value.as(Double.self) ?? 0) / 60)) h") }.foregroundStyle(theme.ink2)
                }
            }
            .chartYAxis { ReportFormat.glucoseAxis(theme, unit: unit) }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let frame = proxy.plotFrame {
                        let plot = geo[frame]
                        Color.clear.preference(key: PlotXKey.self, value: PlotX(minX: plot.minX, width: plot.width))
                    }
                }
                ReadingPicker(proxy: proxy, samples: readings, unit: unit, axis: .minutes(from: meal.at),
                              timeText: calloutTime, picked: $pickedReading)
            }
            .frame(height: 240)
            .accessibilityElement()
            .accessibilityLabel("Glucose after the meal")
            .accessibilityValue(summary + ReadingPicker.spoken(pickedReading, unit: unit, time: calloutTime))
            .accessibilityIdentifier("mealChart")
            if !meal.boluses.isEmpty || !meal.carbs.isEmpty {
                // The marker lane of Live, on the same time axis as the glucose above it.
                Color.clear
                    .frame(height: TreatmentLane.height)
                    .overlay {
                        if let plotX {
                            TreatmentLane(boluses: meal.boluses, carbs: meal.carbs, start: span.start, end: span.end, plot: plotX,
                                          selection: $selection, hint: "The list is below the chart.")
                        }
                    }
                if let selection {
                    ChartSelectionDetail(selection: selection) { self.selection = nil }
                }
            }
            Footnote("0 h is the first carb entry. △ carbs, ▼ bolus, short lines: automatic boluses. Tap one for details. Dashed: value before the meal. Dot: peak. Shaded: your range.\(theme.hasColourCharts ? " Amber: above it. Red: below it." : "") Touch and hold the chart, then slide, to read a value.")
        }
        .onPreferenceChange(PlotXKey.self) { value in plotX = value }
    }
}
