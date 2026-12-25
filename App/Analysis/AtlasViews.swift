import AnalyticsCore
import Charts
import Domain
import SwiftUI

/// Atlas: whole days compared with each other (ADR 0014). It says which days were alike, never why, and it
/// predicts nothing. Every value comes from `AtlasReport`.
struct AtlasView: View {
    @State private var result: AtlasResult?
    @State private var hasFailed = false
    @State private var selected: Date?
    @State private var lens: AtlasLens = .all
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme

    var body: some View {
        AnalysisScreen(title: "Atlas", note: "Whole days of the last \(AnalysisModel.atlasDays), compared by glucose, insulin and carbs. Today joins when it is over.") {
            if let result {
                content(result)
            } else if hasFailed {
                NoteView(kind: .error, systemImage: "exclamationmark.octagon", title: "Atlas unavailable", detail: "Could not read the saved data.")
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Comparing days…").foregroundStyle(theme.ink2)
                }
                .padding(.vertical, 24)
            }
        }
        .task { await load() }
    }

    private func load() async {
        // Coming back from the closest days does not calculate again.
        guard result == nil else { return }
        let loader = store.reportLoader
        let work = Task.detached(priority: .userInitiated) {
            try AnalysisModel.atlas(loader: loader, timeZone: .current, now: Date())
        }
        let outcome = await withTaskCancellationHandler {
            await work.result
        } onCancel: {
            work.cancel()
        }
        guard !Task.isCancelled else { return }
        switch outcome {
        case .success(let r):
            result = r
            selected = r.report.entries.last?.id
            hasFailed = false
        case .failure:
            hasFailed = true
        }
    }

    @ViewBuilder
    private func content(_ r: AtlasResult) -> some View {
        let entries = r.report.entries
        if entries.isEmpty {
            UnavailableNote(title: "No days to compare", detail: "A day needs glucose for at least \(Int(AtlasReport.minimumCoveragePercent))% of its time.")
        } else {
            if let map = r.report.map {
                AtlasMapView(entries: entries, map: map, lens: lens, timeZone: r.timeZone, selected: $selected)
                Picker("Show on the map", selection: $lens) {
                    ForEach(AtlasLens.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("atlasLens")
                Footnote(lens.note(entries))
            } else {
                UnavailableNote(title: "Still learning", detail: "\(AnalysisFormat.count(entries.count, "day", "days")) so far. The map needs \(AtlasReport.minimumDaysForMap) days, and closest days need \(AtlasReport.minimumDaysForClosest).")
            }
            if let index = entries.firstIndex(where: { $0.id == selected }) {
                AtlasDaySection(entries: entries, index: index, timeZone: r.timeZone, selected: $selected)
            }
            Footnote("\(AnalysisFormat.count(entries.count, "day", "days")) compared" + (r.report.leftOutCount > 0 ? ", \(r.report.leftOutCount) left out with too few readings" : "")
                     + ". Insulin is partial: as reported by Loop or estimated from the schedule. Alike days are a description. They do not say what caused something or what will happen.")
        }
    }
}

// MARK: - Map

enum AtlasLens: String, CaseIterable, Identifiable {
    case all, lows, weekends, recent

    static let recentDays = 14
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .lows: "Night lows"
        case .weekends: "Weekends"
        case .recent: "Last \(Self.recentDays)"
        }
    }

    func includes(_ entry: AtlasEntry, at index: Int, of count: Int) -> Bool {
        switch self {
        case .all: true
        case .lows: entry.day.nightAfter?.wasLow == true
        case .weekends: entry.day.isWeekend
        case .recent: index >= count - Self.recentDays
        }
    }

    func note(_ entries: [AtlasEntry]) -> String {
        let shown = entries.enumerated().filter { includes($0.element, at: $0.offset, of: entries.count) }.count
        switch self {
        case .all:
            let odd = entries.filter { $0.isUnlikeOthers }.count
            let oddText = odd > 0 ? " \(AnalysisFormat.count(odd, "day is", "days are")) unlike the others (open marks)." : ""
            return "Days close together were alike. The lines mark where many days lie. Left, right, up and down have no meaning." + oddText
        case .lows:
            let unknown = entries.filter { $0.day.nightAfter == nil }.count
            let unknownText = unknown > 0 ? " For \(unknown) the night is not known." : ""
            return "Triangles: \(shown) of \(entries.count) days were followed by a low between 00:00 and 06:00." + unknownText
        case .weekends:
            return "Large marks: \(shown) of \(entries.count) days are a Saturday or Sunday."
        case .recent:
            return "Large marks: the last \(shown) compared days."
        }
    }
}

