import AnalyticsCore
import Domain
import SwiftUI

/// Cycle replay (ADR 0017): what Loop reported at one past instant, its original forecast, the commands it
/// reported, and, when asked, what was measured afterwards. A recorder, not a simulator: nothing here is a dose,
/// a reason for a dose or proof that a command was delivered.
struct CycleReplayView: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @State private var model = ReplayModel()
    @State private var day = Date()
    @State private var hours = 6
    @State private var reveal = false
    /// PR 4: forecasts of earlier cycles beside the chosen one, and the reported IOB and COB lanes.
    @State private var showsEarlier = false
    @State private var earlierCount = ReplayForecastHistory.defaultCount
    @State private var showsLanes = true
    /// A tap that found no cycle: shown until the next choice.
    @State private var gapNote: String?
    @State private var focusApplied = false
    /// PR 6: the export sheet.
    @State private var exporting = false
    /// A time another screen asked to show (PR 3), nil when opened from Analysis.
    private let focus: Date?

    init(focus: Date? = nil) {
        self.focus = focus
        _day = State(initialValue: focus ?? Date())
    }

    private var timeZone: TimeZone { .current }
    private var calendar: Calendar { ReportModel.calendar(timeZone) }
    private var key: ReplayModel.DayKey { ReplayModel.key(loader: store.reportLoader, day: day, timeZone: timeZone) }

    var body: some View {
        AnalysisScreen(title: "Cycle replay") {
            dayBar
            controls
            content
            VStack(spacing: 0) {
                Hairline()
                DetailRow(title: "Search cycles", id: "replaySearchLink") { ReplaySearchView() }
            }
            Footnote("A record of what Loop uploaded, read from the saved data on this phone. It cannot show everything Loop knew, and it never says why Loop did something. Forecast errors compare a forecast with later readings; carbs, insulin and Loop's later actions also changed those readings.")
        }
        .task(id: key) {
            if let focus, !focusApplied {
                focusApplied = true
                model.request(focus: focus)
            }
            model.load(loader: store.reportLoader, key: key, freshness: store.freshnessPolicy)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    exporting = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(model.selected == nil || model.day == nil)
                .accessibilityIdentifier("replayExportButton")
            }
        }
        .sheet(isPresented: $exporting) {
            if let cycle = model.selected, let d = model.day {
                ReplayExportSheet(cycle: cycle, day: d)
            }
        }
        .onChange(of: model.selectedID) { gapNote = nil }
        .onChange(of: showsEarlier) { model.showEarlierForecasts(showsEarlier ? earlierCount : 0) }
        .onChange(of: earlierCount) { if showsEarlier { model.showEarlierForecasts(earlierCount) } }
    }

    // MARK: Day and controls

    private var dayBar: some View {
        let first = model.day?.firstDay ?? calendar.startOfDay(for: Date())
        let last = model.day?.lastDay ?? calendar.startOfDay(for: Date())
        let current = calendar.startOfDay(for: day)
        return HStack(spacing: 4) {
            StepButton(systemImage: "chevron.left", label: "Day before", isPossible: current > first, id: "replayPreviousDay") {
                moveDay(-1)
            }
            Spacer(minLength: 0)
            DatePicker("Day", selection: $day, in: first...max(first, last.addingTimeInterval(86_399)), displayedComponents: .date)
                .labelsHidden()
                .accessibilityLabel("Day")
                .accessibilityIdentifier("replayDayPicker")
            Spacer(minLength: 0)
            StepButton(systemImage: "chevron.right", label: "Day after", isPossible: current < last, id: "replayNextDay") {
                moveDay(1)
            }
        }
    }

    private func moveDay(_ offset: Int) {
        if let d = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: day)) { day = d }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Shown before the cycle", selection: $hours) {
                ForEach(ReplayModel.hourChoices, id: \.self) { Text("\($0) h").tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("replayHours")
            Toggle("Reveal outcome", isOn: $reveal)
                .foregroundStyle(theme.ink)
                .accessibilityHint("Shows what was measured and logged after the chosen cycle")
                .accessibilityIdentifier("replayReveal")
            Toggle("Earlier forecasts", isOn: $showsEarlier)
                .foregroundStyle(theme.ink)
                .accessibilityHint("Draws the forecasts of the cycles before the chosen one, for comparison")
                .accessibilityIdentifier("replayEarlier")
            if showsEarlier {
                Stepper("\(earlierCount) cycles before", value: $earlierCount, in: 1...ReplayForecastHistory.maxCount)
                    .foregroundStyle(theme.ink)
                    .accessibilityIdentifier("replayEarlierCount")
            }
            Toggle("IOB and COB lanes", isOn: $showsLanes)
                .foregroundStyle(theme.ink)
                .accessibilityHint("Shows IOB and COB as reported by Loop under the chart")
                .accessibilityIdentifier("replayLanes")
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if let d = model.day, d.key.scope == key.scope, d.key.isSynthetic == key.isSynthetic {
            if model.isLoading { Text("Updating…").font(.footnote).foregroundStyle(theme.ink2) }
            notes(d)
            if d.window.cycles.isEmpty {
                UnavailableNote(title: "No Loop telemetry in this period",
                                detail: d.window.deviceOnly.isEmpty
                                    ? "No Loop upload is saved for \(AnalysisFormat.day(d.interval.start, d.timeZone)). No cycle is shown where none was reported."
                                    : "\(AnalysisFormat.count(d.window.deviceOnly.count, "upload has", "uploads have")) no Loop section. They are not cycles.")
            } else if let cycle = model.selected {
                dayView(d, cycle: cycle)
            }
        } else if let failure = model.failure {
            NoteView(kind: .error, systemImage: "exclamationmark.octagon", title: "Cycle replay unavailable", detail: failure)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Reading the day…").foregroundStyle(theme.ink2)
            }
            .padding(.vertical, 24)
        }
    }

    @ViewBuilder
    private func notes(_ d: ReplayDay) -> some View {
        if store.isOffline {
            NoteView(kind: .warning, systemImage: "wifi.slash", title: "Offline",
                     detail: "Showing saved data" + (store.lastSuccessfulSync.map { ", last synced \(AnalysisFormat.dayTime($0, d.timeZone))" } ?? "") + ".")
        }
        switch d.deviceStatusCoverage {
        case .partial:
            NoteView(kind: .warning, systemImage: "clock.arrow.circlepath", title: "Part of this day is not downloaded yet",
                     detail: "Loop uploads are saved from \(AnalysisFormat.dayTime(d.coverage.deviceStatus!.start, d.timeZone)). Earlier ones may exist on the server.")
        case .unknown where !d.key.isSynthetic:
            NoteView(kind: .warning, systemImage: "clock.arrow.circlepath", title: "Download not finished",
                     detail: "It is not known yet how far back Loop uploads are saved.")
        default:
            EmptyView()
        }
        if d.isTruncated {
            NoteView(kind: .warning, systemImage: "scissors", title: "Not every upload is shown",
                     detail: "This day holds more uploads than are read at once.")
        }
    }

    @ViewBuilder
    private func dayView(_ d: ReplayDay, cycle: ReplayCycle) -> some View {
        let unit = store.unit
        let cycles = d.window.cycles
        let index = model.selectedIndex ?? 0
        let history = showsEarlier && model.history?.anchorID == cycle.id ? model.history : nil
        ReplayChart(day: d, cycle: cycle, detail: model.detail?.cycleID == cycle.id ? model.detail : nil, hours: hours,
                    reveal: reveal, unit: unit, earlier: history?.forecasts ?? [], showsLanes: showsLanes) { date in
            pick(date, in: cycles, zone: d.timeZone)
        }
        if showsEarlier {
            Footnote(history.map { earlierNote($0) } ?? "Reading the earlier forecasts…").accessibilityIdentifier("replayEarlierNote")
        }
        if let gapNote {
            Footnote(gapNote).accessibilityIdentifier("replayGapNote")
        }
        if let f = model.focus, f.cycleAt == cycle.anchor.anchorAt {
            Footnote(focusNote(f, zone: d.timeZone)).accessibilityIdentifier("replayFocusNote")
        }
        scrubber(cycles: cycles, index: index, zone: d.timeZone)
        CycleInspectorView(cycle: cycle, detail: model.detail?.cycleID == cycle.id ? model.detail : nil, day: d, unit: unit)
        ReplayContextSection(context: model.detail?.cycleID == cycle.id ? model.detail?.context : nil, anchor: cycle.anchor.anchorAt,
                             unit: unit, zone: d.timeZone)
        ReplayNoteSection(cycle: cycle)
        ReplayOutcomeSection(cycle: cycle, detail: model.detail?.cycleID == cycle.id ? model.detail : nil, reveal: reveal,
                             unit: unit, zone: d.timeZone)
        VStack(spacing: 0) {
            Hairline()
            DetailRow(title: "Evidence and timestamps", id: "replayEvidenceRow") {
                ReplayEvidenceView(cycle: cycle, detail: model.detail?.cycleID == cycle.id ? model.detail : nil, zone: d.timeZone)
            }
            if !cycle.alternates.isEmpty {
                Hairline()
                DetailRow(title: "Other uploads", value: "\(cycle.alternates.count)", id: "replayOtherUploadsRow") {
                    ReplayOtherUploadsView(cycle: cycle, unit: unit, zone: d.timeZone)
                }
            }
        }
        Footnote("\(AnalysisFormat.count(d.window.reportedCycleCount, "reported cycle", "reported cycles")) on this day"
                 + (cycles.count > d.window.reportedCycleCount ? ", \(AnalysisFormat.count(cycles.count - d.window.reportedCycleCount, "upload", "uploads")) without a cycle time" : "")
                 + ". Times in \(d.timeZone.identifier).")
    }

    private func scrubber(cycles: [ReplayCycle], index: Int, zone: TimeZone) -> some View {
        let binding = Binding<Double>(
            get: { Double(index) },
            set: { value in
                let i = min(max(Int(value.rounded()), 0), cycles.count - 1)
                if cycles[i].id != model.selectedID { model.select(cycles[i].id) }
            }
        )
        return HStack(spacing: 4) {
            StepButton(systemImage: "chevron.left", label: "Cycle before", isPossible: index > 0, id: "replayPreviousCycle") { model.step(-1) }
            if cycles.count > 1 {
                Slider(value: binding, in: 0...Double(cycles.count - 1), step: 1)
                    .accessibilityLabel("Cycle")
                    .accessibilityValue("\(index + 1) of \(cycles.count), \(AnalysisFormat.time(cycles[index].anchor.anchorAt, zone))")
                    .accessibilityIdentifier("replayScrubber")
            } else {
                Spacer()
            }
            StepButton(systemImage: "chevron.right", label: "Cycle after", isPossible: index < cycles.count - 1, id: "replayNextCycle") { model.step(1) }
        }
    }

    private func earlierNote(_ h: ReplayForecastHistory) -> String {
        var parts = ["\(AnalysisFormat.count(h.forecasts.count, "earlier forecast", "earlier forecasts")) shown"]
        if h.cyclesFound < h.requested { parts.append("only \(AnalysisFormat.count(h.cyclesFound, "reported cycle", "reported cycles")) earlier on this day") }
        if h.notStored > 0 { parts.append("\(h.notStored) without a stored forecast") }
        if h.rejected > 0 { parts.append("\(h.rejected) rejected as not readable") }
        if h.skippedUploadOnly > 0 { parts.append("\(AnalysisFormat.count(h.skippedUploadOnly, "upload", "uploads")) without a cycle time left out") }
        return parts.joined(separator: "; ") + "."
    }

    private func focusNote(_ f: ReplayFocus, zone: TimeZone) -> String {
        let asked = AnalysisFormat.time(f.requested, zone)
        let offset = f.cycleAt.timeIntervalSince(f.requested)
        guard abs(offset) >= 1 else { return "Opened at \(asked), a reported cycle time." }
        let distance = ReplayFormat.age(abs(offset)) + (offset < 0 ? " before" : " after")
        return f.isGap
            ? "No upload near \(asked). The nearest is shown, \(distance)."
            : "Opened at \(asked); the nearest cycle is \(distance)."
    }

    private func pick(_ date: Date, in cycles: [ReplayCycle], zone: TimeZone) {
        switch ReplayBuilder.pick(near: date, in: cycles) {
        case .cycle(let i, _):
            model.select(cycles[i].id)
            gapNote = nil
        case .gap(let previous, let next):
            let before = previous.map { "before \(AnalysisFormat.time(cycles[$0].anchor.anchorAt, zone))" }
            let after = next.map { "after \(AnalysisFormat.time(cycles[$0].anchor.anchorAt, zone))" }
            let near = [before, after].compactMap { $0 }.joined(separator: ", ")
            gapNote = "No upload at \(AnalysisFormat.time(date, zone))." + (near.isEmpty ? "" : " Nearest: \(near). Use the arrows to choose one.")
        }
    }
}

