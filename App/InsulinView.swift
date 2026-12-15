import AnalyticsCore
import Domain
import SwiftUI

/// Insulin (spec I01, I02; mock screen 6; ADR 0008). Every value comes from `InsulinReport` in
/// `AnalyticsCore`; this file only formats it. Amounts are reported by Loop or estimated from the
/// schedule, and never called confirmed. What is not known is said in words, never shown as 0.
struct InsulinView: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @State private var model = InsulinModel()
    @State private var showCustom = false
    @State private var customFirst = Calendar.current.date(byAdding: .day, value: -6, to: .now) ?? .now
    @State private var customLast = Date.now

    private var key: InsulinModel.Key {
        InsulinModel.Key(selection: model.selection, timeZone: TimeZone.current.identifier,
                         revision: store.reportLoader.revision, day: Calendar.current.startOfDay(for: .now),
                         scenario: store.isDemo ? store.scenario : nil,
                         weights: store.weights.entries(isDemo: store.isDemo))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    DemoBadge()
                    windowPicker
                    content
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .groundBackground()
            .navigationTitle("Insulin")
            .sheet(isPresented: $showCustom) {
                CustomWindowSheet(first: $customFirst, last: $customLast) {
                    model.selection = .custom(firstDay: customFirst, lastDay: max(customFirst, customLast))
                }
            }
        }
        .onAppear { store.weights.load() }
        .task(id: key) { model.update(loader: store.reportLoader, key: key) }
    }

    private enum Choice: Hashable {
        case days(Int)
        case custom
    }

    private var windowPicker: some View {
        let binding = Binding<Choice>(
            get: {
                if case .days(let n) = model.selection { return .days(n) }
                return .custom
            },
            set: { choice in
                switch choice {
                case .days(let n): model.selection = .days(n)
                case .custom: showCustom = true
                }
            }
        )
        return VStack(alignment: .leading, spacing: 6) {
            Picker("Insulin window", selection: binding) {
                ForEach(InsulinSelection.presets, id: \.self) { Text("\($0)d").tag(Choice.days($0)) }
                Text("Custom").tag(Choice.custom)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("insulinWindowPicker")
            if case .custom = model.selection {
                Button("Change days") { showCustom = true }.font(.footnote)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let r = model.result {
            InsulinBody(result: r, isComputing: model.isComputing)
        } else if let failure = model.failure {
            NoteView(kind: .error, systemImage: "exclamationmark.octagon", title: "Report unavailable", detail: failure)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Calculating the report…").foregroundStyle(theme.ink2)
            }
            .padding(.vertical, 24)
        }
    }
}

// MARK: - Body

private struct InsulinBody: View {
    let result: InsulinResult
    let isComputing: Bool
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme

    private var report: InsulinReport { result.report }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            average
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "Each day", caption: "units")
                InsulinDays(result: result)
            }
            BolusTable(report: report)
            evidence
            VStack(spacing: 0) {
                Hairline()
                DetailRow(title: "Scheduled vs reconstructed basal", id: "basalCompareRow") { BasalCompareView(result: result) }
                DetailRow(title: "Hourly insulin", id: "insulinHourlyRow") { InsulinHourlyView(result: result) }
                DetailRow(title: "Units per kg per day", value: weightValue, id: "weightRow") { WeightView(result: result) }
                DetailRow(title: "Data check", id: "dataCheckRow") { DataCheckView(interval: result.interval) }
                DetailRow(title: "Definitions and method", value: "v\(InsulinReport.metricVersion)", id: "insulinDefinitionsRow") {
                    InsulinDefinitionsView()
                }
            }
            Text("Partial reporting: Loop's uploads do not prove delivery, and insulin that was never uploaded cannot be seen. Descriptive only, not dosing advice.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)
        }
    }

    private var weightValue: String {
        if store.weights.entries(isDemo: store.isDemo).isEmpty { return "Add weight" }
        return InsulinFormat.perKilogram(report.averageUnitsPerKilogram)
    }

    private var average: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(InsulinFormat.units(report.averageTotal))
                    .font(.system(size: 56, weight: .ultraLight))
                    .monospacedDigit()
                    .foregroundStyle(theme.ink)
                Text("U per day").font(.subheadline).foregroundStyle(theme.ink2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Average daily insulin")
            .accessibilityValue(report.averageTotal.map { "\(InsulinFormat.units($0)) units per day" } ?? "unavailable")
            .accessibilityIdentifier("insulinAverage")
            Text(averageNote)
                .font(.footnote)
                .foregroundStyle(theme.ink2)
            RuledStrip(cells: [
                StripCell(label: "Basal", value: InsulinFormat.units(report.averageBasal),
                          unit: unit(report.averageBasal, report.basalSharePercent),
                          note: report.averageBasal == nil ? "unavailable" : "reconstructed estimate"),
                StripCell(label: "Bolus", value: InsulinFormat.units(report.averageBolus),
                          unit: unit(report.averageBolus, report.bolusSharePercent),
                          note: report.averageBolus == nil ? "unavailable" : "reported by Loop"),
            ])
            if isComputing { Text("Updating…").font(.footnote).foregroundStyle(theme.ink2) }
        }
    }

    private func unit(_ value: Double?, _ share: Double?) -> String? {
        guard value != nil else { return nil }
        return share.map { "U · " + String(format: "%.0f%%", $0) } ?? "U"
    }

    private var averageNote: String {
        let window = InsulinFormat.window(result)
        let n = report.completeDayCount
        if n == 0 {
            return report.period.hasEvidence
                ? "Unavailable: no complete day in \(window). Each day below shows its known part."
                : "Unavailable: no usable insulin data for \(window)."
        }
        let left = report.days.count - n
        let rest = left == 0 ? "" : " \(left) incomplete \(left == 1 ? "day is" : "days are") left out."
        return "Average over \(n) complete \(n == 1 ? "day" : "days"), \(window).\(rest)"
    }

    private var evidenceCells: [StripCell] {
        let p = report.period
        let basalKnown = p.knownBasalTime > 0
        return [
            StripCell(label: "Basal known", value: ReportFormat.percent(p.basalCoveragePercent), note: "of time"),
            StripCell(label: "Estimated", value: ReportFormat.percent(p.basalEstimatedTimePercent), note: "of time, from the schedule"),
            StripCell(label: "Suspended", value: basalKnown ? ReportFormat.duration(p.suspendedTime) : "—",
                      note: basalKnown ? "as reported" : "unavailable"),
            StripCell(label: "Carbs logged", value: p.carbEntries > 0 ? LiveFormat.grams(p.carbGrams) : "—",
                      unit: p.carbEntries > 0 ? "g" : nil,
                      note: p.carbEntries > 0 ? "\(p.carbEntries) \(p.carbEntries == 1 ? "entry" : "entries")" : "none reported"),
        ]
    }

    private var evidence: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Evidence", caption: "whole window")
            RuledStrip(cells: evidenceCells, perRow: 2)
            if let percent = report.bolusAmountPercent, report.period.unquantifiedBoluses > 0 {
                Text("\(ReportFormat.percent(percent)) of bolus records have an amount.")
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
            }
            Text("Recommended insulin and insulin on board are never counted. Where Loop reported no temp basal, the profile's schedule is an estimate.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)
        }
    }
}

