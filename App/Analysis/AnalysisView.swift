import AnalyticsCore
import Domain
import SwiftUI

/// Analysis (spec A01, A02; ADR 0009). Five parts over the last 14, 30 or 90 whole local days. Every
/// value comes from `AnalyticsCore`; these files only format it. Patterns only: nothing here says what
/// caused a change, and nothing is dose or timing advice.
struct AnalysisView: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var model = AnalysisModel()
    @State private var settings = AnalysisSettings()
    @State private var segment: AnalysisSegment = .windows
    @State private var days = 14
    @AppStorage(SettingsKey.insulinType) private var insulinType = InsulinType.default
    private var ranges = StoredRanges()

    private var key: AnalysisModel.Key {
        AnalysisModel.Key(segment: segment, days: days, windows: settings.windows, meals: settings.mealOptions, insulinType: insulinType,
                          inRange: ranges.inRange, tightRange: ranges.tightRange, timeZone: .current,
                          revision: store.reportLoader.revision, scenario: store.isDemo ? store.scenario : nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    DemoBadge()
                    VStack(spacing: 0) {
                        Hairline()
                        DetailRow(title: "Atlas", value: dynamicTypeSize.isAccessibilitySize ? nil : "days that were alike", id: "atlasRow") { AtlasView() }
                        DetailRow(title: "Cycle replay", value: dynamicTypeSize.isAccessibilitySize ? nil : "one past Loop cycle", id: "replayRow") { CycleReplayView() }
                        DetailRow(title: "Search cycles", value: dynamicTypeSize.isAccessibilitySize ? nil : "failures, gaps, errors", id: "replaySearchRow") { ReplaySearchView() }
                    }
                    Picker("Analysis part", selection: $segment) {
                        ForEach(AnalysisSegment.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("analysisPicker")
                    rangeMenu
                    content
                    VStack(spacing: 0) {
                        Hairline()
                        DetailRow(title: "Definitions and method", id: "analysisDefinitionsRow") { AnalysisDefinitionsView() }
                    }
                    Text("Patterns only. Nothing here says what caused a change, and nothing is dose or timing advice.")
                        .font(.footnote)
                        .foregroundStyle(theme.ink2)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .groundBackground()
            .navigationTitle("Analysis")
        }
        .task(id: key) { model.update(loader: store.reportLoader, key: key) }
    }

    private var rangeMenu: some View {
        Menu {
            Picker("Range", selection: $days) {
                ForEach(AnalysisModel.rangeChoices, id: \.self) { Text("Last \($0) days").tag($0) }
            }
        } label: {
            HStack(spacing: 5) {
                Text("Last \(days) days").font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).accessibilityHidden(true)
            }
            .foregroundStyle(theme.ink)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Range")
        .accessibilityValue("Last \(days) days, today included")
        .accessibilityIdentifier("analysisRangeMenu")
    }

    @ViewBuilder
    private var content: some View {
        if let r = model.result, r.segment == segment {
            if model.isComputing { Text("Updating…").font(.footnote).foregroundStyle(theme.ink2) }
            switch r.content {
            case .windows(let reports):
                WindowsSection(reports: reports, result: r, settings: settings)
            case let .meals(report, comparison, timeline):
                MealsSection(report: report, comparison: comparison, timeline: timeline, result: r, settings: settings)
            case .forecast(let evaluation):
                ForecastSection(evaluation: evaluation, result: r)
            case .changes(let history):
                ChangesSection(history: history, result: r)
            case .quality(let report):
                QualitySection(report: report, result: r)
            }
        } else if let failure = model.failure {
            NoteView(kind: .error, systemImage: "exclamationmark.octagon", title: "Analysis unavailable", detail: failure)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Calculating…").foregroundStyle(theme.ink2)
            }
            .padding(.vertical, 24)
        }
    }
}

// MARK: - Shared parts

/// A scrolling detail screen with the demo badge.
struct AnalysisScreen<Content: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DemoBadge()
                if let note { Footnote(note) }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .groundBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct Footnote: View {
    let text: String
    @Environment(\.theme) private var theme

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(theme.ink2).fixedSize(horizontal: false, vertical: true)
    }
}

/// A missing result, in words. Never a zero.
struct UnavailableNote: View {
    let title: String
    let detail: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(theme.ink)
            Text(detail).font(.footnote).foregroundStyle(theme.ink2)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("analysisUnavailable")
    }
}

