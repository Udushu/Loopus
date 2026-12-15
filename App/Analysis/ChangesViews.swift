import AnalyticsCore
import Domain
import SwiftUI

/// Days on which Loop's settings changed (spec A02). Never says that one setting is better.
struct ChangesSection: View {
    let history: SettingsHistory
    let result: AnalysisResult
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                Hairline()
                DetailRow(title: "Pod sites", value: "last \(AnalysisModel.siteDays) days", id: "sitesRow") { SitesView() }
            }
            SectionTitle(title: "Settings changes", caption: "as uploaded by Loop")
            if history.profiles.versions.isEmpty {
                UnavailableNote(title: "No settings", detail: "No Loop profile was downloaded.")
            } else if history.shown.isEmpty {
                UnavailableNote(title: "No changes found", detail: "The uploaded profiles have the same settings over this range.")
            } else {
                VStack(spacing: 0) {
                    Hairline()
                    ForEach(history.shown) { change in
                        NavigationLink {
                            ChangeDetailView(change: change, history: history, timeZone: result.timeZone)
                        } label: {
                            row(change)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settingsChange")
                        Hairline()
                    }
                }
                Footnote("Open a change to see the days before and after it side by side. A difference does not show that the settings caused it.")
            }
        }
    }

    private func row(_ change: SettingsChange) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AnalysisFormat.dayTime(change.at, result.timeZone)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                Text(change.fields.map(\.title).joined(separator: ", ")).font(.footnote).foregroundStyle(theme.ink2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.ink2).accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

struct ChangeDetailView: View {
    let change: SettingsChange
    let history: SettingsHistory
    let timeZone: TimeZone
    @State private var days = 14
    @State private var result: ComparisonResult?
    @State private var hasFailed = false
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    private var ranges = StoredRanges()

    init(change: SettingsChange, history: SettingsHistory, timeZone: TimeZone) {
        self.change = change
        self.history = history
        self.timeZone = timeZone
    }

    var body: some View {
        AnalysisScreen(title: "Settings change", note: "\(AnalysisFormat.dayTime(change.at, timeZone)), \(timeZone.identifier).") {
            ForEach(change.fields, id: \.self) { field in
                SectionTitle(title: field.title, caption: SettingsFormat.unit(field, store.unit))
                ValueTable(headers: ["Before", "After"], rows: SettingsFormat.rows(field, change, store.unit), columnWidth: 104)
            }
            Footnote("As uploaded by Loop. Shown for reference; Loopus does not suggest settings.")
            SectionTitle(title: "Before and after")
            Picker("Days on each side", selection: $days) {
                ForEach(ChangeWindows.choices, id: \.self) { Text("\($0) days").tag($0) }
            }
            .pickerStyle(.segmented)
            comparison
        }
        .task(id: days) { await load() }
    }

    private func load() async {
        let loader = store.reportLoader
        let change = change, history = history, days = days, timeZone = timeZone
        let inRange = ranges.inRange, tightRange = ranges.tightRange
        let work = Task.detached(priority: .userInitiated) {
            try AnalysisModel.compare(change, in: history, days: days, loader: loader, inRange: inRange, tightRange: tightRange, timeZone: timeZone)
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
            hasFailed = false
        case .failure:
            result = nil
            hasFailed = true
        }
    }

    @ViewBuilder
    private var comparison: some View {
        if let result {
            if !result.search.limits.isEmpty {
                Footnote(SettingsFormat.limits(result.search))
            }
            if let c = result.comparison {
                ComparisonTables(comparison: c, unit: store.unit, timeZone: timeZone)
            } else {
                UnavailableNote(title: "Not enough days", detail: "There is not one whole day on each side of this change.")
            }
        } else if hasFailed {
            NoteView(kind: .error, systemImage: "exclamationmark.octagon", title: "Comparison unavailable", detail: "Could not read the saved data.")
        } else {
            ProgressView().padding(.vertical, 24)
        }
    }
}

private struct ComparisonTables: View {
    let comparison: SettingsComparison
    let unit: GlucoseUnit
    let timeZone: TimeZone

    private let headers = ["Before", "After", "Difference"]

    private var glucose: [ValueTable.Row] {
        let g = comparison.glucose
        let a = g.previous, b = g.current
        func points(_ v: Double?) -> String { AnalysisFormat.signed(v, decimals: 1, suffix: " pt") }
        var rows: [ValueTable.Row] = [
            .init(name: "Mean", values: [AnalysisFormat.glucose(a.mean?.mgdL, unit), AnalysisFormat.glucose(b.mean?.mgdL, unit),
                                         AnalysisFormat.signed(g.meanDifferenceMgdL, unit)]),
            .init(name: "In your range", values: [ReportFormat.percent(a.inRange?.percent), ReportFormat.percent(b.inRange?.percent), points(g.inRangeDifference)]),
        ]
        for band in GlucoseBand.allCases.reversed() where band != .inRange {
            rows.append(.init(name: band.title, values: [ReportFormat.percent(a.bandPercent(band)), ReportFormat.percent(b.bandPercent(band)), points(g.bandDifference(band))]))
        }
        rows.append(.init(name: "CV", values: [ReportFormat.percent(a.cvPercent), ReportFormat.percent(b.cvPercent), points(g.cvDifference)]))
        rows.append(.init(name: "Coverage", values: [ReportFormat.percent(a.coveragePercent), ReportFormat.percent(b.coveragePercent), points(g.coverageDifference)]))
        return rows
    }

    private func amount(_ name: String, _ a: Double?, _ b: Double?) -> ValueTable.Row {
        var difference: Double?
        if let a, let b { difference = b - a }
        return .init(name: name, values: [InsulinFormat.units(a), InsulinFormat.units(b), AnalysisFormat.signed(difference, decimals: 1)])
    }

