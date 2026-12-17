import AnalyticsCore
import Charts
import Domain
import SwiftUI

// Detail screens of Reports (spec R02, ADR 0007). Values come from `ReportResult`; nothing here
// computes a statistic.

/// A scrolling detail screen with the demo badge and a window footnote.
struct DetailScreen<Content: View>: View {
    let title: String
    let result: ReportResult
    /// The time shown, when it is not the window of the report.
    var interval: HalfOpenDateInterval? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DemoBadge()
                Text("\(ReportFormat.window(interval ?? result.interval, timeZone: result.timeZone)), \(result.timeZone.identifier).")
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
                content()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .groundBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Daily overlays

struct DailyOverlayView: View {
    let result: ReportResult
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme
    private var ranges = StoredRanges()

    init(result: ReportResult, unit: GlucoseUnit) {
        self.result = result
        self.unit = unit
    }

    private struct OverlayPoint: Identifiable {
        let id: Int
        let series: String
        let minute: Double
        let value: Double
        let isNewest: Bool
    }

    /// The traces as one flat list of points, one series per day segment (display conversion only).
    private var points: [OverlayPoint] {
        var out: [OverlayPoint] = []
        let newest = result.traces.count - 1
        for (dayIndex, trace) in result.traces.enumerated() {
            for (segIndex, segment) in trace.segments.enumerated() {
                for p in segment {
                    out.append(OverlayPoint(id: out.count, series: "\(dayIndex)-\(segIndex)", minute: p.minuteOfDay,
                                            value: GlucoseValue(mgdL: p.mgdL).value(in: unit), isNewest: dayIndex == newest))
                }
            }
        }
        return out
    }

    var body: some View {
        DetailScreen(title: "Daily overlays", result: result) {
            if result.traces.isEmpty {
                Text("Unavailable: no readings in this window.")
                    .foregroundStyle(theme.ink2)
                    .accessibilityIdentifier("overlayUnavailable")
            } else {
                let inRange = ranges.inRange
                Chart {
                    RectangleMark(xStart: .value("Start", 0.0), xEnd: .value("End", 1440.0),
                                  yStart: .value("Range low", inRange.lower.value(in: unit)),
                                  yEnd: .value("Range high", inRange.upper.value(in: unit)))
                        .foregroundStyle(theme.range)
                    ForEach(points) { p in
                        LineMark(x: .value("Time", p.minute), y: .value("Glucose", p.value), series: .value("Day", p.series))
                            .foregroundStyle(p.isNewest ? theme.ink : theme.ink.opacity(0.28))
                            .lineStyle(StrokeStyle(lineWidth: p.isNewest ? 1.8 : 1, lineCap: .round, lineJoin: .round))
                    }
                }
                .chartXScale(domain: 0...1440)
                .chartYScale(domain: ReportFormat.yDomain(result.traces.flatMap { $0.segments.flatMap { $0.map(\.mgdL) } }, unit: unit))
                .chartXAxis { ReportFormat.hourAxis(theme) }
                .chartYAxis { ReportFormat.glucoseAxis(theme, unit: unit) }
                .frame(height: 260)
                .accessibilityElement()
                .accessibilityLabel("Daily overlays")
                .accessibilityValue("\(result.traces.count) days drawn on one time-of-day axis. The newest day is the dark line. Your range \(inRange.label(in: unit)) \(unit.symbol) is shaded.")
                .accessibilityIdentifier("overlayChart")

                Text("Each day of the window on one 24-hour axis, newest dark. Gaps stay empty. Your range \(inRange.label(in: unit)) \(unit.symbol) is shaded."
                     + (result.tracesTruncated ? " Only the last \(ReportModel.overlayDayLimit) days are drawn; the other screens use the whole window." : ""))
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
            }
        }
    }
}

// MARK: - Hourly distribution

struct HourlyView: View {
    let result: ReportResult
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme

    var body: some View {
        DetailScreen(title: "Hourly distribution", result: result) {
            Text("Time in the standard bands for each hour of the day, over every day in the window. Very low on the left, very high on the right.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)
            VStack(spacing: 0) {
                Hairline()
                ForEach(result.hourly.hours) { hour in
                    let label = String(format: "%02d", hour.hour)
                    HStack(spacing: 10) {
                        Text(label).font(.footnote).monospacedDigit().foregroundStyle(theme.ink2)
                            .frame(width: 24, alignment: .leading)
                        if hour.observedDuration > 0 {
                            BandBar(percent: hour.percent, height: 14)
                        } else {
                            MissingHatch().frame(height: 14)
                        }
                        Text(ReportFormat.percent(hour.percent(.inRange)))
                            .font(.footnote).monospacedDigit().foregroundStyle(theme.ink)
                            .frame(width: 56, alignment: .trailing)
                    }
                    .padding(.vertical, 5)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(label):00 to \(label):59")
                    .accessibilityValue(spoken(hour))
                    Hairline()
                }
            }
            .accessibilityIdentifier("hourlyList")
            Text("Right column: time in range, 3.9–10.0 mmol/L (70–180 mg/dL). Hatched grey: no readings in that hour.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)
        }
    }

    private func spoken(_ hour: HourlyDistribution.Hour) -> String {
        guard hour.observedDuration > 0 else { return "No readings" }
        return GlucoseBand.allCases.map { "\($0.title) \(ReportFormat.percent(hour.percent($0)))" }.joined(separator: ", ")
    }
}

// MARK: - Weekdays and weekends

struct WeekdayWeekendView: View {
    let result: ReportResult
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme

    var body: some View {
        DetailScreen(title: "Weekdays and weekends", result: result) {
            block("Weekdays", result.split.weekdays)
            block("Weekends", result.split.weekends)
            Text("Saturday and Sunday by the local calendar. Each part has its own coverage; compare them only when both are well covered.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)
        }
    }

    @ViewBuilder
    private func block(_ title: String, _ r: GlucoseReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("coverage \(ReportFormat.percent(r.coveragePercent))").plateLabel()
            }
            if r.hasObservations {
                BandBar(percent: r.bandPercent)
                BandRows(report: r, unit: unit)
            } else {
                Text("Unavailable: no readings.").foregroundStyle(theme.ink2)
            }
            RuledStrip(cells: ReportFormat.statsCells(r, unit: unit))
        }
        .accessibilityIdentifier("split-\(title.lowercased())")
    }
}

// MARK: - Compare

struct CompareView: View {
    let result: ReportResult
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme

    private struct Row: Identifiable {
        let name: String
        let now: String
        let before: String
        let change: String
        var id: String { name }
    }

    var body: some View {
        let c = result.comparison
        let previousInterval = result.previous.interval
        DetailScreen(title: "Compare", result: result) {
            if let previousInterval {
                Text("Before: \(ReportFormat.window(previousInterval, timeZone: result.timeZone)).")
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
            }
            VStack(spacing: 0) {
                header
                Hairline()
                ForEach(rows(c)) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.name).font(.subheadline).foregroundStyle(theme.ink)
                        Spacer(minLength: 8)
                        Text(row.now).frame(minWidth: 60, alignment: .trailing)
                        Text(row.before).frame(minWidth: 60, alignment: .trailing).foregroundStyle(theme.ink2)
                        Text(row.change).frame(minWidth: 64, alignment: .trailing).fontWeight(.semibold)
                    }
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.ink)
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.name)
                    .accessibilityValue("this period \(row.now), before \(row.before), change \(row.change)")
                    Hairline()
                }
            }
            .accessibilityIdentifier("compareTable")
            Text("Change is this period minus the period before: percentage points (pp) for percentages, \(unit.symbol) for glucose. Same settings and definitions for both. Differences describe the data; they do not show a cause.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)
            if result.report.isLowConfidence || result.previous.isLowConfidence {
                NoteView(kind: .warning, systemImage: "exclamationmark.triangle", title: "Low coverage",
                         detail: "At least one period has less than 70% coverage. Compare with care.")
            }
        }
    }

    private var header: some View {
        HStack {
            Text("").frame(maxWidth: .infinity, alignment: .leading)
            Text("Now").frame(minWidth: 60, alignment: .trailing)
            Text("Before").frame(minWidth: 60, alignment: .trailing)
            Text("Change").frame(minWidth: 64, alignment: .trailing)
        }
        .plateLabel()
        .padding(.vertical, 6)
        .accessibilityHidden(true)
    }

    private func rows(_ c: GlucoseReportComparison) -> [Row] {
        let pct = ReportFormat.percent
        func pp(_ d: Double?) -> String { d.map { String(format: "%+.1f pp", $0) } ?? "—" }
        func glucose(_ d: Double?) -> String {
            guard let d else { return "—" }
            let v = GlucoseValue(mgdL: d).value(in: unit)
            return unit == .mmolL ? String(format: "%+.1f", v) : String(format: "%+.0f", v)
        }
        var rows: [Row] = [
            Row(name: "Coverage", now: pct(c.current.coveragePercent), before: pct(c.previous.coveragePercent), change: pp(c.coverageDifference)),
        ]
        for band in GlucoseBand.allCases.reversed() {
            rows.append(Row(name: band.title, now: pct(c.current.bandPercent(band)), before: pct(c.previous.bandPercent(band)),
                            change: pp(c.bandDifference(band))))
        }
        if let a = c.current.inRange, let b = c.previous.inRange {
            rows.append(Row(name: "Your range", now: pct(a.percent), before: pct(b.percent), change: pp(c.inRangeDifference)))
        }
        if let a = c.current.tightRange, let b = c.previous.tightRange {
            rows.append(Row(name: "Your tight range", now: pct(a.percent), before: pct(b.percent), change: pp(c.tightRangeDifference)))
        }
        rows.append(Row(name: "Mean", now: c.current.mean?.formatted(in: unit) ?? "—", before: c.previous.mean?.formatted(in: unit) ?? "—",
                        change: glucose(c.meanDifferenceMgdL)))
        rows.append(Row(name: "SD", now: c.current.sdMgdL.map { GlucoseValue(mgdL: $0).formatted(in: unit) } ?? "—",
                        before: c.previous.sdMgdL.map { GlucoseValue(mgdL: $0).formatted(in: unit) } ?? "—",
                        change: glucose(c.sdDifferenceMgdL)))
        rows.append(Row(name: "CV", now: pct(c.current.cvPercent), before: pct(c.previous.cvPercent), change: pp(c.cvDifference)))
        return rows
    }
}