/// A small table. At accessibility text sizes each row becomes a block of text.
struct ValueTable: View {
    struct Row: Identifiable {
        let name: String
        let values: [String]
        var id: String { name }
    }

    let headers: [String]
    let rows: [Row]
    var columnWidth: CGFloat = 70
    private static let columnSpacing: CGFloat = 10
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            if !dynamicTypeSize.isAccessibilitySize {
                headerLine.plateLabel().padding(.vertical, 6).accessibilityHidden(true)
            }
            Hairline()
            ForEach(rows) { row in
                rowView(row)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.ink)
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.name)
                    .accessibilityValue(spoken(row))
                Hairline()
            }
        }
    }

    private func spoken(_ row: Row) -> String {
        filled(row).map { "\($0.header) \($0.value == "—" ? "unavailable" : $0.value)" }.joined(separator: ", ")
    }

    /// An empty value means that the column does not apply to this row.
    private func filled(_ row: Row) -> [(header: String, value: String)] {
        zip(headers, row.values).filter { !$1.isEmpty }.map { (header: $0, value: $1) }
    }

    /// Two words go on two lines, so every header keeps the same text size.
    private var headerLine: some View {
        HStack(alignment: .bottom, spacing: Self.columnSpacing) {
            Spacer(minLength: 0)
            ForEach(headers, id: \.self) { header in
                Text(header)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(width: columnWidth, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).fontWeight(.semibold)
                ForEach(Array(filled(row).enumerated()), id: \.offset) { item in
                    Text("\(item.element.header): \(item.element.value)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            line(row.name, row.values)
        }
    }

    private func line(_ name: String, _ values: [String]) -> some View {
        HStack(spacing: Self.columnSpacing) {
            Text(name).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(values.enumerated()), id: \.offset) { item in
                Text(item.element).frame(width: columnWidth, alignment: .trailing)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }
}

// MARK: - Formatting (display only)

enum AnalysisFormat {
    static func glucose(_ mgdL: Double?, _ unit: GlucoseUnit) -> String {
        mgdL.map { GlucoseValue(mgdL: $0).formatted(in: unit) } ?? "—"
    }

    /// A difference with its sign: "+1.2", "−0.8", "0.0".
    static func signed(_ mgdL: Double?, _ unit: GlucoseUnit) -> String {
        guard let mgdL else { return "—" }
        return withSign(mgdL, GlucoseValue(mgdL: abs(mgdL)).formatted(in: unit))
    }

    static func signed(_ value: Double?, decimals: Int, suffix: String = "") -> String {
        guard let value else { return "—" }
        return withSign(value, String(format: "%.\(decimals)f", abs(value))) + suffix
    }

    private static func withSign(_ value: Double, _ magnitude: String) -> String {
        if Double(magnitude) == 0 { return magnitude }
        return (value < 0 ? "−" : "+") + magnitude
    }

    static func day(_ date: Date, _ timeZone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func time(_ date: Date, _ timeZone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func dayTime(_ date: Date, _ timeZone: TimeZone) -> String { "\(day(date, timeZone)), \(time(date, timeZone))" }

    /// "every day", "Mon–Fri", "Sat, Sun". Monday first.
    static func weekdays(_ days: Set<Int>) -> String {
        if days == TimeWindow.everyDay { return "every day" }
        if days == TimeWindow.schoolDays { return "Mon–Fri" }
        let names = Calendar.current.shortWeekdaySymbols
        return mondayFirst.filter { days.contains($0) }.map { names[$0 - 1] }.joined(separator: ", ")
    }

    static let mondayFirst = [2, 3, 4, 5, 6, 7, 1]

    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
}

// MARK: - Definitions

struct AnalysisDefinitionsView: View {
    @Environment(\.theme) private var theme

    private let items: [(String, String)] = [
        ("Range", "Whole days in the phone's time zone, today included up to now."),
        ("Time window", "A window belongs to the day on which it starts. Only windows that have ended count. On a clock change a window can be an hour shorter or longer."),
        ("Change over a window", "Glucose at the end minus glucose at the start. Unavailable when either is in a gap. The median is over the windows that have a value."),
        ("Low or high in a window", "At least 15 minutes in a row below 70 or above 180 mg/dL (3.9 and 10.0 mmol/L), until glucose is back for 15 minutes. A gap also ends it. Counted only over windows with at least 70% coverage."),
        ("Manual bolus without carbs", "No carb entry within 30 minutes before or after. The carbs may simply not have been logged."),
        ("Meal", "Carb entries close to the first one count as one meal. Start is the median of the readings in the 15 minutes before it. Peak is the highest value seen in the time after it. Area is the area above the start value, only when the whole time was observed."),
        ("Boluses and carbs of a meal", "Everything entered from 30 minutes before the first carbs to the end of the time shown. Loop does not say which carbs belong to which bolus. They are shown together only when the bolus started within 2 minutes of saving the carbs. Carbs that count as another meal are marked."),
        ("Back at start", "The first time after the peak at which glucose is at or below the start value. After a gap it is given as \"by\" a time."),
        ("Meals compared", "Only meals that have ended, with a start value, no gap, and no other meal within the chosen time. The others are listed with the reason."),
        ("Insulin on board", "An estimate of the insulin still active just before the meal bolus, or at the meal when there is none. Manual boluses from 30 minutes before to 15 minutes after the meal are the meal bolus and are not in it. It uses Loop's standard curve for the insulin type in Settings, which acts for about 6 hours. A different person or site can differ. All basal counts, scheduled basal too. When any basal in that time is unknown, or a bolus has no amount, the total is unavailable."),
        ("Insulin on board from Loop", "Loop counts basal only where it differs from the schedule, so its value can be negative and is usually lower than the estimate. The last value from the 15 minutes before."),
        ("Basal before the meal", "Meals in three equal groups by the basal still active before the meal bolus. Each meal is followed for 4 hours. Used: meals that can be compared, that did not start below 70 mg/dL (3.9 mmol/L), and whose insulin on board is known. Each group needs 5 meals. A low is any value below 70. It is a comparison, not a test, and it does not show a cause."),
        ("Forecast error", "Loop's forecast 15, 30, 60 and 120 minutes after it was made, against the glucose measured then. Mean error is the average size of the difference, RMSE gives large differences more weight, and bias is forecast minus measured. A forecast uploaded twice counts once. Readings include the effect of carbs and insulin that came later, so this is not only about Loop's model."),
        ("No later entries", "Forecasts after which no carbs and no manual bolus were logged before the compared time."),
        ("Settings change", "Two uploaded profiles that differ in basal, correction range, sensitivity, carb ratio or time zone. All changes of one day count as one. The day itself is left out, and both sides have the same number of whole days."),
        ("Pod site", "From one uploaded pod or site change to the next. Changes within 30 minutes count as one. Only ended sites of 1 to 5 days are compared, always over the last 90 days."),
        ("Above forecast at a site", "Glucose measured an hour after each Loop forecast, minus that forecast. Left out: forecasts with carbs in the 3 hours before or the hour after, and those with a bolus in that hour that was not automatic. A site needs 4 hours of them."),
        ("Insulin used at a site", "Known basal and boluses as a percentage of the scheduled basal plus the logged carbs at the uploaded carb ratio. It says nothing about whether these settings are right."),
        ("Possible poor site", "Both values are above the limit. The limit is the median of your other sites plus twice their typical spread, and at least 10 mg/dL (0.6 mmol/L) or 10 points above the median. It needs 5 other sites. It is a pattern, not a test, and it does not show a cause."),
        ("Atlas", "Whole days of the last 90 with at least 70% coverage, each compared with every other. Glucose counts for 60%, insulin above the scheduled basal and logged carbs for 20% each. Glucose is compared in half hours, and a pattern may be up to an hour earlier or later. What is not known for a day is left out of its comparisons. The map needs 28 days and closest days need 14."),
        ("Map of days", "Distances on the map follow how different the days were, as well as a flat drawing can. It is not exact, so closest days come from the full comparison, not from the map. Directions have no meaning. The lines mark where many days lie. They are not groups."),
        ("Unlike the others", "Even the closest day differs clearly more than is usual: above the median plus twice the typical spread, and at least 1.5 times the median."),
        ("Cycle replay", "One past Loop upload as it was saved: its cycle time and upload time, IOB and COB with their own times, its forecast and the commands it reported. Uploads of the same cycle from the same device count as one, and the earliest is shown. Without a cycle time an upload is shown at its upload time and is not a cycle. The glucose shown is the last reading at or before the cycle, at most an hour old. Commands are not proof of delivery, and nothing here says why Loop did something."),
        ("Replay context", "Under what the upload reported: the profile with the latest start at or before the cycle, its scheduled basal and correction range, and the override and temp basal logged then, as found in the saved data now. A profile uploaded after the cycle is marked: Loop may not have had it. Before the first known profile nothing is shown. Other uploads of the same cycle are compared field by field, never merged."),
        ("Replay notes and export", "My note: your own words on a cycle, kept only on this iPhone, never used in a calculation, deleted when the site is disconnected. Export: one cycle or one day as CSV in mg/dL, after a health-data warning, with what Loop reported, the original forecasts and the outcomes. Never a site address, token, record ID or device name; your notes only when you include them."),
        ("Replay search", "Lists the saved cycles of the chosen days that meet any chosen criterion, oldest first: a failure reason reported (its text is not searched), an upload without a cycle time, a forecast that differs from the later measured value by at least the chosen amount at the chosen time (the same comparison as the replay outcome), the pump reported suspended, more than one upload of the cycle, or no reading in the 10 minutes before the cycle. Nothing is ranked. At most 500 are listed."),
        ("Replay history and lanes", "Earlier forecasts: the forecasts of up to 6 reported cycles before the chosen one, each from its own start, for comparison only. Uploads without a cycle time and forecasts not stored or not readable are left out and counted. IOB and COB lanes: the values Loop reported, one per cycle at their own times. Time without a value is hatched, never filled."),
        ("Replay outcome", "The cycle's own forecast 15, 30, 60 and 120 minutes after the cycle, against the glucose measured then: on the line between readings, or the nearest reading within 150 seconds. Forecast minus measured. Never compared with a later forecast, never extended past its last value, and nothing after now. Later carbs and boluses are listed, not blamed."),
        ("Data quality", "Gaps over 10 minutes; readings less than 30 seconds apart; times more than 5 minutes in the future; the same value for an hour; one reading at least 30 mg/dL (1.7 mmol/L) away from both neighbours; and a drop of at least 3 mg/dL (0.17 mmol/L) per minute for 10 minutes that rebounds as fast within an hour. A flag is a pattern in the data, not a diagnosis. No reading is removed."),
        ("Insulin", "Partial: as reported by Loop or estimated from the schedule. Loop's uploads do not prove delivery."),
        ("Limits", "The limits on this page are reporting rules, not clinical ones."),
        ("Versions", AnalysisDefinitionsView.versions),
    ]

    private static let versions: String = {
        let metrics: [(String, Int)] = [
            (TimeWindowReport.metricID, TimeWindowReport.metricVersion), (GlucoseEpisode.metricID, GlucoseEpisode.metricVersion),
            (MealEpisode.metricID, MealEpisode.metricVersion), (MealEntry.metricID, MealEntry.metricVersion),
            (InsulinOnBoard.metricID, InsulinOnBoard.metricVersion), (MealBasalComparison.metricID, MealBasalComparison.metricVersion),
            (ForecastEvaluation.metricID, ForecastEvaluation.metricVersion),
            (SettingsChange.metricID, SettingsChange.metricVersion), (SiteReport.metricID, SiteReport.metricVersion), (DataQualityReport.metricID, DataQualityReport.metricVersion),
            (AtlasReport.metricID, AtlasReport.metricVersion),
            (ReplayBuilder.policyID, ReplayBuilder.policyVersion), (ReplayOutcomeEvaluation.metricID, ReplayOutcomeEvaluation.metricVersion),
            (ReplayContextJoin.policyID, ReplayContextJoin.policyVersion),
            (ReplaySearch.metricID, ReplaySearch.metricVersion),
        ]
        return metrics.map { "\($0.0) v\($0.1)" }.joined(separator: ", ") + "."
    }()

    var body: some View {
        AnalysisScreen(title: "Definitions and method") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items, id: \.0) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.0).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
                        Text(item.1).font(.footnote).foregroundStyle(theme.ink2)
                    }
                    .padding(.vertical, 10)
                    Hairline()
                }
            }
            .accessibilityIdentifier("analysisDefinitionsList")
        }
    }
}