// MARK: - Day tiles

/// The four parts of a day, each with its own pattern. Colour never carries the meaning alone.
enum InsulinPart: CaseIterable {
    case basal, automatic, manual, unknown

    var title: String {
        switch self {
        case .basal: "Basal"
        case .automatic: "Automatic bolus"
        case .manual: "Manual bolus"
        case .unknown: "Bolus, unknown type"
        }
    }

    func units(_ t: InsulinTally) -> Double {
        switch self {
        case .basal: t.basalUnits
        case .automatic: t.bolus(.automatic).units
        case .manual: t.bolus(.manual).units
        case .unknown: t.bolus(.unknown).units
        }
    }
}

struct InsulinFill: View {
    let part: InsulinPart
    @Environment(\.theme) private var theme

    var body: some View {
        switch part {
        case .basal: theme.ink
        case .automatic: theme.plate.overlay(Hatch(color: theme.ink2, spacing: 2.5))
        case .manual: theme.plate
        case .unknown: theme.plate.overlay(Hatch(color: theme.ink2, spacing: 5, rising: false))
        }
    }
}

private struct InsulinDays: View {
    let result: InsulinResult
    @State private var selected: Date?
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var days: [InsulinReport.Day] { result.report.days }

    var body: some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? 2 : 7
        let rows = Array(stride(from: 0, to: days.count, by: columns))
        let highest = max(1, days.compactMap(\.knownSubtotal).max() ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            // Not a lazy grid: at the largest text its changing height made the screen jump back.
            VStack(spacing: 0) {
                ForEach(rows, id: \.self) { row in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<columns, id: \.self) { column in
                            if row + column < days.count {
                                tile(days[row + column], highest: highest)
                            } else {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                            }
                        }
                    }
                }
            }
            .overlay(alignment: .top) { Hairline() }
            .overlay(alignment: .leading) { Hairline(axis: .vertical) }

            if let day = days.first(where: { $0.id == selected }) {
                DayDetail(day: day, isToday: isToday(day), timeZone: result.timeZone)
            } else {
                Text("Tap a day for its amounts.").font(.footnote).foregroundStyle(theme.ink2)
            }
            legend
            ForEach(notes, id: \.self) { note in
                Text(note).font(.footnote).foregroundStyle(theme.ink2)
            }
        }
    }

    private func tile(_ day: InsulinReport.Day, highest: Double) -> some View {
        Button {
            selected = selected == day.id ? nil : day.id
        } label: {
            DayTile(day: day, highest: highest, isSelected: selected == day.id, isToday: isToday(day), timeZone: result.timeZone)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(InsulinFormat.day(day.interval.start, result.timeZone))
        .accessibilityValue(InsulinFormat.spoken(day, isToday: isToday(day)))
        .accessibilityAddTraits(selected == day.id ? .isSelected : [])
    }

    private func isToday(_ day: InsulinReport.Day) -> Bool {
        ReportModel.calendar(result.timeZone).isDateInToday(day.interval.start)
    }

    private var legend: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(InsulinPart.allCases, id: \.self) { legendItem($0) }
                    knownPartItem
                }
            } else {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 4) {
                    GridRow { legendItem(.basal); legendItem(.automatic) }
                    GridRow { legendItem(.manual); legendItem(.unknown) }
                    GridRow { knownPartItem }
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(theme.ink2)
        .accessibilityHidden(true)
    }

    private func legendItem(_ part: InsulinPart) -> some View {
        HStack(spacing: 6) {
            InsulinFill(part: part).frame(width: 14, height: 14).border(theme.ink2, width: 1)
            Text(part.title)
        }
    }

    private var knownPartItem: some View {
        HStack(spacing: 6) {
            Rectangle().strokeBorder(theme.ink2, style: StrokeStyle(lineWidth: 1, dash: [3, 2])).frame(width: 14, height: 14)
            Text("Known part only")
        }
    }

    /// The newest incomplete days except today, with the reason.
    private var notes: [String] {
        let incomplete = days.filter { !$0.isComplete && !isToday($0) }
        guard result.report.period.hasEvidence else { return [] }
        var lines = incomplete.suffix(3).reversed().map { day in
            "\(InsulinFormat.day(day.interval.start, result.timeZone)): \(InsulinFormat.reasons(day, isToday: false)). Only the known part is shown."
        }
        if incomplete.count > 3 {
            lines.append("\(incomplete.count - 3) more incomplete. Tap a day for the reason.")
        }
        return lines
    }
}

