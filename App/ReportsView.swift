import AnalyticsCore
import Charts
import Domain
import SwiftUI
import UIKit

/// Reports (spec R01, R02; mock screen 5; ADR 0007). Every value comes from `AnalyticsCore`
/// through `ReportModel`; this file only formats it. Missing values show as unavailable, never 0.
struct ReportsView: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @State private var model = ReportModel()
    @State private var showCustom = false
    @State private var customFirst = Calendar.current.date(byAdding: .day, value: -6, to: .now) ?? .now
    @State private var customLast = Date.now
    @State private var confirmExport = false
    @State private var exportFiles: ExportFiles?
    @State private var exportFailed = false
    private var ranges = StoredRanges()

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
            .navigationTitle("Reports")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        confirmExport = true
                    } label: {
                        Label("Export CSV", systemImage: "square.and.arrow.up")
                    }
                    .disabled(model.result == nil)
                    .accessibilityIdentifier("exportButton")
                }
            }
            .alert("Export contains health data", isPresented: $confirmExport) {
                Button("Export CSV") { startExport() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The files hold every glucose reading and treatment in this window, as uploaded by Loop, and a summary. Anyone you share them with can read them. Loopus keeps no copy after the share sheet closes.")
            }
            .alert("Export failed", isPresented: $exportFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The files could not be written. Nothing was shared.")
            }
            .sheet(item: $exportFiles) { files in
                ActivityView(items: files.urls) { exportFiles = nil }
                    .onDisappear { ReportModel.deleteExport(files.urls) }
            }
            .sheet(isPresented: $showCustom) { customSheet }
        }
        .task(id: UpdateKey(selection: model.selection, revision: store.reportLoader.revision,
                            synthetic: store.isDemo, scenario: store.isDemo ? store.scenario : nil,
                            inRange: ranges.inRange, tight: ranges.tightRange)) {
            model.update(loader: store.reportLoader, inRange: ranges.inRange, tightRange: ranges.tightRange)
        }
    }

    private struct UpdateKey: Equatable {
        let selection: ReportSelection
        let revision: Date?
        let synthetic: Bool
        let scenario: DemoScenario?
        let inRange: UserRange
        let tight: UserRange
    }

    // MARK: Window

    private enum Choice: Hashable {
        case preset(ReportPreset)
        case custom
    }

    private var windowPicker: some View {
        let binding = Binding<Choice>(
            get: {
                if case .preset(let p) = model.selection { return .preset(p) }
                return .custom
            },
            set: { choice in
                switch choice {
                case .preset(let p): model.selection = .preset(p)
                case .custom: showCustom = true
                }
            }
        )
        return VStack(alignment: .leading, spacing: 6) {
            Picker("Report window", selection: binding) {
                ForEach(ReportPreset.allCases, id: \.self) { p in
                    Text(p.title).tag(Choice.preset(p))
                }
                Text("Custom").tag(Choice.custom)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("reportWindowPicker")
            if case .custom = model.selection {
                Button("Change days") { showCustom = true }
                    .font(.footnote)
                    .accessibilityIdentifier("changeCustomWindow")
            }
        }
    }

    private var customSheet: some View {
        NavigationStack {
            Form {
                DatePicker("First day", selection: $customFirst, in: ...Date.now, displayedComponents: .date)
                DatePicker("Last day", selection: $customLast, in: customFirst...Date.now, displayedComponents: .date)
                Text("Whole days in \(TimeZone.current.identifier). The last day ends now if it is today.")
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
            }
            .plateList()
            .navigationTitle("Custom window")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showCustom = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show") {
                        model.selection = .custom(firstDay: customFirst, lastDay: max(customFirst, customLast))
                        showCustom = false
                    }
                    .accessibilityIdentifier("customWindowShow")
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if let failure = model.failure, model.result == nil {
            NoteView(kind: .error, systemImage: "exclamationmark.octagon", title: "Report unavailable", detail: failure)
        } else if let r = model.result {
            ReportBody(result: r, unit: store.unit, isComputing: model.isComputing)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Calculating the report…").foregroundStyle(theme.ink2)
            }
            .padding(.vertical, 24)
            .accessibilityIdentifier("reportComputing")
        }
    }

    private func startExport() {
        guard let result = model.result else { return }
        let loader = store.reportLoader
        Task {
            do {
                exportFiles = ExportFiles(urls: try await ReportModel.writeExport(result, loader: loader))
            } catch {
                exportFailed = true
            }
        }
    }
}