// MARK: - Outcome

/// The chosen cycle's forecast against later readings, only when the outcome is revealed (`replay.outcome` v1).
struct ReplayOutcomeSection: View {
    let cycle: ReplayCycle
    let detail: ReplayDetail?
    let reveal: Bool
    let unit: GlucoseUnit
    let zone: TimeZone
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Outcome", caption: "+15 / +30 / +60 / +120 min")
            if !reveal {
                Footnote("Hidden. Turn on Reveal outcome to compare this forecast with what was measured later.")
            } else if let detail {
                ValueTable(headers: ["Forecast", "Measured", "Forecast − measured"], rows: detail.outcomes.map { row($0) }, columnWidth: 82)
                    .accessibilityIdentifier("replayOutcome")
                ValueTable(headers: ["Target", "Measured from"],
                           rows: detail.outcomes.map { ValueTable.Row(name: "+\($0.horizonMinutes) min",
                                                                       values: [ReplayFormat.seconds($0.targetAt, zone), ReplayFormat.measured($0, zone)]) },
                           columnWidth: 150)
                    .accessibilityIdentifier("replayMatching")
                Footnote(notes(detail))
                Footnote(later(detail.later))
                    .accessibilityIdentifier("replayLater")
            } else {
                Text("Reading…").font(.footnote).foregroundStyle(theme.ink2)
            }
        }
    }

    private func row(_ o: ReplayOutcome) -> ValueTable.Row {
        if let reason = o.unavailable, o.forecastMgdL == nil {
            return ValueTable.Row(name: "+\(o.horizonMinutes) min", values: ["—", "—", ReplayFormat.outcomeReason(reason)])
        }
        return ValueTable.Row(name: "+\(o.horizonMinutes) min", values: [
            AnalysisFormat.glucose(o.forecastMgdL, unit),
            o.actualMgdL.map { AnalysisFormat.glucose($0, unit) } ?? (o.unavailable.map(ReplayFormat.outcomeReason) ?? "—"),
            AnalysisFormat.signed(o.signedErrorMgdL, unit),
        ])
    }

    private func notes(_ d: ReplayDetail) -> String {
        var parts = ["In \(unit.symbol). Positive: the forecast was higher than measured.",
                     "Measured on the line between readings at most 10 minutes apart, else from the nearest reading within 150 s."]
        if d.forecast?.intervalIsAssumed == true { parts.append("Forecast points are taken as 5 minutes apart; this is not yet verified.") }
        if !d.forecastSpacingChecked { parts.append("This forecast was saved by an older version and may have values at the wrong time. It is checked again when downloaded again.") }
        if cycle.anchor.kind == .uploadOnly { parts.append("No cycle time, so no comparison.") }
        return parts.joined(separator: " ")
    }

    private func later(_ l: ReplayLaterEntries) -> String {
        if l.isEmpty { return l.isCovered ? "Logged in the two hours after: none." : "Logged in the two hours after: not known, not all downloaded." }
        var parts: [String] = []
        if !l.carbs.isEmpty { parts.append(AnalysisFormat.count(l.carbs.count, "carb entry", "carb entries")) }
        if !l.manualBoluses.isEmpty { parts.append(AnalysisFormat.count(l.manualBoluses.count, "manual bolus", "manual boluses")) }
        if !l.automaticBoluses.isEmpty { parts.append(AnalysisFormat.count(l.automaticBoluses.count, "automatic bolus", "automatic boluses")) }
        if l.unquantifiedBoluses > 0 { parts.append(AnalysisFormat.count(l.unquantifiedBoluses, "bolus without amount", "boluses without amount")) }
        if !l.overrides.isEmpty { parts.append(AnalysisFormat.count(l.overrides.count, "override", "overrides")) }
        return "Logged in the two hours after: " + parts.joined(separator: ", ") + ". Listed only; they may have changed what was measured."
    }
}