private struct DayTile: View {
    let day: InsulinReport.Day
    let highest: Double
    let isSelected: Bool
    let isToday: Bool
    let timeZone: TimeZone
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .caption2) private var barHeight: CGFloat = 34

    private var caption: String {
        if day.isComplete { return " " }
        if day.knownSubtotal == nil { return "unknown" }
        return isToday ? "so far" : "known"
    }

    private var background: Color {
        if isSelected { return theme.tight }
        return isToday ? theme.range : .clear
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(InsulinFormat.day(day.interval.start, timeZone))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(theme.ink2)
            Text(InsulinFormat.units(day.knownSubtotal))
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(day.isComplete ? theme.ink : theme.ink2)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(theme.ink2)
            bar
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
        .overlay(alignment: .trailing) { Hairline(axis: .vertical) }
        .overlay(alignment: .bottom) { Hairline() }
        .contentShape(Rectangle())
    }

    /// Stacked from the bottom: basal, automatic, manual, unknown. Every day has the same scale.
    private var bar: some View {
        let total = day.knownSubtotal ?? 0
        let height = barHeight * CGFloat(total / highest)
        return ZStack(alignment: .bottom) {
            Color.clear
            if day.knownSubtotal == nil {
                MissingHatch()
            } else if total > 0 {
                VStack(spacing: 0) {
                    ForEach(InsulinPart.allCases.reversed(), id: \.self) { part in
                        let units = part.units(day.tally)
                        if units > 0 {
                            InsulinFill(part: part)
                                .frame(height: height * CGFloat(units / total))
                                .overlay(alignment: .top) { theme.ink2.frame(height: 0.5) }
                        }
                    }
                }
                .overlay(Rectangle().strokeBorder(theme.ink2, style: StrokeStyle(lineWidth: 1, dash: day.isComplete ? [] : [3, 2])))
            }
        }
        .frame(height: barHeight)
    }
}