private struct ExportFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

/// The system share sheet. `onFinish` runs when it closes, shared or not.
private struct ActivityView: UIViewControllerRepresentable {
    let items: [URL]
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        return vc
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Report body

private struct ReportBody: View {
    let result: ReportResult
    let unit: GlucoseUnit
    let isComputing: Bool
    @Environment(\.theme) private var theme

    private var report: GlucoseReport { result.report }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "Time in bands", caption: "standard · fixed")
                if report.hasObservations {
                    BandBar(percent: report.bandPercent)
                    BandRows(report: report, unit: unit)
                } else {
                    Text("Unavailable: no readings in this window. Not shown as 0%.")
                        .foregroundStyle(theme.ink2)
                        .accessibilityIdentifier("bandsUnavailable")
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("\(ReportFormat.window(result.interval, timeZone: result.timeZone)), \(result.timeZone.identifier). Missing time is left out of every percentage.")
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
                    .accessibilityIdentifier("reportWindowLabel")
                RuledStrip(cells: coverageCells)
                    .accessibilityIdentifier("coverageStrip")
                if report.isLowConfidence {
                    NoteView(kind: .warning, systemImage: "exclamationmark.triangle", title: "Low coverage",
                             detail: "Less than 70% of the window has readings. Results are low confidence.")
                }
                if isComputing {
                    Text("Updating…").font(.footnote).foregroundStyle(theme.ink2)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "Your ranges", caption: "set in settings")
                RuledStrip(cells: [report.inRange, report.tightRange].compactMap { $0 }.enumerated().map { i, r in
                    StripCell(label: "\(i == 0 ? "Your range" : "Tight") \(r.range.label(in: unit))",
                              value: ReportFormat.percent(r.percent),
                              note: r.percent == nil ? "unavailable" : ReportFormat.duration(r.duration))
                })
                .accessibilityIdentifier("yourRangesStrip")
            }

            RuledStrip(cells: ReportFormat.statsCells(report, unit: unit))
                .accessibilityIdentifier("statsStrip")

            AGPSection(agp: result.agp, unit: unit, days: result.report.parts.count == 1 ? ReportFormat.dayCount(result.interval) : nil)

            VStack(spacing: 0) {
                Hairline()
                DetailRow(title: "Daily overlays", id: "dailyOverlaysRow") {
                    DailyOverlayView(result: result, unit: unit)
                }
                DetailRow(title: "Hourly distribution", id: "hourlyRow") {
                    HourlyView(result: result, unit: unit)
                }
                DetailRow(title: "Weekdays and weekends", id: "weekdayRow") {
                    WeekdayWeekendView(result: result, unit: unit)
                }
                DetailRow(title: "Compare with the \(ReportFormat.durationWords(result.interval.duration)) before", id: "compareRow") {
                    CompareView(result: result, unit: unit)
                }
                DetailRow(title: "Definitions and method", value: "v\(GlucoseReport.metricVersion)", id: "definitionsRow") {
                    DefinitionsView()
                }
            }

