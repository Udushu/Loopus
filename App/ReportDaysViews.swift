import AnalyticsCore
import Domain
import SwiftUI

// Time in bands for each day (spec R02, ADR 0015, ADR 0021, mocks/daily-range-stacked.html). Every figure comes from
// `DailyRange` in `AnalyticsCore`; this file only draws and formats it.

// MARK: - Section in Reports

/// A stacked column for each day, one day in detail, and the way to all days.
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
            SectionTitle(title: "Each day", caption: "% of time in bands")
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

/// 100% stacked columns: very low at the bottom to very high at the top, drawn like the bar in Time in bands.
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
        .accessibilityLabel("Time in bands each day")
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
        return "\(days.count) days. \(DayFormat.title(day, timeZone)): \(DayFormat.spokenBands(day))."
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
        let base = size.height - labelHeight - 8
        func height(_ percent: Double) -> CGFloat { base - CGFloat(percent) / 100 * (base - top) }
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
            let column = CGRect(x: x, y: top, width: slot - gap, height: base - top)
            let inRange = drawColumn(day, in: column, isThin: isThin, context)
            if days.count <= DayFormat.maximumNumberedDays, let percent = day.report.bandPercent(.inRange) {
                drawNumber(percent, column: column, inRange: inRange, slot: slot, context)
            }
        }
        context.stroke(line(base), with: .color(theme.ink2), lineWidth: 1)

        var lastEnd = axisWidth - 4
        for (i, day) in days.enumerated() {
            guard let text = DayFormat.axis(day.id, count: days.count, timeZone) else { continue }
            let resolved = label(text, i == index ? theme.ink : theme.ink2)
            let width = resolved.measure(in: size).width
            let center = min(size.width - width / 2, max(axisWidth + width / 2, axisWidth + (CGFloat(i) + 0.5) * slot))
            guard center - width / 2 >= lastEnd + 3 else { continue }
            context.draw(resolved, at: CGPoint(x: center, y: base + 5), anchor: .top)
            lastEnd = center + width / 2
        }
    }

    /// Draws one day and returns the part in range.
    private func drawColumn(_ day: DailyRange.Day, in column: CGRect, isThin: Bool, _ context: GraphicsContext) -> CGRect {
        guard day.report.hasObservations else {
            hatch(column, theme.ink2.opacity(0.35), spacing: 4, rising: true, in: context)
            return .zero
        }
        var context = context
        if day.isPartial { context.opacity = 0.55 }
        var inRange = CGRect.zero
        var y = column.maxY
        for (band, height) in zip(GlucoseBand.allCases, heights(day, total: column.height)) where height > 0 {
            y -= height
            let rect = CGRect(x: column.minX, y: y, width: column.width, height: height)
            if band == .inRange { inRange = rect }
            drawBand(band, rect, isThin: isThin, isPartial: day.isPartial, context)
        }
        return inRange
    }

    /// Heights of the bands, very low first. A band with any time gets at least 1.5 points, so that a short
    /// low still shows. The tallest band gives up the difference, so the column stays 100%.
    private func heights(_ day: DailyRange.Day, total: CGFloat) -> [CGFloat] {
        var heights = GlucoseBand.allCases.map { band -> CGFloat in
            let percent = day.report.bandPercent(band) ?? 0
            return percent > 0 ? max(1.5, CGFloat(percent) / 100 * total) : 0
        }
        if let tallest = heights.indices.max(by: { heights[$0] < heights[$1] }) {
            heights[tallest] += total - heights.reduce(0, +)
        }
        return heights
    }

    /// The look of `BandFill`. Where a pattern does not fit, in thin columns and low slices, a plain colour.
    private func drawBand(_ band: GlucoseBand, _ rect: CGRect, isThin: Bool, isPartial: Bool, _ context: GraphicsContext) {
        if isThin {
            context.fill(Path(rect), with: .color(DayFormat.plainColor(band, theme)))
            return
        }
        switch band {
        case .inRange:
            context.fill(Path(rect), with: .color(theme.range))
            guard rect.height > 1 else { return }
            context.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(theme.ink),
                           style: StrokeStyle(lineWidth: 1, dash: isPartial ? [3, 2] : []))
        case .veryLow, .low, .high, .veryHigh:
            let isLow = band < .inRange
            let color = isLow ? theme.low : theme.high
            guard rect.height >= 4 else {
                context.fill(Path(rect), with: .color(color))
                return
            }
            context.fill(Path(rect), with: .color(isLow ? theme.lowWash : theme.highWash))
            hatch(rect, color, spacing: band == .low || band == .high ? 5 : 2.5, rising: isLow, in: context)
        }
    }

    /// Time in range as a number, half way up the column. Where that is not in range, it moves to the part that is.
    private func drawNumber(_ percent: Double, column: CGRect, inRange: CGRect, slot: CGFloat, _ context: GraphicsContext) {
        let number = context.resolve(Text(String(format: "%.0f", percent)).font(.caption2.weight(.semibold))
            .monospacedDigit().foregroundStyle(theme.ink))
        let size = number.measure(in: column.size)
        guard size.width <= slot else { return }
        var center = CGPoint(x: column.midX, y: column.midY)
        let room = size.height / 2 + 1
        if inRange.height >= 2 * room {
            center.y = min(inRange.maxY - room, max(inRange.minY + room, center.y))
        } else {
            // Too little in range to hold the number: a plate keeps it readable on the hatching.
            let plate = CGRect(x: column.minX, y: center.y - room, width: column.width, height: 2 * room)
            context.fill(Path(plate), with: .color(theme.ground))
        }
        context.draw(number, at: center, anchor: .center)
    }

    private func hatch(_ rect: CGRect, _ color: Color, spacing: CGFloat, rising: Bool, in context: GraphicsContext) {
        var clipped = context
        clipped.clip(to: Path(rect))
        clipped.translateBy(x: rect.minX, y: rect.minY)
        clipped.stroke(Hatch.path(in: rect.size, spacing: spacing, rising: rising), with: .color(color), lineWidth: 1)
    }
}