/// The amounts of the selected day.
private struct DayDetail: View {
    let day: InsulinReport.Day
    let isToday: Bool
    let timeZone: TimeZone
    @Environment(\.theme) private var theme

    private var amounts: String {
        let t = day.tally
        let carbs = t.carbEntries > 0 ? "\(LiveFormat.grams(t.carbGrams)) g" : "none reported"
        return [
            "Basal \(InsulinFormat.units(t.basalUnits)) U, of which \(InsulinFormat.units(t.basalEstimated)) estimated",
            "automatic \(InsulinFormat.units(t.bolus(.automatic).units)) U",
            "manual \(InsulinFormat.units(t.bolus(.manual).units)) U",
            "unknown type \(InsulinFormat.units(t.bolus(.unknown).units)) U",
            "carbs \(carbs)",
        ].joined(separator: ", ") + "."
    }

    private var title: String {
        let name = InsulinFormat.day(day.interval.start, timeZone)
        guard let known = day.knownSubtotal else { return "\(name): unknown" }
        return "\(name): \(InsulinFormat.units(known)) U" + (day.isComplete ? "" : " known")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
            if day.tally.hasEvidence { Text(amounts) }
            if !day.isComplete { Text("Incomplete: \(InsulinFormat.reasons(day, isToday: isToday)).") }
        }
        .font(.footnote)
        .foregroundStyle(theme.ink2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("insulinDayDetail")
    }
}

// MARK: - Bolus table

private struct BolusTable: View {
    let report: InsulinReport
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private struct Row: Identifiable {
        let name: String
        let count: String
        var total = "—"
        var perDay = "—"
        var mean = "—"
        var id: String { name }
    }

