import AnalyticsCore
import Charts
import Domain
import SwiftUI

/// Insulin still active before the meal bolus, split by source (ADR 0010). An estimate: nothing here
/// is dose or timing advice.
struct InsulinBeforeMeal: View {
    let meal: MealEpisode
    let timeZone: TimeZone
    @Environment(\.theme) private var theme

    private var before: PreMealInsulin { meal.insulinBefore }
    private var onBoard: InsulinOnBoard { before.onBoard }

    private struct Row: Identifiable {
        let name: String
        let value: String
        var isTotal = false
        var id: String { name }
    }

    private static func units(_ v: Double?) -> String { v.map { "\(InsulinFormat.units($0)) U" } ?? "unavailable" }

    private var rows: [Row] {
        var rows = [Row(name: "Earlier manual boluses", value: Self.units(onBoard.bolus(.manual))),
                    Row(name: "Automatic boluses", value: Self.units(onBoard.bolus(.automatic)))]
        if let other = onBoard.bolus(.unknown), other > 0 {
            rows.append(Row(name: "Boluses of unknown type", value: Self.units(other)))
        }
        if let scheduled = onBoard.scheduledBasal, let difference = onBoard.basalDifference {
            rows.append(Row(name: "Basal, as scheduled", value: Self.units(scheduled)))
            rows.append(Row(name: difference < 0 ? "Basal, below schedule" : "Basal, above schedule",
                            value: AnalysisFormat.signed(difference, decimals: 1, suffix: " U")))
        } else {
            rows.append(Row(name: "Basal", value: Self.units(onBoard.basal)))
        }
        rows.append(Row(name: "Total", value: Self.units(onBoard.total), isTotal: true))
        rows.append(Row(name: "Loop's own value", value: before.reported.map { AnalysisFormat.signed($0.units, decimals: 1, suffix: " U") } ?? "not reported"))
        rows.append(Row(name: "Meal bolus, not included", value: before.hasMealBolus ? Self.units(before.mealBolusUnits)
            : before.mealBolusUnits == nil ? "unavailable" : "none logged"))
        return rows
    }

    private var moment: String {
        let time = AnalysisFormat.time(before.at, timeZone)
        return before.hasMealBolus ? "Just before the meal bolus at \(time)." : "At the meal, \(time): no manual bolus was logged close to it."
    }

    /// Why the total is missing.
    private var reason: String? {
        guard onBoard.total == nil else { return nil }
        if onBoard.basal == nil, onBoard.unknownBasalTime >= 1 {
            return "No total: basal is unknown for \(ReportFormat.duration(onBoard.unknownBasalTime)) of the time before."
        }
        return "No total: a bolus has no amount, or treatments for this time are not downloaded."
    }

    var body: some View {
        SectionTitle(title: "Insulin on board before", caption: "estimate")
        Footnote(moment)
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            ForEach(rows) { row in
                LabeledContent(row.name, value: row.value)
                    .fontWeight(row.isTotal ? .semibold : .regular)
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(row.isTotal ? "onBoardTotal" : "onBoardRow")
                Hairline()
            }
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(theme.ink)
        if let reason { Footnote(reason) }
        Footnote("For \(before.insulinType.title), set in Settings. Each row is rounded, so the rows may not add up exactly to the total. Loop's own value leaves scheduled basal out, so it is usually lower. Insulin is partial: as reported by Loop or estimated from the schedule.")
        SectionTitle(title: "Basal before", caption: "U/h, 6 hours")
        BasalBeforeChart(before: before)
    }
}

private struct BasalBeforeChart: View {
    let before: PreMealInsulin
    @Environment(\.theme) private var theme

    private struct Point: Identifiable {
        let id: Int
        let series: String
        let hour: Double
        let rate: Double
    }

    /// Steps of one rate, with a new line after each part where it is unknown.
    private func steps(_ name: String, _ rate: (BasalReconstruction.Segment) -> Double?) -> [Point] {
        var out: [Point] = []
        var run = 0
        var end: Date?
        for s in before.basalBefore {
            guard let r = rate(s) else { continue }
            if s.start != end { run += 1 }
            for d in [s.start, s.end] {
                out.append(Point(id: out.count, series: "\(name) \(run)", hour: d.timeIntervalSince(before.at) / 3600, rate: r))
            }
            end = s.end
        }
        return out
    }

    private var summary: String {
        let known = before.basalBefore.filter { $0.rate != nil }
        let time = known.reduce(0.0) { $0 + $1.duration }
        guard time > 0 else { return "unavailable" }
        let units = known.reduce(0.0) { $0 + ($1.units ?? 0) }
        return String(format: "%.1f units in %@ with known basal", units, ReportFormat.duration(time))
    }

