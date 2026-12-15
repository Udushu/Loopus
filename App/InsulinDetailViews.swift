import AnalyticsCore
import Charts
import Domain
import NightscoutClient
import SwiftUI

// Detail screens of Insulin (spec I02, ADR 0008). Values come from `InsulinReport`; nothing here
// computes a statistic.

private struct InsulinDetailScreen<Content: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DemoBadge()
                if let note { Text(note).font(.footnote).foregroundStyle(theme.ink2) }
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

// MARK: - Scheduled vs reconstructed

struct BasalCompareView: View {
    let result: InsulinResult
    @Environment(\.theme) private var theme

    var body: some View {
        let p = result.report.period
        let known = p.matchedTime > 0
        InsulinDetailScreen(title: "Basal", note: "\(InsulinFormat.window(result)), \(result.timeZone.identifier).") {
            RuledStrip(cells: [
                StripCell(label: "Scheduled", value: known ? InsulinFormat.units(p.matchedScheduled) : "—", unit: "U", note: "from the profile"),
                StripCell(label: "Rebuilt", value: known ? InsulinFormat.units(p.matchedReconstructed) : "—", unit: "U", note: "estimate"),
                StripCell(label: "Net", value: signed(p.netBasalDeviation), unit: "U", note: "difference"),
            ])
            Text("Both over the same \(ReportFormat.duration(p.matchedTime)) in which both are known. Where Loop reported no temp basal, the rebuilt basal uses the schedule as an estimate, so there the two are equal.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)

            if result.report.hours.contains(where: { $0.basal != nil }) {
                SectionTitle(title: "By hour of day", caption: "mean U")
                BasalHourChart(hours: result.report.hours)
                Text("Bars: reconstructed. Dashed lines: scheduled. Only hours with fully known basal count.")
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
            }

            SectionTitle(title: "Each day", caption: "units")
            LazyVStack(spacing: 0) {
                row("", "Scheduled", "Rebuilt", "Net").plateLabel().padding(.vertical, 6).accessibilityHidden(true)
                Hairline()
                ForEach(result.report.days.reversed()) { day in
                    dayRow(day)
                    Hairline()
                }
            }
            Text("* Incomplete day: the known part only.").font(.footnote).foregroundStyle(theme.ink2)
        }
    }

    private func dayRow(_ d: InsulinReport.Day) -> some View {
        let t = d.tally
        let known = t.matchedTime > 0
        let name = InsulinFormat.day(d.interval.start, result.timeZone)
        let scheduled = known ? InsulinFormat.units(t.matchedScheduled) : "—"
        let rebuilt = known ? InsulinFormat.units(t.matchedReconstructed) : "—"
        let net = signed(t.netBasalDeviation)
        let spoken = known ? "scheduled \(scheduled), reconstructed \(rebuilt), net \(net)" : "unknown"
        return row(d.isComplete ? name : name + " *", scheduled, rebuilt, net)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(theme.ink)
            .padding(.vertical, 7)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(d.isComplete ? spoken : spoken + ", incomplete day")
    }

    private func signed(_ v: Double?) -> String { v.map { String(format: "%+.1f", $0) } ?? "—" }

    private func row(_ a: String, _ b: String, _ c: String, _ d: String) -> some View {
        HStack(spacing: 6) {
            Text(a).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).frame(maxWidth: .infinity, alignment: .trailing)
            Text(c).frame(maxWidth: .infinity, alignment: .trailing)
            Text(d).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

private struct BasalHourChart: View {
    let hours: [InsulinReport.Hour]
    @Environment(\.theme) private var theme

    private var spoken: String {
        hours.filter { $0.hour % 6 == 0 }.map { h in
            String(format: "%02d:00", h.hour) + " reconstructed \(amount(h.basal)), scheduled \(amount(h.scheduledBasal))"
        }
        .joined(separator: ". ")
    }

    private func amount(_ v: Double?) -> String { v.map { String(format: "%.2f units", $0) } ?? "unavailable" }

    var body: some View {
        Chart {
            ForEach(hours) { h in
                if let basal = h.basal {
                    RectangleMark(xStart: .value("Start", Double(h.hour) + 0.08), xEnd: .value("End", Double(h.hour) + 0.92),
                                  yStart: .value("Zero", 0.0), yEnd: .value("Basal", basal))
                        .foregroundStyle(theme.ink.opacity(0.35))
                }
            }
            ForEach(hours) { h in
                if let scheduled = h.scheduledBasal {
                    RuleMark(xStart: .value("Start", Double(h.hour)), xEnd: .value("End", Double(h.hour) + 1),
                             y: .value("Scheduled", scheduled))
                        .foregroundStyle(theme.ink)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 2]))
                }
            }
        }
        .chartXScale(domain: 0.0...24.0)
        .chartXAxis {
            AxisMarks(values: [0.0, 6.0, 12.0, 18.0, 24.0]) { value in
                AxisGridLine().foregroundStyle(theme.hair)
                AxisValueLabel {
                    Text(String(format: "%02.0f", value.as(Double.self) ?? 0)).foregroundStyle(theme.ink2)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine().foregroundStyle(theme.hair)
                AxisValueLabel {
                    Text(String(format: "%.1f", value.as(Double.self) ?? 0)).foregroundStyle(theme.ink2)
                }
            }
        }
        .frame(height: 200)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mean basal by hour of day")
        .accessibilityValue(spoken)
        .accessibilityIdentifier("basalHourChart")
    }
}

// MARK: - Hourly

struct InsulinHourlyView: View {
    let result: InsulinResult
    @Environment(\.theme) private var theme

