import AnalyticsCore
import Domain
import SwiftUI

/// The user's time windows, each with its time in range and what repeated (spec A01).
struct WindowsSection: View {
    let reports: [TimeWindowReport]
    let result: AnalysisResult
    let settings: AnalysisSettings
    @Environment(LiveData.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Time windows", caption: "finished windows only")
            VStack(spacing: 0) {
                Hairline()
                ForEach(reports) { report in
                    NavigationLink {
                        WindowDetailView(report: report, timeZone: result.timeZone)
                    } label: {
                        WindowRow(report: report, unit: store.unit)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("window-\(report.window.name)")
                    Hairline()
                }
                DetailRow(title: "Edit windows", value: "\(settings.windows.count)", id: "editWindowsRow") { WindowsEditor(settings: settings) }
            }
            if reports.isEmpty { Footnote("No windows. Add one under Edit windows.") }
        }
    }
}

private struct WindowRow: View {
    let report: TimeWindowReport
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var inRange: String {
        guard report.glucose.hasObservations else { return "No readings" }
        return "\(ReportFormat.percent(report.glucose.inRange?.percent)) in range"
    }

    private var episodes: String? {
        let n = report.observedOccurrences.count
        guard n > 0 else { return nil }
        return "Low in \(report.occurrencesWithLow) and high in \(report.occurrencesWithHigh) of \(n)"
    }