private struct DaysLegend: View {
    let days: [DailyRange.Day]
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .footnote) private var bandWidth: CGFloat = 86

    var body: some View {
        let isThin = DayFormat.isThin(days.count)
        VStack(alignment: .leading, spacing: 4) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: bandWidth), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(GlucoseBand.allCases.reversed(), id: \.self) { band in
                    item(band.title) {
                        if isThin { DayFormat.plainColor(band, theme) } else { BandFill(band: band) }
                    }
                }
            }
            if days.contains(where: { $0.isPartial && $0.report.hasObservations }) {
                item("Part of a day, or low coverage") {
                    if isThin {
                        DayFormat.plainColor(.inRange, theme).opacity(0.55)
                    } else {
                        Rectangle().strokeBorder(theme.ink.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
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
        guard day.report.hasObservations else { return DayFormat.spokenBands(day) }
        return ([DayFormat.spokenBands(day)] + [note(day)].compactMap { $0 }).joined(separator: ", ")
    }
}

// MARK: - Formatting (display only)

private enum DayFormat {
    /// With more days the columns are too narrow for an outline and hatching.
    static let maximumOutlinedDays = 40
    static let maximumNumberedDays = 14

    static func isThin(_ count: Int) -> Bool { count > maximumOutlinedDays }

    /// Band colours without a pattern, for thin columns: pale for low and high, full for very low and very high.
    static func plainColor(_ band: GlucoseBand, _ theme: Theme) -> Color {
        switch band {
        case .veryLow: theme.low
        case .low: theme.low.opacity(0.45)
        case .inRange: theme.tight
        case .high: theme.high.opacity(0.45)
        case .veryHigh: theme.high
        }
    }

    static func spokenBands(_ day: DailyRange.Day) -> String {
        guard day.report.hasObservations else { return "No readings" }
        return GlucoseBand.allCases.map { "\($0.title) \(ReportFormat.percent(day.report.bandPercent($0)))" }.joined(separator: ", ")
    }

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