    private var rows: [Row] {
        var rows: [Row] = [BolusKind.automatic, .manual, .unknown].map { kind in
            let b = report.period.bolus(kind)
            var row = Row(name: kind == .unknown ? "Unknown type" : kind.title, count: "\(b.count)")
            if b.count > 0 {
                row.total = InsulinFormat.units(b.units)
                row.perDay = InsulinFormat.units(report.averageBolus(kind))
                row.mean = b.mean.map { String(format: "%.2f", $0) } ?? "—"
            }
            return row
        }
        if report.period.unquantifiedBoluses > 0 {
            rows.append(Row(name: "Amount unknown", count: "\(report.period.unquantifiedBoluses)"))
        }
        return rows
    }

    private var note: String {
        var text = "Units. Count, total and mean use the whole window; per day uses complete days only."
        let early = report.period.stoppedEarly
        if early > 0 {
            text += " \(early) \(early == 1 ? "bolus" : "boluses") stopped early: the smaller amount Loop reported is counted."
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Boluses", caption: "reported by Loop")
            VStack(spacing: 0) {
                if !dynamicTypeSize.isAccessibilitySize {
                    line("", "Count", "Total", "Per day", "Mean").plateLabel().padding(.vertical, 6).accessibilityHidden(true)
                }
                Hairline()
                ForEach(rows) { row in
                    rowView(row)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(theme.ink)
                        .padding(.vertical, 8)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.name)
                        .accessibilityValue("count \(row.count), total \(row.total), per day \(row.perDay), mean \(row.mean)")
                    Hairline()
                }
            }
            Text(note).font(.footnote).foregroundStyle(theme.ink2)
        }
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading) {
                Text(row.name).fontWeight(.semibold)
                Text("Count \(row.count), total \(row.total), per day \(row.perDay), mean \(row.mean)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            line(row.name, row.count, row.total, row.perDay, row.mean)
        }
    }

    private func line(_ name: String, _ count: String, _ total: String, _ perDay: String, _ mean: String) -> some View {
        HStack(spacing: 4) {
            Text(name).frame(maxWidth: .infinity, alignment: .leading)
            Text(count).frame(width: 50, alignment: .trailing)
            Text(total).frame(width: 56, alignment: .trailing)
            Text(perDay).frame(width: 64, alignment: .trailing)
            Text(mean).frame(width: 48, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

// MARK: - Formatting (display only)

enum InsulinFormat {
    static func units(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "—" }

    static func perKilogram(_ v: Double?) -> String { v.map { String(format: "%.2f U/kg", $0) } ?? "—" }

    static func day(_ date: Date, _ timeZone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// "1 Dec to 14 Dec". The end is excluded, so the last day is that of the last included instant.
    static func window(_ r: InsulinResult) -> String {
        let first = day(r.interval.start, r.timeZone), last = day(r.interval.end.addingTimeInterval(-1), r.timeZone)
        return first == last ? first : "\(first) to \(last)"
    }

    static func reasons(_ d: InsulinReport.Day, isToday: Bool) -> String {
        let words: [String] = d.incomplete.map { reason in
            switch reason {
            case .partialDay: return isToday ? "the day has not ended" : "only part of the day is in the window"
            case .notDownloaded: return isToday ? "the latest data is still to come" : "treatments are not fully downloaded"
            case .basalUnknown(let seconds): return "basal unknown for \(ReportFormat.duration(seconds))"
            case .bolusAmountUnknown(let n): return "\(n) \(n == 1 ? "bolus" : "boluses") without an amount"
            }
        }
        return words.joined(separator: ", ")
    }

    static func spoken(_ d: InsulinReport.Day, isToday: Bool) -> String {
        guard let known = d.knownSubtotal else { return "Unknown: \(reasons(d, isToday: isToday))" }
        let parts = InsulinPart.allCases.map { "\($0.title) \(units($0.units(d.tally)))" }.joined(separator: ", ")
        if d.isComplete { return "\(units(known)) units. \(parts)" }
        return "Known part \(units(known)) units. \(parts). Incomplete: \(reasons(d, isToday: isToday))"
    }
}