            Text("Duration-weighted. Readings up to 10 minutes apart are joined; longer gaps count as missing. Descriptive only, not treatment advice.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)
        }
    }

    private var coverageCells: [StripCell] {
        [
            StripCell(label: "Coverage", value: ReportFormat.percent(report.coveragePercent),
                      note: "of \(ReportFormat.duration(report.requestedDuration))"),
            StripCell(label: "Observed", value: ReportFormat.duration(report.observedDuration),
                      note: "\(report.readingCount.formatted()) readings"),
            StripCell(label: "Missing", value: ReportFormat.duration(report.missingDuration), note: "not counted"),
        ]
    }
}

private struct SectionTitle: View {
    let title: String
    var caption: String? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let caption { Text(caption).plateLabel() }
        }
    }
}

private struct DetailRow<Destination: View>: View {
    let title: String
    var value: String? = nil
    let id: String
    @ViewBuilder let destination: () -> Destination
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            HStack {
                Text(title).foregroundStyle(theme.ink)
                Spacer()
                if let value { Text(value).foregroundStyle(theme.ink2) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.ink2)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        Hairline()
    }
}

// MARK: - Bands

/// The pattern of a band: hatching for low and high (in opposite directions), an outline for in range.
/// Colour never carries the meaning alone.
struct BandFill: View {
    let band: GlucoseBand
    @Environment(\.theme) private var theme

    var body: some View {
        switch band {
        case .veryLow:
            theme.lowWash.overlay(Hatch(color: theme.low, spacing: 2.5, rising: true))
        case .low:
            theme.lowWash.overlay(Hatch(color: theme.low, spacing: 5, rising: true))
        case .inRange:
            theme.range.overlay(Rectangle().strokeBorder(theme.ink, lineWidth: 1))
        case .high:
            theme.highWash.overlay(Hatch(color: theme.high, spacing: 5, rising: false))
        case .veryHigh:
            theme.highWash.overlay(Hatch(color: theme.high, spacing: 2.5, rising: false))
        }
    }
}

/// One bar divided by band percentage, very low on the left to very high on the right.
struct BandBar: View {
    let percent: (GlucoseBand) -> Double?
    var height: CGFloat = 22

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(GlucoseBand.allCases, id: \.self) { band in
                    if let p = percent(band), p > 0 {
                        BandFill(band: band).frame(width: geo.size.width * p / 100)
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct BandRows: View {
    let report: GlucoseReport
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ForEach(GlucoseBand.allCases.reversed(), id: \.self) { band in
                let pct = ReportFormat.percent(report.bandPercent(band))
                let time = report.hasObservations ? ReportFormat.duration(report.bandDurations[band] ?? 0) : "—"
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    BandFill(band: band)
                        .frame(width: 14, height: 14)
                        .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 2 }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(band.title).font(.subheadline).foregroundStyle(theme.ink)
                        Text("\(band.rangeLabel(in: unit)) \(unit.symbol)").font(.footnote).foregroundStyle(theme.ink2)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(pct)
                            .font(.body.weight(band == .inRange ? .bold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(theme.ink)
                        Text(time).font(.footnote).monospacedDigit().foregroundStyle(theme.ink2)
                    }
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(band.title), \(band.rangeLabel(in: unit)) \(unit.symbol)")
                .accessibilityValue("\(pct), \(time)")
                Hairline()
            }
        }
    }
}

// MARK: - AGP

private struct AGPSection: View {
    let agp: AGP
    let unit: GlucoseUnit
    let days: Int?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Glucose profile (AGP)", caption: days.map { "\($0) \($0 == 1 ? "day" : "days")" })
            if agp.hasPercentiles {
                AGPChart(agp: agp, unit: unit)
                    .frame(height: 220)
            } else {
                Text("Unavailable: percentiles need at least \(AGP.minimumDays) days with readings at each time of day. Choose 7 days or more.")
                    .font(.subheadline)
                    .foregroundStyle(theme.ink2)
                    .accessibilityIdentifier("agpUnavailable")
            }
            Text("Median line, 25–75% band and 5–95% band by time of day. Percentiles need at least \(AGP.minimumDays) days in each 5-minute slot; slots with fewer are left empty. Lines at \(GlucoseValue(mgdL: 70).formatted(in: unit)) and \(GlucoseValue(mgdL: 180).formatted(in: unit)) \(unit.symbol) are the standard range.")
                .font(.footnote)
                .foregroundStyle(theme.ink2)
        }
    }
}