private struct AtlasMapView: View {
    let entries: [AtlasEntry]
    let map: AtlasMap
    let lens: AtlasLens
    let timeZone: TimeZone
    @Binding var selected: Date?
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            Canvas { context, size in draw(context, size) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { select(at: $0.location, side: side) })
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel("Map of days")
        .accessibilityValue(spoken)
        .accessibilityHint("Swipe up or down to change the day.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("atlasMap")
    }

    private var spoken: String {
        let day = entries.first { $0.id == selected }.map { "Selected: \(AnalysisFormat.day($0.id, timeZone))" } ?? "No day selected"
        return "\(entries.count) days. \(day)."
    }

    private func step(_ by: Int) {
        guard let i = entries.firstIndex(where: { $0.id == selected }), entries.indices.contains(i + by) else { return }
        selected = entries[i + by].id
    }

    private func select(at location: CGPoint, side: CGFloat) {
        guard side > 0 else { return }
        func distance(_ e: AtlasEntry) -> CGFloat {
            guard let p = e.position else { return .infinity }
            return hypot(CGFloat(p.x) * side - location.x, CGFloat(p.y) * side - location.y)
        }
        guard let nearest = entries.min(by: { distance($0) < distance($1) }), distance(nearest) <= 44 else { return }
        selected = nearest.id
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let side = min(size.width, size.height)
        func place(_ p: AtlasPoint) -> CGPoint { CGPoint(x: p.x * side, y: p.y * side) }
        for contour in map.contours {
            var path = Path()
            for s in contour.segments {
                path.move(to: place(s.from))
                path.addLine(to: place(s.to))
            }
            context.stroke(path, with: .color(theme.accent.opacity(0.35 + 0.45 * contour.level)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        }
        // Days outside the lens first, so that they never cover the others.
        for isShown in [false, true] {
            for (i, e) in entries.enumerated() where lens.includes(e, at: i, of: entries.count) == isShown {
                guard let p = e.position else { continue }
                mark(e, at: place(p), isShown: isShown, in: context)
            }
        }
        if let p = entries.first(where: { $0.id == selected })?.position {
            // An open ring, like the one of the logo.
            let ring = Path { $0.addArc(center: place(p), radius: 10, startAngle: .degrees(235), endAngle: .degrees(185), clockwise: false) }
            context.stroke(ring, with: .color(theme.ink), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        }
    }

    private func mark(_ e: AtlasEntry, at c: CGPoint, isShown: Bool, in context: GraphicsContext) {
        func circle(_ radius: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)) }
        guard isShown else {
            context.fill(circle(2.2), with: .color(theme.ink2.opacity(0.5)))
            return
        }
        if lens == .lows {
            let triangle = Path { p in
                p.move(to: CGPoint(x: c.x - 5.5, y: c.y - 4))
                p.addLine(to: CGPoint(x: c.x + 5.5, y: c.y - 4))
                p.addLine(to: CGPoint(x: c.x, y: c.y + 5.5))
                p.closeSubpath()
            }
            context.fill(triangle, with: .color(theme.low))
        } else if lens == .all, e.isUnlikeOthers {
            context.fill(circle(3.6), with: .color(theme.ground))
            context.stroke(circle(3.6), with: .color(theme.ink), lineWidth: 1.4)
        } else {
            context.fill(circle(3.6), with: .color(theme.ink))
        }
    }
}

// MARK: - One day

private struct AtlasDaySection: View {
    let entries: [AtlasEntry]
    let index: Int
    let timeZone: TimeZone
    @Binding var selected: Date?
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var entry: AtlasEntry { entries[index] }
    private var matches: [AtlasEntry] { entry.closest.compactMap { m in entries.first { $0.id == m.id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AnalysisFormat.day(entry.id, timeZone)).font(.title3.weight(.semibold)).foregroundStyle(theme.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("atlasDay")
                    if entry.isUnlikeOthers { Footnote("Unlike the other days") }
                }
                Spacer(minLength: 0)
                stepButton("chevron.left", "Day before", -1, id: "atlasPrevious")
                stepButton("chevron.right", "Day after", 1, id: "atlasNext")
            }
            AtlasChart(lines: [AtlasLine(entry: entry, style: 0)], showsNight: false, unit: store.unit)
            ValueTable(headers: ["This day"], rows: AtlasFormat.rows(entry.day, store.unit), columnWidth: 130)
            // Noon of the day: replay opens the day, near its middle.
            ReplayLinkRow(at: entry.id.addingTimeInterval(12 * 3600), title: "Loop cycles of this day", id: "atlasReplayRow")
            if !matches.isEmpty {
                VStack(spacing: 0) {
                    Hairline()
                    DetailRow(title: "Closest days", value: dynamicTypeSize.isAccessibilitySize ? nil : matches.map { AtlasFormat.shortDay($0.id, timeZone) }.joined(separator: ", "), id: "atlasClosestRow") {
                        AtlasClosestView(entry: entry, matches: matches, timeZone: timeZone)
                    }
                }
            }
        }
    }