    private var coverage: String? {
        guard report.glucose.hasObservations, report.glucose.isLowConfidence else { return nil }
        return "Low coverage: \(ReportFormat.percent(report.glucose.coveragePercent))"
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                layout {
                    Text(report.window.name).font(.body.weight(.semibold)).foregroundStyle(theme.ink)
                    Text("\(report.window.timeLabel), \(AnalysisFormat.weekdays(report.window.weekdays))")
                        .font(.footnote).foregroundStyle(theme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if report.glucose.hasObservations {
                    BandBar(percent: { report.glucose.bandPercent($0) }, height: 12)
                } else {
                    MissingHatch().frame(height: 12)
                }
                Text([inRange, episodes].compactMap { $0 }.joined(separator: ". "))
                    .font(.footnote).monospacedDigit().foregroundStyle(theme.ink2)
                if let coverage {
                    Label(coverage, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(theme.ink2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.ink2).accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

struct WindowDetailView: View {
    let report: TimeWindowReport
    let timeZone: TimeZone
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme

    private var unit: GlucoseUnit { store.unit }

    private var glucoseCells: [StripCell] {
        let g = report.glucose
        return Array(ReportFormat.statsCells(g, unit: unit).prefix(3))
            + [StripCell(label: "Coverage", value: ReportFormat.percent(g.coveragePercent), note: g.isLowConfidence ? "low" : nil)]
    }

    private var patternCells: [StripCell] {
        let n = report.observedOccurrences.count
        let of = "of \(n) windows"
        return [
            StripCell(label: "With a low", value: n > 0 ? "\(report.occurrencesWithLow)" : "—", note: n > 0 ? of : "unavailable"),
            StripCell(label: "With a high", value: n > 0 ? "\(report.occurrencesWithHigh)" : "—", note: n > 0 ? of : "unavailable"),
            StripCell(label: "Median change", value: AnalysisFormat.signed(report.medianDriftMgdL, unit),
                      note: report.driftCount > 0 ? "\(unit.symbol), \(report.driftCount) windows" : "unavailable"),
        ]
    }

    private var insulinCells: [StripCell] {
        let t = report.insulin
        let known = t.knownBasalTime > 0
        let automatic = t.bolus(.automatic), manual = t.bolus(.manual)
        return [
            StripCell(label: "Basal known", value: ReportFormat.percent(t.basalCoveragePercent), note: "of time"),
            StripCell(label: "Suspended", value: known ? ReportFormat.duration(t.suspendedTime) : "—", note: known ? "as reported" : "unavailable"),
            StripCell(label: "Automatic", value: "\(automatic.count)", unit: "boluses",
                      note: automatic.count > 0 ? "\(InsulinFormat.units(automatic.units)) U" : "none reported"),
            StripCell(label: "Manual", value: "\(manual.count)", unit: "boluses",
                      note: manual.count > 0 ? "\(report.manualBolusesWithoutCarbs) without carbs logged" : "none reported"),
            StripCell(label: "Carbs logged", value: t.carbEntries > 0 ? LiveFormat.grams(t.carbGrams) : "—", unit: t.carbEntries > 0 ? "g" : nil,
                      note: t.carbEntries > 0 ? AnalysisFormat.count(t.carbEntries, "entry", "entries") : "none reported"),
        ]
    }

    var body: some View {
        AnalysisScreen(title: report.window.name,
                       note: "\(report.window.timeLabel), \(AnalysisFormat.weekdays(report.window.weekdays)), \(timeZone.identifier). \(AnalysisFormat.count(report.occurrences.count, "window has", "windows have")) ended in this range.") {
            if report.glucose.hasObservations {
                if report.glucose.isLowConfidence {
                    NoteView(kind: .warning, systemImage: "exclamationmark.triangle", title: "Low coverage",
                             detail: "Less than 70% of the time has readings, so these values can be misleading.")
                }
                RuledStrip(cells: glucoseCells)
                BandRows(report: report.glucose, unit: unit)
                SectionTitle(title: "What repeated")
                RuledStrip(cells: patternCells)
            } else {
                UnavailableNote(title: "No readings", detail: "There are no glucose readings in these windows.")
            }
            SectionTitle(title: "Insulin and carbs", caption: "partial")
            RuledStrip(cells: insulinCells, perRow: 2)
            Footnote(insulinNote)
            if !report.occurrences.isEmpty {
                SectionTitle(title: "Each window", caption: "newest first")
                VStack(spacing: 0) {
                    Hairline()
                    ForEach(report.occurrences.reversed()) { o in
                        OccurrenceRow(occurrence: o, unit: unit, timeZone: timeZone)
                        Hairline()
                    }
                }
                .accessibilityIdentifier("occurrenceList")
            }
        }
    }

    private var insulinNote: String {
        let base = "Totals over all these windows, as reported by Loop or estimated from the schedule. They do not prove delivery."
        return report.treatmentsDownloaded ? base : base + " Treatments are not fully downloaded for this range, so counts can be too low."
    }
}

private struct OccurrenceRow: View {
    let occurrence: TimeWindowReport.Occurrence
    let unit: GlucoseUnit
    let timeZone: TimeZone
    @Environment(\.theme) private var theme

    private var change: String {
        guard let drift = occurrence.driftMgdL else { return "Start or end not known" }
        let from = AnalysisFormat.glucose(occurrence.startMgdL, unit), to = AnalysisFormat.glucose(occurrence.endMgdL, unit)
        return "\(from) to \(to), \(AnalysisFormat.signed(drift, unit)) \(unit.symbol)"
    }

    private func words(_ name: String, _ list: [GlucoseEpisode], _ extreme: String) -> String? {
        guard let first = list.first else { return nil }
        let values = list.map(\.extremeMgdL)
        let value = (first.kind == .low ? values.min() : values.max()) ?? first.extremeMgdL
        let time = list.reduce(0) { $0 + $1.duration }
        return "\(name) for \(ReportFormat.duration(time)), \(extreme) \(AnalysisFormat.glucose(value, unit))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(AnalysisFormat.day(occurrence.interval.start, timeZone)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
            Text(change)
            if let low = words("Low", occurrence.lows, "lowest") {
                Label(low, systemImage: "arrow.down").foregroundStyle(theme.low)
            }
            if let high = words("High", occurrence.highs, "highest") {
                Label(high, systemImage: "arrow.up").foregroundStyle(theme.high)
            }
            if occurrence.isLowCoverage { Text("Coverage \(ReportFormat.percent(occurrence.coveragePercent)), not counted above") }
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(theme.ink2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Editor

struct WindowsEditor: View {
    let settings: AnalysisSettings
    @Environment(\.theme) private var theme

    var body: some View {
        Form {
            Section {
                ForEach(settings.windows) { w in
                    NavigationLink {
                        WindowForm(settings: settings, window: w)
                    } label: {
                        LabeledContent(w.name, value: "\(w.timeLabel), \(AnalysisFormat.weekdays(w.weekdays))")
                    }
                    .accessibilityIdentifier("editWindow-\(w.name)")
                    .swipeActions {
                        Button("Delete", role: .destructive) { settings.remove(w.id) }
                    }
                }
                NavigationLink("Add a window") { WindowForm(settings: settings, window: nil) }
                    .disabled(!settings.canAdd)
                    .accessibilityIdentifier("addWindow")
            } footer: {
                Text("At most \(TimeWindow.maximumCount). Windows may overlap. Swipe one to delete it. They are saved on this iPhone.")
            }
            .plateRows()
            Section {
                Button("Restore the default windows") { settings.restoreDefaults() }
                    .foregroundStyle(theme.ink)
                    .accessibilityIdentifier("restoreWindows")
            }
            .plateRows()
        }
        .plateList()
        .navigationTitle("Windows")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct WindowForm: View {
    let settings: AnalysisSettings
    private let id: UUID
    private let isNew: Bool
    @State private var name: String
    @State private var start: Int
    @State private var end: Int
    @State private var days: Set<Int>
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    init(settings: AnalysisSettings, window: TimeWindow?) {
        self.settings = settings
        id = window?.id ?? UUID()
        isNew = window == nil
        _name = State(initialValue: window?.name ?? "")
        _start = State(initialValue: window?.startMinute ?? 480)
        _end = State(initialValue: window?.endMinute ?? 720)
        _days = State(initialValue: window?.weekdays ?? TimeWindow.everyDay)
    }

    private var window: TimeWindow? {
        TimeWindow(id: id, name: name, startMinute: start, endMinute: end, weekdays: days)
    }

    private var hint: String {
        if let window {
            return window.crossesMidnight ? "Ends the next day. The days above are those on which it starts." : "Times are the phone's local time."
        }
        return "A window needs a name, a start and end that differ, and at least one day."
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name).accessibilityIdentifier("windowName")
                Picker("Start", selection: $start) {
                    ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { Text(AnalysisFormat.clock($0)).tag($0) }
                }
                Picker("End", selection: $end) {
                    ForEach(Array(stride(from: 30, through: 1440, by: 30)), id: \.self) { Text(AnalysisFormat.clock($0)).tag($0) }
                }
            }
            .plateRows()
            Section {
                ForEach(AnalysisFormat.mondayFirst, id: \.self) { day in
                    Toggle(Calendar.current.weekdaySymbols[day - 1], isOn: binding(day)).tint(theme.accent)
                }
            } header: {
                Text("Days")
            } footer: {
                Text(hint)
            }
            .plateRows()
        }
        .plateList()
        .navigationTitle(isNew ? "New window" : "Edit window")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if let window { settings.save(window) }
                    dismiss()
                }
                .disabled(window == nil)
                .accessibilityIdentifier("saveWindow")
            }
        }
    }

    private func binding(_ day: Int) -> Binding<Bool> {
        Binding(get: { days.contains(day) }, set: { isOn in
            days = isOn ? days.union([day]) : days.subtracting([day])
        })
    }
}