// MARK: - Definitions

struct DefinitionsView: View {
    @Environment(\.theme) private var theme

    private let items: [(String, String)] = [
        ("Timeline", "Readings up to 10 minutes apart are joined by a straight line (gap policy v\(GlucoseTimeline.policyVersion)). Longer gaps are missing time: never zero, never bridged. Nothing is extrapolated past the first or last reading. Readings with the same time count once."),
        ("Duration-weighted", "Every percentage, the mean and the SD are weighted by time, not by number of readings. Threshold crossings are solved exactly on each line. Other tools may count readings instead, so small differences are expected."),
        ("Coverage", "Observed time divided by the window's time. Below 70% the report is marked low confidence. This is a reporting rule, not a clinical cutoff."),
        ("Standard bands", "Very low below 3.0 (54); low 3.0 to below 3.9 (54–69); in range 3.9–10.0 (70–180) inclusive; high above 10.0 to 13.9 (181–250); very high above 13.9 (250). mmol/L (mg/dL). Fixed for every user."),
        ("Your ranges", "Your range and your tight range from Settings. They are separate metrics and never change the standard bands or Loop's target."),
        ("Mean, SD, CV", "Mean and SD of the joined line over observed time. CV = SD ÷ mean × 100."),
        ("GMI", "3.31 + 0.02392 × mean (mg/dL). An estimate, not HbA1c. Shown only for windows of 14 days or more with at least 70% coverage."),
        ("AGP", "Each day is read at every 5-minute clock time. Percentiles 5, 25, 50, 75 and 95 across days use linear interpolation (type 7). A slot needs at least \(AGP.minimumDays) days. On a DST change, a skipped clock time gives no value and a repeated one is read once, at its first occurrence."),
        ("Each day", "Time in the standard range for each local day, midnight to midnight, by the same method. Today counts up to now. The running line takes all readings of a day and the \(DailyRange.runningDays - 1) days before it together; it is not an average of daily percentages, and it stops where those days have less than 70% coverage."),
        ("Windows", "Presets end now and start at the same clock time N days before, so a DST change makes a window one hour shorter or longer. Custom windows are whole local days. Start included, end excluded."),
        ("Versions", "\(GlucoseReport.metricID) v\(GlucoseReport.metricVersion), \(AGP.metricID) v\(AGP.metricVersion), \(HourlyDistribution.metricID) v\(HourlyDistribution.metricVersion), \(DailyRange.metricID) v\(DailyRange.metricVersion). Descriptive and retrospective only; not treatment advice."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items, id: \.0) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.0).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(item.1).font(.footnote).foregroundStyle(theme.ink2)
                    }
                    .padding(.vertical, 10)
                    Hairline()
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .accessibilityIdentifier("definitionsList")
        }
        .groundBackground()
        .navigationTitle("Definitions and method")
        .navigationBarTitleDisplayMode(.inline)
    }
}