    var body: some View {
        let hours = result.report.hours
        let highest = max(0.1, hours.compactMap(\.total).max() ?? 0.1)
        InsulinDetailScreen(title: "Hourly insulin", note: "Mean units in each hour of the day, \(InsulinFormat.window(result)). Only whole hours with fully known basal and no bolus of unknown amount count.") {
            VStack(spacing: 0) {
                Hairline()
                ForEach(hours) { h in
                    HourRow(hour: h, highest: highest)
                    Hairline()
                }
            }
            .accessibilityIdentifier("insulinHourlyList")
            Text("Solid: basal, reconstructed. Hatched with an outline: boluses, reported by Loop. Grey hatching: not known.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)
        }
    }
}

private struct HourRow: View {
    let hour: InsulinReport.Hour
    let highest: Double
    @Environment(\.theme) private var theme

    private func amount(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "—" }

    private var spoken: String {
        guard hour.total != nil else { return "unavailable" }
        return "\(amount(hour.total)) units, basal \(amount(hour.basal)), bolus \(amount(hour.bolus)), from \(hour.hoursCounted) hours"
    }

    var body: some View {
        let label = String(format: "%02d", hour.hour)
        HStack(spacing: 10) {
            Text(label).foregroundStyle(theme.ink2).frame(minWidth: 24, alignment: .leading)
            GeometryReader { geo in
                if let basal = hour.basal, let bolus = hour.bolus {
                    HStack(spacing: 0) {
                        theme.ink.frame(width: geo.size.width * CGFloat(basal / highest))
                        theme.plate
                            .overlay(Hatch(color: theme.ink2, spacing: 2.5))
                            .border(theme.ink2, width: 0.5)
                            .frame(width: geo.size.width * CGFloat(bolus / highest))
                    }
                } else {
                    MissingHatch()
                }
            }
            .frame(height: 14)
            Text(amount(hour.total)).foregroundStyle(theme.ink).frame(minWidth: 48, alignment: .trailing)
        }
        .font(.footnote.monospacedDigit())
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label):00 to \(label):59")
        .accessibilityValue(spoken)
    }
}

// MARK: - Weight

struct WeightView: View {
    let result: InsulinResult
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @State private var text = ""
    @State private var from: Date?
    @FocusState private var isTyping: Bool

    private var entries: [WeightEntry] { store.weights.entries(isDemo: store.isDemo) }

    /// The first weight starts at the window's first day unless the user picks another day.
    private var fromBinding: Binding<Date> {
        Binding(get: { from ?? (entries.isEmpty ? result.interval.start : .now) }, set: { from = $0 })
    }

    private var entry: WeightEntry? {
        guard let kilograms = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) else { return nil }
        return WeightEntry(effectiveFrom: Calendar.current.startOfDay(for: fromBinding.wrappedValue), kilograms: kilograms)
    }

    private var averageNote: String {
        let r = result.report
        if r.averageUnitsPerKilogram == nil {
            return "Unavailable: no complete day in \(InsulinFormat.window(result)) has a weight."
        }
        return "Per day, over \(r.daysWithWeight) complete \(r.daysWithWeight == 1 ? "day" : "days") with a weight, \(InsulinFormat.window(result)). A description, not a dosing target."
    }