struct AGPChart: View {
    let agp: AGP
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme

    /// Runs of adjacent bins that have percentiles, so a gap is never bridged.
    private var runs: [[AGP.Bin]] {
        var out: [[AGP.Bin]] = []
        var current: [AGP.Bin] = []
        for bin in agp.bins {
            if bin.hasPercentiles {
                current.append(bin)
            } else if !current.isEmpty {
                out.append(current)
                current = []
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    var body: some View {
        let width = Double(AGP.binMinutes)
        let v = { (mgdL: Double?) in GlucoseValue(mgdL: mgdL ?? 0).value(in: unit) }
        Chart {
            ForEach(agp.bins.filter(\.hasPercentiles)) { bin in
                RectangleMark(xStart: .value("Start", Double(bin.minuteOfDay)), xEnd: .value("End", Double(bin.minuteOfDay) + width),
                              yStart: .value("5th", v(bin.p5)), yEnd: .value("95th", v(bin.p95)))
                    .foregroundStyle(theme.ink.opacity(0.10))
                RectangleMark(xStart: .value("Start", Double(bin.minuteOfDay)), xEnd: .value("End", Double(bin.minuteOfDay) + width),
                              yStart: .value("25th", v(bin.p25)), yEnd: .value("75th", v(bin.p75)))
                    .foregroundStyle(theme.ink.opacity(0.22))
            }
            ForEach(Array(runs.enumerated()), id: \.offset) { index, run in
                ForEach(run) { bin in
                    LineMark(x: .value("Time", Double(bin.minuteOfDay) + width / 2), y: .value("Median", v(bin.p50)),
                             series: .value("Run", "median-\(index)"))
                        .foregroundStyle(theme.ink)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }
            }
            RuleMark(y: .value("Standard low", GlucoseValue(mgdL: 70).value(in: unit)))
                .foregroundStyle(theme.low)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            RuleMark(y: .value("Standard high", GlucoseValue(mgdL: 180).value(in: unit)))
                .foregroundStyle(theme.high)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .chartXScale(domain: 0...1440)
        .chartYScale(domain: ReportFormat.yDomain(agp.bins.compactMap(\.p95) + agp.bins.compactMap(\.p5), unit: unit))
        .chartXAxis { ReportFormat.hourAxis(theme) }
        .chartYAxis { ReportFormat.glucoseAxis(theme, unit: unit) }
        .accessibilityElement()
        .accessibilityLabel("Glucose profile by time of day")
        .accessibilityValue(ReportFormat.agpSummary(agp, unit: unit))
        .accessibilityIdentifier("agpChart")
    }
}

// MARK: - Formatting (display only; no statistics)

enum ReportFormat {
    static func percent(_ p: Double?) -> String {
        p.map { String(format: "%.1f%%", $0) } ?? "—"
    }

    /// "9 d 13 h", "14 h 5 min", "35 min".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let d = minutes / 1440, h = (minutes % 1440) / 60, m = minutes % 60
        if d > 0 { return h > 0 ? "\(d) d \(h) h" : "\(d) d" }
        if h > 0 { return m > 0 ? "\(h) h \(m) min" : "\(h) h" }
        return "\(m) min"
    }

    /// "14 days" or "23 hours", for "Compare with the … before".
    static func durationWords(_ seconds: TimeInterval) -> String {
        let days = (seconds / 86_400).rounded()
        if days >= 1, abs(seconds - days * 86_400) <= 3600 { return days == 1 ? "day" : "\(Int(days)) days" }
        return duration(seconds)
    }

    static func dayCount(_ interval: HalfOpenDateInterval) -> Int {
        max(1, Int((interval.duration / 86_400).rounded()))
    }

    /// "29 Nov – 12 Dec" in the report's time zone. The end is excluded, so the last day shown is
    /// the day of the last included instant.
    static func window(_ interval: HalfOpenDateInterval, timeZone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        style.timeZone = timeZone
        let first = interval.start.formatted(style)
        let last = interval.end.addingTimeInterval(-1).formatted(style)
        var time = Date.FormatStyle.dateTime.hour().minute()
        time.timeZone = timeZone
        if first == last { return "\(first), \(interval.start.formatted(time))–\(interval.end.formatted(time))" }
        return "\(first) \(interval.start.formatted(time)) – \(last) \(interval.end.formatted(time))"
    }

    static func statsCells(_ r: GlucoseReport, unit: GlucoseUnit) -> [StripCell] {
        let gmiNote: String
        let gmiValue: String
        switch r.gmi {
        case .available(let g):
            gmiValue = String(format: "%.1f%%", g)
            gmiNote = "estimate, not HbA1c"
        case .unavailable(let why):
            gmiValue = "—"
            gmiNote = why.description
        }
        return [
            StripCell(label: "Mean", value: r.mean?.formatted(in: unit) ?? "—", note: r.mean == nil ? "unavailable" : unit.symbol),
            StripCell(label: "SD", value: r.sdMgdL.map { GlucoseValue(mgdL: $0).formatted(in: unit) } ?? "—",
                      note: r.sdMgdL == nil ? "unavailable" : unit.symbol),
            StripCell(label: "CV", value: percent(r.cvPercent), note: r.cvPercent == nil ? "unavailable" : nil),
            StripCell(label: "GMI", value: gmiValue, note: gmiNote,
                      spoken: r.gmi.value == nil ? "unavailable" : nil),
        ]
    }

    static func yDomain(_ values: [Double], unit: GlucoseUnit) -> ClosedRange<Double> {
        let hi = max(250, (values.max() ?? 250) * 1.05)
        let lo = min(40, values.min() ?? 40)
        return GlucoseValue(mgdL: lo).value(in: unit)...GlucoseValue(mgdL: hi).value(in: unit)
    }

    static func hourAxis(_ theme: Theme) -> some AxisContent {
        AxisMarks(values: Array(stride(from: 0.0, through: 1440, by: 360))) { value in
            AxisGridLine().foregroundStyle(theme.hair)
            AxisValueLabel {
                Text(String(format: "%02d", Int((value.as(Double.self) ?? 0) / 60)))
            }
            .foregroundStyle(theme.ink2)
        }
    }

    static func glucoseAxis(_ theme: Theme, unit: GlucoseUnit) -> some AxisContent {
        AxisMarks(position: .trailing, values: [54.0, 70, 180, 250].map { GlucoseValue(mgdL: $0).value(in: unit) }) { value in
            AxisGridLine().foregroundStyle(theme.hair)
            AxisValueLabel {
                Text(String(format: unit == .mmolL ? "%.1f" : "%.0f", value.as(Double.self) ?? 0))
            }
            .foregroundStyle(theme.ink2)
        }
    }

    /// Spoken summary of the AGP: the median at four times of day and the number of empty slots.
    static func agpSummary(_ agp: AGP, unit: GlucoseUnit) -> String {
        let empty = agp.bins.filter { !$0.hasPercentiles }.count
        let points = [0, 72, 144, 216].map { k -> String in
            let bin = agp.bins[k]
            let time = String(format: "%02d:00", bin.minuteOfDay / 60)
            guard let m = bin.p50 else { return "\(time) unavailable" }
            return "\(time) median \(GlucoseValue(mgdL: m).formatted(in: unit))"
        }
        return points.joined(separator: ", ") + " \(unit.symbol). \(empty) of \(agp.bins.count) five-minute slots have too few days."
    }
}