    private var insulin: [ValueTable.Row] {
        let a = comparison.insulinBefore, b = comparison.insulinAfter
        return [
            amount("Total", a.averageTotal, b.averageTotal),
            amount("Basal", a.averageBasal, b.averageBasal),
            amount("Bolus", a.averageBolus, b.averageBolus),
            .init(name: "Complete days", values: ["\(a.completeDayCount)", "\(b.completeDayCount)", ""]),
        ]
    }

    private var context: [ValueTable.Row] {
        let a = comparison.contextBefore, b = comparison.contextAfter
        func time(_ t: TimeInterval) -> String { t > 0 ? ReportFormat.duration(t) : "none" }
        func grams(_ g: Double?) -> String { g.map { "\(LiveFormat.grams($0)) g" } ?? "—" }
        var rows: [ValueTable.Row] = [
            .init(name: "Weekend days", values: ["\(a.weekendDays)", "\(b.weekendDays)"]),
            .init(name: "Carbs logged per day", values: [grams(a.carbGramsPerDay), grams(b.carbGramsPerDay)]),
            .init(name: "Override on", values: [time(a.overrideTime), time(b.overrideTime)]),
            .init(name: "Pump suspended", values: [time(a.suspendedTime), time(b.suspendedTime)]),
        ]
        for kind in LoggedEvent.Kind.allCases {
            let x = a.events[kind] ?? 0, y = b.events[kind] ?? 0
            if x + y > 0 { rows.append(.init(name: "\(kind.title), logged", values: ["\(x)", "\(y)"])) }
        }
        return rows
    }

    private var windows: String {
        let w = comparison.windows
        func label(_ i: HalfOpenDateInterval) -> String {
            let first = InsulinFormat.day(i.start, timeZone), last = InsulinFormat.day(i.end.addingTimeInterval(-1), timeZone)
            return first == last ? first : "\(first) to \(last)"
        }
        return "Before: \(label(w.before)). After: \(label(w.after)). The day of the change is left out."
    }

    private var warning: String? {
        var parts: [String] = []
        if comparison.isShort { parts.append("Fewer than \(ChangeWindows.shortDays) days on each side.") }
        if comparison.isLowCoverage { parts.append("Less than 70% of the time on one side has readings.") }
        if !comparison.contextBefore.treatmentsDownloaded || !comparison.contextAfter.treatmentsDownloaded {
            parts.append("Treatments are not fully downloaded.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    var body: some View {
        Footnote(windows)
        if let warning {
            NoteView(kind: .warning, systemImage: "exclamationmark.triangle", title: "Weak comparison", detail: warning)
        }
        SectionTitle(title: "Glucose", caption: unit.symbol)
        ValueTable(headers: headers, rows: glucose, columnWidth: 76)
            .accessibilityIdentifier("comparisonTable")
        SectionTitle(title: "Insulin", caption: "U per day, partial")
        ValueTable(headers: headers, rows: insulin, columnWidth: 76)
        SectionTitle(title: "What else differed")
        ValueTable(headers: ["Before", "After"], rows: context, columnWidth: 76)
        Footnote("Insulin is over complete days only, as reported by Loop or estimated from the schedule. Growth, illness, food, activity and a new sensor can all change glucose. This comparison does not show a cause.")
    }
}

// MARK: - Formatting (display only)

enum SettingsFormat {
    static func unit(_ field: SettingsChange.Field, _ unit: GlucoseUnit) -> String? {
        switch field {
        case .basal: "U/h"
        case .target: unit.symbol
        case .sensitivity: "\(unit.symbol) per U"
        case .carbRatio: "g per U"
        case .timeZone: nil
        }
    }

    /// One row per start time found in either schedule, with the value in effect from then.
    static func rows(_ field: SettingsChange.Field, _ c: SettingsChange, _ unit: GlucoseUnit) -> [ValueTable.Row] {
        switch field {
        case .basal: rows(c.before.basal, c.after.basal) { LiveFormat.rate($0) }
        case .target: rows(c.before.targets, c.after.targets) { $0.label(in: unit) }
        case .sensitivity: rows(c.before.sensitivities, c.after.sensitivities) { $0.formatted(in: unit) }
        case .carbRatio: rows(c.before.carbRatios, c.after.carbRatios) { String(format: "%.1f", $0) }
        case .timeZone: [ValueTable.Row(name: "Zone", values: [c.before.timeZone?.identifier ?? "—", c.after.timeZone?.identifier ?? "—"])]
        }
    }

    private static func rows<V>(_ a: [ScheduleEntry<V>], _ b: [ScheduleEntry<V>], _ label: (V) -> String) -> [ValueTable.Row] {
        let starts = Set(a.map(\.startSeconds)).union(b.map(\.startSeconds)).sorted()
        func value(_ s: [ScheduleEntry<V>], _ start: Int) -> String { s.last { $0.startSeconds <= start }.map { label($0.value) } ?? "—" }
        return starts.map { start in
            ValueTable.Row(name: "From \(AnalysisFormat.clock(start / 60))", values: [value(a, start), value(b, start)])
        }
    }

    static func limits(_ s: ChangeWindows.Search) -> String {
        let reasons = s.limits.map { limit -> String in
            switch limit {
            case .today: return "the change is recent"
            case .nextChange: return "settings changed again"
            case .previousChange: return "there was another change before"
            case .settingsUnknown: return "earlier settings are not known"
            case .notDownloaded: return "earlier data is not downloaded"
            }
        }
        let days = s.windows.map { "Shortened to \(AnalysisFormat.count($0.days, "day", "days")) on each side" } ?? "No comparison"
        return "\(days): \(reasons.joined(separator: ", "))."
    }
}