    private func stepButton(_ image: String, _ label: String, _ by: Int, id: String) -> some View {
        StepButton(systemImage: image, label: label, isPossible: entries.indices.contains(index + by), id: id) {
            if entries.indices.contains(index + by) { selected = entries[index + by].id }
        }
    }
}

// MARK: - Closest days

struct AtlasClosestView: View {
    let entry: AtlasEntry
    /// Most alike first, in the order of `entry.closest`.
    let matches: [AtlasEntry]
    let timeZone: TimeZone
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var lines: [AtlasLine] {
        [AtlasLine(entry: entry, style: 0)] + matches.enumerated().map { AtlasLine(entry: $0.element, style: $0.offset + 1) }
    }

    var body: some View {
        AnalysisScreen(title: "Closest days", note: "The days most like \(AnalysisFormat.day(entry.id, timeZone)), each with the night after. This is what happened then, not a forecast.") {
            if entry.isUnlikeOthers { Footnote("This day is unlike the others. Even its closest days differ more than usual.") }
            AtlasChart(lines: lines, showsNight: true, unit: store.unit)
            Footnote("Right of the upright line: the night after.")
            VStack(spacing: 0) {
                Hairline()
                ForEach(lines) { line in
                    row(line)
                    Hairline()
                }
            }
            .accessibilityIdentifier("atlasClosestList")
            Footnote("Average difference: \(store.unit.symbol) between the two glucose lines. A pattern may be up to an hour earlier or later. The order also uses insulin above the schedule and logged carbs, by hour.")
            SectionTitle(title: "Side by side")
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 4) {
                    Text(AnalysisFormat.day(line.id, timeZone)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                    ValueTable(headers: ["Value"], rows: AtlasFormat.rows(line.entry.day, store.unit), columnWidth: 130)
                }
                .padding(.top, 6)
            }
            Footnote("Insulin is partial: as reported by Loop or estimated from the schedule.")
        }
    }

    private func row(_ line: AtlasLine) -> some View {
        let difference = entry.closest.first { $0.id == line.id }.map { GlucoseValue(mgdL: $0.glucoseDifferenceMgdL).formatted(in: store.unit) }
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            AtlasLineSample(style: line.style)
            VStack(alignment: .leading, spacing: 2) {
                Text(AnalysisFormat.day(line.id, timeZone)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                Text(AtlasFormat.night(line.entry.day.nightAfter, store.unit)).font(.footnote).foregroundStyle(theme.ink2)
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(difference.map { "\($0) apart" } ?? "This day").font(.footnote.monospacedDigit()).foregroundStyle(theme.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Chart

struct AtlasLine: Identifiable {
    let entry: AtlasEntry
    /// 0 is the chosen day. 1 to 3 are the days most like it, told apart by their dashes and, with colour charts, their colours.
    let style: Int
    var id: Date { entry.id }

    /// Thicker lines and longer dashes with colour charts: a thin line shows its colour badly (ADR 0020).
    static func stroke(_ style: Int, isColour: Bool) -> StrokeStyle {
        let dashes: [[CGFloat]] = isColour ? [[], [], [8, 4], [2, 4.5]] : [[], [], [6, 4], [1.5, 4]]
        return StrokeStyle(lineWidth: style == 0 ? 2.4 : isColour ? 2 : 1.5, lineCap: .round, lineJoin: .round, dash: dashes[min(style, 3)])
    }
}

private struct AtlasLineSample: View {
    let style: Int
    @Environment(\.theme) private var theme

    var body: some View {
        Canvas { context, size in
            let path = Path {
                $0.move(to: CGPoint(x: 2, y: size.height / 2))
                $0.addLine(to: CGPoint(x: size.width - 2, y: size.height / 2))
            }
            context.stroke(path, with: .color(theme.dayLine(style)), style: AtlasLine.stroke(style, isColour: theme.hasColourCharts))
        }
        .frame(width: 34, height: 12)
        .accessibilityHidden(true)
    }
}

/// Half-hour means of one or more days on one clock axis, with the night after when asked.
private struct AtlasChart: View {
    let lines: [AtlasLine]
    let showsNight: Bool
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme
    private var ranges = StoredRanges()

    init(lines: [AtlasLine], showsNight: Bool, unit: GlucoseUnit) {
        self.lines = lines
        self.showsNight = showsNight
        self.unit = unit
    }

    private struct Point: Identifiable {
        let id: Int
        let series: String
        let style: Int
        let minute: Double
        let mgdL: Double
    }

    /// One run per stretch without a gap. The chosen day comes last, so it is drawn on top.
    private var points: [Point] {
        var out: [Point] = []
        for line in lines.sorted(by: { $0.style > $1.style }) {
            let values = line.entry.day.glucoseMgdL + (showsNight ? line.entry.day.nightAfterMgdL : [])
            var run = 0
            for (slot, value) in values.enumerated() {
                guard let value else {
                    run += 1
                    continue
                }
                out.append(Point(id: out.count, series: "\(line.style)-\(run)", style: line.style,
                                 minute: (Double(slot) + 0.5) * Double(AtlasReport.slotMinutes), mgdL: value))
            }
        }
        return out
    }

    var body: some View {
        let points = self.points
        let inRange = ranges.inRange
        let end = showsNight ? 1800.0 : 1440.0
        Chart {
            RectangleMark(xStart: .value("Start", 0.0), xEnd: .value("End", end),
                          yStart: .value("Range low", inRange.lower.value(in: unit)), yEnd: .value("Range high", inRange.upper.value(in: unit)))
                .foregroundStyle(theme.range)
            if showsNight {
                RuleMark(x: .value("Midnight", 1440.0))
                    .foregroundStyle(theme.ink2)
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            ForEach(points) { p in
                LineMark(x: .value("Time", p.minute), y: .value("Glucose", GlucoseValue(mgdL: p.mgdL).value(in: unit)), series: .value("Day", p.series))
                    .foregroundStyle(theme.dayLine(p.style))
                    .lineStyle(AtlasLine.stroke(p.style, isColour: theme.hasColourCharts))
            }
        }
        .chartXScale(domain: 0...end)
        .chartYScale(domain: ReportFormat.yDomain(points.map { $0.mgdL }, unit: unit))
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0.0, through: end, by: 360))) { value in
                AxisGridLine().foregroundStyle(theme.hair)
                AxisValueLabel { Text(String(format: "%02d", Int((value.as(Double.self) ?? 0) / 60) % 24)) }
                    .foregroundStyle(theme.ink2)
            }
        }
        .chartYAxis { ReportFormat.glucoseAxis(theme, unit: unit) }
        // Larger axis labels would cover each other. The values are in the lists below.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: showsNight ? 250 : 150)
        .accessibilityElement()
        .accessibilityLabel(showsNight ? "Glucose of these days and the nights after" : "Glucose of this day")
        .accessibilityValue("Half-hour averages. Your range \(inRange.label(in: unit)) \(unit.symbol) is shaded. The values are in the list below.")
    }
}

// MARK: - Formatting (display only)

enum AtlasFormat {
    static func shortDay(_ date: Date, _ timeZone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func night(_ night: AtlasDay.Night?, _ unit: GlucoseUnit) -> String {
        guard let night else { return "Night after: not known" }
        let lowest = GlucoseValue(mgdL: night.lowestMgdL).formatted(in: unit)
        return night.wasLow ? "Night after: low, down to \(lowest)" : "Night after: no low, lowest \(lowest)"
    }

    static func rows(_ day: AtlasDay, _ unit: GlucoseUnit) -> [ValueTable.Row] {
        let night = day.nightAfter.map { "\(GlucoseValue(mgdL: $0.lowestMgdL).formatted(in: unit))\($0.wasLow ? " ↓ low" : "")" }
        return [
            .init(name: "Mean glucose, \(unit.symbol)", values: [AnalysisFormat.glucose(day.meanMgdL, unit)]),
            .init(name: "In range \(GlucoseBand.inRange.rangeLabel(in: unit))", values: [ReportFormat.percent(day.inRangePercent)]),
            .init(name: "Insulin above schedule", values: [AnalysisFormat.signed(day.insulinByHour?.last, decimals: 1, suffix: " U")]),
            .init(name: "Carbs logged", values: [day.carbsByHour?.last.map { "\(LiveFormat.grams($0.rounded())) g" } ?? "—"]),
            .init(name: "Lowest, night after", values: [night ?? "—"]),
        ]
    }
}