    var body: some View {
        let rates = steps("Basal") { $0.rate }
        let scheduled = steps("Schedule") { $0.scheduledRate }
        if rates.isEmpty {
            UnavailableNote(title: "Basal unknown", detail: "There is no basal data for the 6 hours before.")
        } else {
            let top = max(0.5, (rates + scheduled).map(\.rate).max() ?? 0) * 1.1
            Chart {
                ForEach(scheduled) { p in
                    LineMark(x: .value("Time", p.hour), y: .value("Rate", p.rate), series: .value("Line", p.series))
                        .foregroundStyle(theme.ink2)
                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                }
                ForEach(rates) { p in
                    LineMark(x: .value("Time", p.hour), y: .value("Rate", p.rate), series: .value("Line", p.series))
                        .foregroundStyle(theme.ink)
                        .lineStyle(StrokeStyle(lineWidth: 1.8))
                }
            }
            .chartXScale(domain: -6.0...0.0)
            .chartYScale(domain: 0...top)
            .chartXAxis {
                AxisMarks(values: [-6.0, -4.0, -2.0, 0.0]) { value in
                    AxisGridLine().foregroundStyle(theme.hair)
                    AxisValueLabel(anchor: value.index == 0 ? .topLeading : value.index == 3 ? .topTrailing : .top) {
                        let h = Int(value.as(Double.self) ?? 0)
                        Text(h == 0 ? "0 h" : "−\(-h) h")
                    }
                    .foregroundStyle(theme.ink2)
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(theme.hair)
                    AxisValueLabel().foregroundStyle(theme.ink2)
                }
            }
            .frame(height: 130)
            .accessibilityElement()
            .accessibilityLabel("Basal in the 6 hours before")
            .accessibilityValue(summary)
            .accessibilityIdentifier("basalBeforeChart")
            Footnote("Solid: basal as reported by Loop, or from the schedule where Loop reported nothing else. Dashed: the schedule. A break: unknown.")
        }
    }
}

/// Meals in three groups by the basal still active before them.
struct MealBasalView: View {
    let comparison: MealBasalComparison
    @Environment(LiveData.self) private var store

    private var unit: GlucoseUnit { store.unit }

    private var rows: [ValueTable.Row] {
        let g = comparison.groups
        return [
            .init(name: "Basal, U", values: g.map { "\(InsulinFormat.units($0.basalOnBoard.lowerBound))–\(InsulinFormat.units($0.basalOnBoard.upperBound))" }),
            .init(name: "Went low", values: g.map { "\($0.lowCount) of \($0.count)" }),
            .init(name: "Lowest", values: g.map { AnalysisFormat.glucose($0.medianLowestMgdL, unit) }),
            .init(name: "Start", values: g.map { AnalysisFormat.glucose($0.medianStartMgdL, unit) }),
            .init(name: "Carbs, g", values: g.map { $0.medianGrams.map { LiveFormat.grams($0) } ?? "—" }),
            .init(name: "Meal bolus, U", values: g.map { InsulinFormat.units($0.medianMealBolus) }),
            .init(name: "Earlier boluses, U", values: g.map { InsulinFormat.units($0.medianBolusOnBoard) }),
        ]
    }

    var body: some View {
        AnalysisScreen(title: "Basal before meals", note: "Meals in three groups by the basal still active just before the meal bolus. Each meal is followed for \(MealBasalComparison.observationHours) hours.") {
            if comparison.groups.isEmpty {
                UnavailableNote(title: "Too few meals",
                                detail: "\(comparison.usedCount) of \(AnalysisFormat.count(comparison.finishedCount, "meal", "meals")) can be used. At least \(comparison.requiredCount) are needed. Try a longer range.")
            } else {
                ValueTable(headers: ["Lower", "Middle", "Higher"], rows: rows, columnWidth: 64)
                    .accessibilityIdentifier("mealBasalTable")
                Footnote("\(comparison.usedCount) of \(AnalysisFormat.count(comparison.finishedCount, "meal", "meals")) used. Went low: any value below 70 mg/dL (3.9 mmol/L). Lowest and start are medians in \(unit.symbol). Carbs, meal bolus and earlier boluses are medians too. Earlier boluses: what was still active of them.")
            }
            SectionTitle(title: "Keep in mind")
            Footnote("This compares meals. It does not show a cause. Compare the other rows too: if the groups also differ in carbs, meal bolus or start, those can explain a difference in lows.")
            Footnote("Basal is often higher because glucose was already high or rising, and the schedule differs by time of day. Loop also changes basal after the meal.")
            Footnote("Not used: meals that started low, with a gap or another meal close by, or without a known total of insulin on board. Insulin is partial and estimated. Nothing here is dose or timing advice.")
        }
    }
}
