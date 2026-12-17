import AnalyticsCore
import Domain
import SwiftUI

// Time in range for each day (spec R02, ADR 0015, mocks/daily-range.html). Every figure comes from
// `DailyRange` in `AnalyticsCore`; this file only draws and formats it.

// MARK: - Section in Reports

/// A column for each day with the running 7-day line, one day in detail, and the way to all days.
struct EachDaySection: View {
    let result: ReportResult
    let unit: GlucoseUnit
    @State private var selected: Date?

    init(result: ReportResult, unit: GlucoseUnit) {
        self.result = result
        self.unit = unit
    }

    private var days: [DailyRange.Day] { result.daily.days }

    /// The chosen day, or the last finished one when nothing is chosen or the window no longer holds it.
    private var shownIndex: Int {
        days.firstIndex { $0.id == selected } ?? days.lastIndex { $0.isWholeDay } ?? days.count - 1
    }

    var body: some View {
        let index = shownIndex
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Each day", caption: "% in range \(GlucoseBand.inRange.rangeLabel(in: unit))")
            DaysChart(days: days, timeZone: result.timeZone, index: index) { selected = days[$0].id }
                // The figures are in the text below and in All days, at every text size.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            DaysLegend(days: days)
            Hairline()
            DayRangeDetail(day: days[index], timeZone: result.timeZone, unit: unit,
                           canStepBack: index > 0, canStepForward: index < days.count - 1) { step in
                guard days.indices.contains(index + step) else { return }
                selected = days[index + step].id
            }
            VStack(spacing: 0) {
                Hairline()
                DetailRow(title: "All days", value: "\(days.count)", id: "allDaysRow") {
                    AllDaysView(result: result)
                }
            }
        }
    }
}

// MARK: - Chart