    var body: some View {
        Form {
            if store.isDemo {
                Section { DemoBadge() }.listRowBackground(Color.clear)
            }
            Section {
                LabeledContent("Average", value: InsulinFormat.perKilogram(result.report.averageUnitsPerKilogram))
            } footer: {
                Text(averageNote)
            }
            .plateRows()

            Section {
                HStack {
                    TextField("Weight", text: $text)
                        .keyboardType(.decimalPad)
                        .focused($isTyping)
                        .accessibilityIdentifier("weightField")
                    Text("kg").foregroundStyle(theme.ink2)
                }
                DatePicker("From", selection: fromBinding, in: ...Date.now, displayedComponents: .date)
                Button("Add weight") {
                    if let entry { store.weights.add(entry, isDemo: store.isDemo) }
                    text = ""
                    from = nil
                    isTyping = false
                }
                .disabled(entry == nil)
                .accessibilityIdentifier("addWeight")
                if let failure = store.weights.failure { Text(failure).foregroundStyle(theme.ink2) }
            } header: {
                Text("Add a weight")
            } footer: {
                Text("Each weight applies from its day until the next one. Days before the first weight have no value. Weights stay on this iPhone, are not in backups or exports, and are kept when you disconnect Nightscout. Swipe one to delete it.")
            }
            .plateRows()

            if !entries.isEmpty {
                Section("Weights") {
                    ForEach(entries) { e in
                        LabeledContent("From \(e.effectiveFrom.formatted(date: .abbreviated, time: .omitted))",
                                       value: "\(e.kilograms.formatted(.number.precision(.fractionLength(0...1)))) kg")
                            .swipeActions {
                                Button("Delete", role: .destructive) { store.weights.remove(e.id, isDemo: store.isDemo) }
                            }
                    }
                }
                .plateRows()
            }
        }
        .plateList()
        .navigationTitle("Units per kg")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Data check

/// Which fields the site's records have, as counts, so the owner can fill in docs/capability-matrix.md
/// in words (spec §4 step 6). No amounts, times or IDs, and nothing leaves the phone.
struct DataCheckView: View {
    let interval: HalfOpenDateInterval
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @State private var summary: TreatmentShapeSummary?
    @State private var failed = false

    var body: some View {
        InsulinDetailScreen(title: "Data check", note: "What Loop's records on your site look like in this window: how many have each field. Counts only, calculated on this iPhone and never sent.") {
            if failed {
                NoteView(kind: .error, systemImage: "exclamationmark.octagon", title: "Unavailable", detail: "The saved records could not be read.")
            } else if let summary {
                block("Event types", nil, summary.eventTypes)
                ForEach(summary.groups) { group in
                    block(group.title, group.total, group.rows)
                }
                Text("Repeated uploads of the same dose left out of the report: \(summary.repeatedUploads).")
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
            } else {
                ProgressView()
            }
        }
        .task {
            let loader = store.reportLoader
            let window = interval
            do {
                summary = try await Task.detached(priority: .userInitiated) { try loader.shapes(window) }.value
            } catch {
                failed = true
            }
        }
    }

    private func block(_ title: String, _ total: Int?, _ rows: [TreatmentShapeSummary.Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: title, caption: total.map { $0 == 1 ? "1 record" : "\($0) records" }).padding(.bottom, 6)
            Hairline()
            if rows.isEmpty { Text("None").font(.subheadline).foregroundStyle(theme.ink2).padding(.vertical, 7) }
            ForEach(rows) { row in
                HStack {
                    Text(row.name).foregroundStyle(theme.ink)
                    Spacer()
                    Text("\(row.present) of \(row.total)").monospacedDigit().foregroundStyle(theme.ink2)
                }
                .font(.subheadline)
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
                Hairline()
            }
        }
        .accessibilityIdentifier("dataCheck-\(title)")
    }
}

// MARK: - Definitions

struct InsulinDefinitionsView: View {
    @Environment(\.theme) private var theme

    private let items: [(String, String)] = [
        ("Reported by Loop", "The amount in Loop's upload. Loop sends the amount it knows was given, otherwise the programmed amount, and does not say which. So Loopus never calls an amount confirmed."),
        ("Basal", "Rebuilt without overlaps. A reported suspension is 0 for its reported time. A temp basal counts until the next one starts, with Loop's reported amount when it ran to its end, otherwise rate × time. Between temp basals the profile's schedule is used as an estimate."),
        ("When the schedule is used", "Only with the profile in effect at that time, only in downloaded time, and only between two Loop uploads at most 30 minutes apart. Everything else is unknown, never 0."),
        ("Boluses", "Automatic or manual as Loop marks them. Loop also marks a bolus as not automatic when it does not know. Without a mark the type is unknown. Repeated uploads with the same Loop identifier count once."),
        ("Stopped early", "Loop reported less than was programmed. The smaller amount is counted. A bolus without any amount is unknown and is not counted as 0."),
        ("Complete day", "A whole local day that has ended, with basal known for at least \(Int(InsulinReport.minimumBasalCoveragePercent))% of it and an amount for every bolus. Only complete days have totals and enter the averages. Basal in the unknown part, at most 5% of the day, is not added. This is a reporting rule, not a clinical one."),
        ("Scheduled and net", "The schedule and the reconstruction are compared only over time where both are known. Net is reconstructed minus scheduled."),
        ("Units per kg", "Each complete day's total divided by the weight in effect that day, then averaged."),
        ("Not counted", "Insulin on board (which can be negative), recommended boluses, forecasts and repeated device statuses. Insulin that never reached Nightscout, such as a pen dose, cannot be seen."),
        ("Days", "Whole days in the phone's time zone, 23 or 25 hours long on a clock change. An event at midnight belongs to the new day."),
        ("Versions", "\(InsulinReport.metricID) v\(InsulinReport.metricVersion), \(BasalReconstruction.metricID) v\(BasalReconstruction.metricVersion). Descriptive and retrospective only; not dosing advice."),
    ]

    var body: some View {
        InsulinDetailScreen(title: "Definitions and method") {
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
            .accessibilityIdentifier("insulinDefinitionsList")
        }
    }
}