// MARK: - Evidence

/// Every time behind the chosen cycle, and how it was chosen among its uploads.
struct ReplayEvidenceView: View {
    let cycle: ReplayCycle
    let detail: ReplayDetail?
    let zone: TimeZone

    private var rows: [ValueTable.Row] {
        let t = cycle.original
        func time(_ d: Date?) -> String { d.map { ReplayFormat.seconds($0, zone) } ?? "not reported" }
        var out: [ValueTable.Row] = [
            ValueTable.Row(name: "Cycle time", values: [cycle.anchor.kind == .reportedCycle ? time(t.loopAt) : "not reported"]),
            ValueTable.Row(name: "Upload time", values: [time(t.uploadedAt)]),
            ValueTable.Row(name: "IOB time", values: [t.iob == nil ? "no IOB" : t.iobAt == nil ? "upload time used" : time(t.iobAt)]),
            ValueTable.Row(name: "COB time", values: [t.cob == nil ? "no COB" : t.cobAt == nil ? "upload time used" : time(t.cobAt)]),
            ValueTable.Row(name: "Command time", values: [t.enactedRate == nil ? "no command" : time(t.enactedAt)]),
            ValueTable.Row(name: "Pump clock", values: [t.hasPump ? time(t.pumpClock) : "no pump section"]),
        ]
        out.append(ValueTable.Row(name: "Loop", values: [[t.loopName, t.loopVersion].compactMap { $0 }.joined(separator: " ").nonEmpty ?? "not reported"]))
        out.append(ValueTable.Row(name: "Device", values: [cycle.anchor.sourceDiscriminator ?? "not reported"]))
        out.append(ValueTable.Row(name: "Pump", values: [t.hasPump ? ([t.pumpManufacturer, t.pumpModel].compactMap { $0 }.joined(separator: " ").nonEmpty ?? "model not reported") : "no pump section"]))
        if let f = detail?.forecast {
            out.append(ValueTable.Row(name: "Forecast start", values: [time(f.startAt)]))
            out.append(ValueTable.Row(name: "Forecast end", values: [time(f.endAt)]))
        }
        if let r = detail?.reading {
            out.append(ValueTable.Row(name: "Reading before", values: [time(r.sample.measuredAt)]))
        }
        out.append(ValueTable.Row(name: "Uploads", values: [cycle.alternates.isEmpty ? "1" : "\(cycle.uploadCount), earliest shown"]))
        for (i, a) in cycle.alternates.enumerated() {
            out.append(ValueTable.Row(name: "Later upload \(i + 1)", values: [time(a.uploadedAt)]))
        }
        return out
    }

    var body: some View {
        AnalysisScreen(title: "Evidence", note: "Times as uploaded, in \(zone.identifier). The shown upload is the earliest kept by the server; a later edit may have replaced the first version.") {
            ValueTable(headers: ["Time"], rows: rows, columnWidth: 150)
                .accessibilityIdentifier("replayEvidence")
            ForEach(ReplayFormat.flagLines(cycle, zone), id: \.self) { Footnote($0) }
            Footnote("Values of later uploads are not merged into the shown one. Comparing them is planned.")
        }
    }
}