/// Columns stand on one line, so that their heights compare. Time below range hangs under the line at the
/// same scale. Time above range is what is missing to 100; it is in the detail and in All days.
private struct DaysChart: View {
    let days: [DailyRange.Day]
    let timeZone: TimeZone
    let index: Int
    let select: (Int) -> Void
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .caption2) private var axisWidth: CGFloat = 28

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in draw(context, size) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    let slot = (geometry.size.width - axisWidth) / CGFloat(days.count)
                    guard slot > 0, tap.location.x >= axisWidth else { return }
                    select(min(days.count - 1, Int((tap.location.x - axisWidth) / slot)))
                })
        }
        .frame(height: 220)
        .accessibilityElement()
        .accessibilityLabel("Time in range each day")
        .accessibilityValue(spoken)
        .accessibilityHint("Swipe up or down to change the day.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if index < days.count - 1 { select(index + 1) }
            case .decrement: if index > 0 { select(index - 1) }
            @unknown default: break
            }
        }
        .accessibilityIdentifier("eachDayChart")
    }

    private var spoken: String {
        let day = days[index]
        let value = day.report.hasObservations ? "\(ReportFormat.percent(day.report.bandPercent(.inRange))) in range" : "no readings"
        let running = day.runningInRangePercent.map { ", running 7 days \(ReportFormat.percent($0))" } ?? ""
        return "\(days.count) days. \(DayFormat.title(day, timeZone)): \(value)\(running)."
    }

    // MARK: Drawing

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        func label(_ text: String, _ color: Color) -> GraphicsContext.ResolvedText {
            context.resolve(Text(text).font(.caption2).monospacedDigit().foregroundStyle(color))
        }
        let slot = (size.width - axisWidth) / CGFloat(days.count)
        guard slot > 0 else { return }
        let isThin = DayFormat.isThin(days.count)
        let gap: CGFloat = isThin ? min(1, slot / 4) : days.count <= DayFormat.maximumNumberedDays ? 4 : 2

        let top: CGFloat = 8
        let labelHeight = label("0", theme.ink2).measure(in: size).height
        let deepest = max(8, days.compactMap { $0.report.belowRangePercent }.max() ?? 0)
        let percentHeight = (size.height - top - labelHeight - 8) / CGFloat(100 + deepest)
        let base = top + 100 * percentHeight
        let bottom = base + CGFloat(deepest) * percentHeight
        func height(_ percent: Double) -> CGFloat { base - CGFloat(percent) * percentHeight }
        func line(_ y: CGFloat) -> Path {
            Path { p in
                p.move(to: CGPoint(x: axisWidth, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
            }
        }

        for percent in [0.0, 50, 100] {
            context.draw(label(String(format: "%.0f", percent), theme.ink2), at: CGPoint(x: axisWidth - 5, y: height(percent)), anchor: .trailing)
            if percent > 0 { context.stroke(line(height(percent)), with: .color(theme.hair), lineWidth: 1) }
        }

        let selection = CGRect(x: axisWidth + CGFloat(index) * slot, y: 0, width: slot, height: size.height)
        context.fill(Path(roundedRect: selection, cornerRadius: min(3, slot / 2)), with: .color(theme.ink.opacity(0.1)))

        for (i, day) in days.enumerated() {
            let x = axisWidth + CGFloat(i) * slot + gap / 2
            drawColumn(day, x: x, width: slot - gap, top: top, base: base, percentHeight: percentHeight, isThin: isThin, in: context)
        }
        context.stroke(line(base), with: .color(theme.ink2), lineWidth: 1)

        drawRunningLine(slot: slot, base: base, percentHeight: percentHeight, in: context)

        // Numbers come last, so that the line never hides one.
        if days.count <= DayFormat.maximumNumberedDays {
            for (i, day) in days.enumerated() {
                guard let percent = day.report.bandPercent(.inRange) else { continue }
                let number = context.resolve(Text(String(format: "%.0f", percent)).font(.caption2.weight(.semibold))
                    .monospacedDigit().foregroundStyle(theme.ink))
                guard number.measure(in: size).width <= slot else { continue }
                context.draw(number, at: CGPoint(x: axisWidth + (CGFloat(i) + 0.5) * slot, y: base - 3), anchor: .bottom)
            }
        }

        var lastEnd = axisWidth - 4
        for (i, day) in days.enumerated() {
            guard let text = DayFormat.axis(day.id, count: days.count, timeZone) else { continue }
            let resolved = label(text, i == index ? theme.ink : theme.ink2)
            let width = resolved.measure(in: size).width
            let center = min(size.width - width / 2, max(axisWidth + width / 2, axisWidth + (CGFloat(i) + 0.5) * slot))
            guard center - width / 2 >= lastEnd + 3 else { continue }
            context.draw(resolved, at: CGPoint(x: center, y: bottom + 5), anchor: .top)
            lastEnd = center + width / 2
        }
    }

    private func drawColumn(_ day: DailyRange.Day, x: CGFloat, width: CGFloat, top: CGFloat, base: CGFloat,
                            percentHeight: CGFloat, isThin: Bool, in context: GraphicsContext) {
        guard let percent = day.report.bandPercent(.inRange) else {
            hatch(CGRect(x: x, y: top, width: width, height: base - top), theme.ink2.opacity(0.35), spacing: 4, in: context)
            return
        }
        let height = CGFloat(percent) * percentHeight
        let rect = CGRect(x: x, y: base - height, width: width, height: height)
        if isThin {
            context.fill(Path(rect), with: .color(theme.accentSoft.opacity(day.isPartial ? 0.3 : 0.6)))
        } else if height > 1 {
            let outline = Path(rect.insetBy(dx: 0.5, dy: 0.5))
            if !day.isPartial { context.fill(outline, with: .color(theme.tight)) }
            context.stroke(outline, with: .color(theme.accentSoft), style: StrokeStyle(lineWidth: 1, dash: day.isPartial ? [3, 2] : []))
        }
        guard let below = day.report.belowRangePercent, below > 0 else { return }
        // At least one point, so that a short low still shows.
        let low = CGRect(x: x, y: base, width: width, height: max(1, CGFloat(below) * percentHeight))
        if isThin {
            context.fill(Path(low), with: .color(theme.low))
        } else {
            context.fill(Path(low), with: .color(theme.lowWash))
            hatch(low, theme.low, spacing: 3, in: context)
        }
    }

    private func hatch(_ rect: CGRect, _ color: Color, spacing: CGFloat, in context: GraphicsContext) {
        var clipped = context
        clipped.clip(to: Path(rect))
        clipped.translateBy(x: rect.minX, y: rect.minY)
        clipped.stroke(Hatch.path(in: rect.size, spacing: spacing, rising: true), with: .color(color), lineWidth: 1)
    }

    /// It stops where the last 7 days have too few readings.
    private func drawRunningLine(slot: CGFloat, base: CGFloat, percentHeight: CGFloat, in context: GraphicsContext) {
        var path = Path()
        var last: CGPoint?
        var isDrawing = false
        for (i, day) in days.enumerated() {
            guard let percent = day.runningInRangePercent else {
                isDrawing = false
                continue
            }
            let point = CGPoint(x: axisWidth + (CGFloat(i) + 0.5) * slot, y: base - CGFloat(percent) * percentHeight)
            if isDrawing { path.addLine(to: point) } else { path.move(to: point) }
            isDrawing = true
            last = point
        }
        guard let last else { return }
        context.stroke(path, with: .color(theme.ground.opacity(0.7)), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        context.stroke(path, with: .color(theme.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        let dot = Path(ellipseIn: CGRect(x: last.x - 3.5, y: last.y - 3.5, width: 7, height: 7))
        context.fill(dot, with: .color(theme.ink))
        context.stroke(dot, with: .color(theme.ground), lineWidth: 1.5)
    }
}

private struct DaysLegend: View {
    let days: [DailyRange.Day]
    @Environment(\.theme) private var theme

    var body: some View {
        let isThin = DayFormat.isThin(days.count)
        VStack(alignment: .leading, spacing: 4) {
            if let latest = days.last(where: { $0.runningInRangePercent != nil })?.runningInRangePercent {
                item("Running 7 days, latest \(ReportFormat.percent(latest))") {
                    Capsule().fill(theme.ink).frame(height: 2)
                }
            } else {
                Text("No running line: too few readings in 7 days.")
            }
            item("Below range, under the line") {
                if isThin { theme.low } else { theme.lowWash.overlay(Hatch(color: theme.low, spacing: 3)) }
            }
            if days.contains(where: { $0.isPartial && $0.report.hasObservations }) {
                item("Part of a day, or low coverage") {
                    if isThin {
                        theme.accentSoft.opacity(0.3)
                    } else {
                        Rectangle().strokeBorder(theme.accentSoft, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    }
                }
            }
            if days.contains(where: { !$0.report.hasObservations }) {
                item("No readings") { MissingHatch() }
            }
        }
        .font(.footnote)
        .foregroundStyle(theme.ink2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("eachDayLegend")
    }

    private func item<Swatch: View>(_ text: String, @ViewBuilder swatch: () -> Swatch) -> some View {
        HStack(spacing: 8) {
            swatch().frame(width: 14, height: 14)
            Text(text)
        }
    }
}

// MARK: - One day

private struct DayRangeDetail: View {
    let day: DailyRange.Day
    let timeZone: TimeZone
    let unit: GlucoseUnit
    let canStepBack: Bool
    let canStepForward: Bool
    /// −1 for the day before, 1 for the day after.
    let step: (Int) -> Void
    @Environment(\.theme) private var theme

    private var report: GlucoseReport { day.report }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(DayFormat.title(day, timeZone))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("eachDayTitle")
                Spacer(minLength: 0)
                StepButton(systemImage: "chevron.left", label: "Day before", isPossible: canStepBack, id: "eachDayPrevious") { step(-1) }
                StepButton(systemImage: "chevron.right", label: "Day after", isPossible: canStepForward, id: "eachDayNext") { step(1) }
            }
            if report.hasObservations {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) { figure }
                    VStack(alignment: .leading, spacing: 0) { figure }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("eachDayValue")
                BandBar(percent: report.bandPercent)
                RuledStrip(cells: [
                    StripCell(label: "Below", value: ReportFormat.percent(report.belowRangePercent)),
                    StripCell(label: "Above", value: ReportFormat.percent(report.aboveRangePercent)),
                    StripCell(label: "Mean", value: report.mean?.formatted(in: unit) ?? "—", note: unit.symbol),
                    StripCell(label: "Coverage", value: ReportFormat.percent(report.coveragePercent)),
                ])
                Footnote(yourRanges)
            } else {
                Text("Unavailable: no readings on this day. Not shown as 0%.").font(.subheadline).foregroundStyle(theme.ink2)
            }
        }
    }

    @ViewBuilder
    private var figure: some View {
        Text(ReportFormat.percent(report.bandPercent(.inRange)))
            .font(.system(size: 44, weight: .ultraLight))
            .monospacedDigit()
            .foregroundStyle(theme.ink)
        Text("in range, \(ReportFormat.duration(report.bandDurations[.inRange] ?? 0))")
            .font(.footnote)
            .foregroundStyle(theme.ink2)
    }

    private var yourRanges: String {
        var parts: [String] = []
        if let r = report.inRange { parts.append("Your range \(r.range.label(in: unit)): \(ReportFormat.percent(r.percent)).") }
        if let r = report.tightRange { parts.append("Tight \(r.range.label(in: unit)): \(ReportFormat.percent(r.percent)).") }
        if report.isLowConfidence { parts.append("Low coverage: less than 70% of this time has readings.") }
        return parts.joined(separator: " ")
    }
}

// MARK: - All days

/// The exact figure of every day, newest first, by week.
struct AllDaysView: View {
    let result: ReportResult
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var window: HalfOpenDateInterval? {
        guard let first = result.daily.days.first, let last = result.daily.days.last else { return nil }
        return HalfOpenDateInterval(start: first.interval.start, end: last.interval.end)
    }

    var body: some View {
        DetailScreen(title: "All days", result: result, interval: window) {
            Footnote("Time in the standard bands for each day. Very low on the left, very high on the right. Right column: time in range, 3.9–10.0 mmol/L (70–180 mg/dL).")
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(result.daily.weeks.reversed())) { week in
                    weekSection(week)
                }
            }
            .accessibilityIdentifier("allDaysList")
            Footnote("Whole days by the local calendar. The figure of a week uses all its readings together, not the average of its days. Hatched grey: no readings.")
        }
    }

    private func weekSection(_ week: DailyRange.Week) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: DayFormat.week(week, result.timeZone),
                         caption: "\(week.days.count) \(week.days.count == 1 ? "day" : "days") · \(ReportFormat.percent(week.report.bandPercent(.inRange)))")
            VStack(spacing: 0) {
                Hairline()
                ForEach(Array(week.days.reversed())) { day in
                    row(day)
                    Hairline()
                }
            }
        }
    }

    private func row(_ day: DailyRange.Day) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if dynamicTypeSize.isAccessibilitySize {
                HStack {
                    name(day)
                    Spacer()
                    percent(day)
                }
                bar(day)
            } else {
                HStack(spacing: 10) {
                    name(day).frame(width: 56, alignment: .leading)
                    bar(day)
                    percent(day).frame(width: 60, alignment: .trailing)
                }
            }
            if let note = note(day) { Text(note).font(.footnote).foregroundStyle(theme.ink2) }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DayFormat.title(day, result.timeZone))
        .accessibilityValue(spoken(day))
    }

    private func name(_ day: DailyRange.Day) -> some View {
        Text(DayFormat.short(day.id, result.timeZone)).font(.footnote).monospacedDigit().foregroundStyle(theme.ink2)
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func percent(_ day: DailyRange.Day) -> some View {
        Text(ReportFormat.percent(day.report.bandPercent(.inRange)))
            .font(.subheadline.weight(day.isPartial ? .regular : .semibold))
            .monospacedDigit()
            .foregroundStyle(day.isPartial ? theme.ink2 : theme.ink)
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    @ViewBuilder
    private func bar(_ day: DailyRange.Day) -> some View {
        if day.report.hasObservations {
            BandBar(percent: day.report.bandPercent, height: 14)
        } else {
            MissingHatch().frame(height: 14)
        }
    }

    private func note(_ day: DailyRange.Day) -> String? {
        if !day.report.hasObservations { return "No readings" }
        var parts: [String] = []
        if !day.isWholeDay { parts.append(DayFormat.isToday(day, result.timeZone) ? "Today so far" : "Part of the day") }
        if day.report.isLowConfidence { parts.append("Low coverage, \(ReportFormat.percent(day.report.coveragePercent))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func spoken(_ day: DailyRange.Day) -> String {
        guard day.report.hasObservations else { return "No readings" }
        let bands = GlucoseBand.allCases.map { "\($0.title) \(ReportFormat.percent(day.report.bandPercent($0)))" }
        return (bands + [note(day)].compactMap { $0 }).joined(separator: ", ")
    }
}

// MARK: - Formatting (display only)

private enum DayFormat {
    /// With more days the columns are too narrow for an outline and hatching.
    static let maximumOutlinedDays = 40
    static let maximumNumberedDays = 14

    static func isThin(_ count: Int) -> Bool { count > maximumOutlinedDays }

    static func isToday(_ day: DailyRange.Day, _ timeZone: TimeZone) -> Bool {
        ReportModel.calendar(timeZone).isDateInToday(day.id)
    }

    /// "Today so far", "Yesterday, Wed 16 Dec", "Tue 15 Dec".
    static func title(_ day: DailyRange.Day, _ timeZone: TimeZone) -> String {
        let name = AnalysisFormat.day(day.id, timeZone)
        if isToday(day, timeZone) { return "Today so far" }
        if !day.isWholeDay { return "\(name), part of the day" }
        return ReportModel.calendar(timeZone).isDateInYesterday(day.id) ? "Yesterday, \(name)" : name
    }

    /// "Wed 16".
    static func short(_ date: Date, _ timeZone: TimeZone) -> String {
        format(date, Date.FormatStyle.dateTime.weekday(.abbreviated).day(), timeZone)
    }

    static func week(_ week: DailyRange.Week, _ timeZone: TimeZone) -> String {
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        let first = format(week.id, style, timeZone)
        if week.isWholeWeek { return "Week of \(first)" }
        guard week.days.count > 1, let last = week.days.last else { return first }
        return "\(first) – \(format(last.id, style, timeZone))"
    }

    /// The label under a column, or nil when this day has none: weekdays for a week, then days of the
    /// month, then Mondays, then months.
    static func axis(_ date: Date, count: Int, _ timeZone: TimeZone) -> String? {
        if count <= 7 { return format(date, Date.FormatStyle.dateTime.weekday(.abbreviated), timeZone) }
        if count <= maximumNumberedDays { return format(date, Date.FormatStyle.dateTime.day(), timeZone) }
        let parts = ReportModel.calendar(timeZone).dateComponents([.weekday, .day], from: date)
        if !isThin(count) {
            return parts.weekday == 2 ? format(date, Date.FormatStyle.dateTime.day().month(.abbreviated), timeZone) : nil
        }
        return parts.day == 1 ? format(date, Date.FormatStyle.dateTime.month(.abbreviated), timeZone) : nil
    }

    private static func format(_ date: Date, _ base: Date.FormatStyle, _ timeZone: TimeZone) -> String {
        var style = base
        style.timeZone = timeZone
        return date.formatted(style)
    }
}
