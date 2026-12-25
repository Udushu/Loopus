import AnalyticsCore
import Domain
import SwiftUI

/// The second layer of the inspector (ADR 0017, PR 3): what the saved data says about the cycle's time, read now.
/// Kept apart from what the upload reported. A profile uploaded later may describe the time without Loop having had it.
struct ReplayContextSection: View {
    let context: ReplayContext?
    let anchor: Date
    let unit: GlucoseUnit
    let zone: TimeZone
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Context from the saved data", caption: "read now")
            if let context {
                RuledStrip(cells: cells(context), perRow: 2)
                    .accessibilityIdentifier("replayContext")
                if context.profileProvenance == .uploadedAfter {
                    Label("This profile was uploaded after the cycle. It describes the time, but Loop may not have had it then.",
                          systemImage: "flag")
                        .font(.footnote)
                        .foregroundStyle(theme.ink)
                        .accessibilityIdentifier("replayProfileLate")
                }
                Footnote("Profile, schedule, override and temp basal as found in the saved data now. A record changed or uploaded later may differ from what Loop used. Nothing here is a setting to change.")
            } else {
                Text("Reading…").font(.footnote).foregroundStyle(theme.ink2)
            }
        }
    }

    private func cells(_ c: ReplayContext) -> [StripCell] {
        [profileCell(c), scheduleCell(c), overrideCell(c), tempCell(c)]
    }

    private func profileCell(_ c: ReplayContext) -> StripCell {
        guard let p = c.profile else { return StripCell(label: "Profile", value: "—", note: "none known for this time") }
        var notes: [String] = []
        if let start = p.startAt { notes.append("in effect from \(AnalysisFormat.dayTime(start, zone))") }
        switch c.profileProvenance {
        case .uploadedAfter?: notes.append("uploaded \(c.profileUploadedAt.map { AnalysisFormat.dayTime($0, zone) } ?? "later"), after the cycle")
        case .uploadTimeUnknown?: notes.append("upload time not reported")
        case .uploadedBefore?, nil: break
        }
        return StripCell(label: "Profile", value: p.name, note: notes.joined(separator: ", "))
    }

    private func scheduleCell(_ c: ReplayContext) -> StripCell {
        guard c.profile != nil else { return StripCell(label: "Scheduled basal", value: "—", note: "no profile known") }
        let target = c.target.map { "correction range \($0.label(in: unit)) \(unit.symbol)" } ?? "no correction range"
        guard let rate = c.scheduledBasal else { return StripCell(label: "Scheduled basal", value: "—", note: "not in the profile; \(target)") }
        return StripCell(label: "Scheduled basal", value: LiveFormat.rate(rate), unit: "U/h", note: "scheduled, not delivered; \(target)")
    }

    private func overrideCell(_ c: ReplayContext) -> StripCell {
        guard let o = c.override else {
            return StripCell(label: "Override", value: c.treatmentsCovered ? "None logged" : "—",
                             note: c.treatmentsCovered ? nil : "not known: treatments not downloaded")
        }
        var notes = ["logged from \(AnalysisFormat.time(o.start, zone))"]
        notes.append(o.end.map { "until \(AnalysisFormat.time($0, zone))" } ?? "no end logged")
        if let low = o.targetLow, let high = o.targetHigh { notes.append("range \(TargetRange(low: low, high: high).label(in: unit)) \(unit.symbol)") }
        return StripCell(label: "Override", value: o.name ?? "Unnamed", note: notes.joined(separator: ", "))
    }

    private func tempCell(_ c: ReplayContext) -> StripCell {
        guard let t = c.loggedTempBasal else {
            return StripCell(label: "Logged temp basal", value: c.treatmentsCovered ? "None running" : "—",
                             note: c.treatmentsCovered ? nil : "not known: treatments not downloaded")
        }
        var notes = ["from \(AnalysisFormat.time(t.start, zone)), \(LiveFormat.duration(minutes: t.durationMinutes)) as logged"]
        if let amount = t.amount { notes.append("\(LiveFormat.units(amount)) U as logged") }
        notes.append("not proof of delivery")
        return StripCell(label: "Logged temp basal", value: t.isSuspend ? "Suspend" : LiveFormat.rate(t.rate),
                         unit: t.isSuspend ? nil : "U/h", note: notes.joined(separator: ", "))
    }
}

/// The later uploads of one cycle, each beside the shown one, field by field. Nothing is merged.
struct ReplayOtherUploadsView: View {
    let cycle: ReplayCycle
    let unit: GlucoseUnit
    let zone: TimeZone

    var body: some View {
        AnalysisScreen(title: "Other uploads",
                       note: "The same cycle time from the same device, uploaded again. The earliest is shown everywhere else. Only values that differ are listed.") {
            ForEach(Array(cycle.alternates.enumerated()), id: \.offset) { i, upload in
                let fields = ReplayContextJoin.differences(upload, from: cycle.original)
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(title: "Upload \(i + 2)", caption: "at \(ReplayFormat.seconds(upload.uploadedAt, zone))")
                    if fields.isEmpty {
                        Footnote("Same reported values as the shown upload.")
                    } else {
                        ValueTable(headers: ["Shown upload", "This upload"],
                                   rows: fields.map { ValueTable.Row(name: ReplayFormat.fieldName($0),
                                                                     values: [ReplayFormat.value($0, cycle.original, unit, zone),
                                                                              ReplayFormat.value($0, upload, unit, zone)]) },
                                   columnWidth: 120)
                    }
                }
                .accessibilityIdentifier("replayOtherUpload")
            }
        }
    }
}

extension ReplayFormat {
    static func fieldName(_ f: ReplayField) -> String {
        switch f {
        case .iob: "IOB"
        case .cob: "COB"
        case .eventual: "Eventual"
        case .forecast: "Forecast"
        case .command: "Temp basal command"
        case .automaticBolus: "Automatic bolus"
        case .failure: "Failure"
        case .pump: "Pump"
        }
    }

    /// One reported value of an upload, as shown in the comparison of uploads.
    static func value(_ f: ReplayField, _ t: ReplayTelemetry, _ unit: GlucoseUnit, _ zone: TimeZone) -> String {
        switch f {
        case .iob: return t.iob.map { "\(signedUnits($0)) U" + (t.iobAt.map { " at \(seconds($0, zone))" } ?? "") } ?? "not reported"
        case .cob: return t.cob.map { "\(LiveFormat.grams($0)) g" + (t.cobAt.map { " at \(seconds($0, zone))" } ?? "") } ?? "not reported"
        case .eventual: return t.eventualMgdL.map { "\(GlucoseValue(mgdL: $0).formatted(in: unit)) \(unit.symbol)" } ?? "not reported"
        case .forecast:
            switch t.forecast {
            case .notStored: return "not stored"
            case .stored: return "stored"
            }
        case .command:
            guard let rate = t.enactedRate else { return "none reported" }
            var parts = ["\(LiveFormat.rate(rate)) U/h"]
            if let at = t.enactedAt { parts.append("at \(seconds(at, zone))") }
            if let d = t.enactedDurationAsUploaded { parts.append("duration \(number(d)) as uploaded") }
            if let r = t.enactedReceived { parts.append(r ? "receipt reported" : "receipt not reported") }
            return parts.joined(separator: ", ")
        case .automaticBolus: return t.enactedBolusVolume.map { "\(LiveFormat.units($0)) U command" } ?? "not reported"
        case .failure:
            guard t.failureReason != nil else { return "none reported" }
            return displayableFailureText(t.failureReason)
        case .pump:
            guard t.hasPump else { return "no pump section" }
            var parts = [t.suspended.map { $0 ? "suspended" : "not suspended" } ?? "suspension not reported"]
            if t.bolusing == true { parts.append("bolusing") }
            if let r = t.reservoir { parts.append("reservoir \(number(r)) U") }
            return parts.joined(separator: ", ")
        }
    }

    static func displayableFailureText(_ reason: String?) -> String {
        ReplayBuilder.displayableFailure(reason).map { "“\($0)”" } ?? "reported, details not shown"
    }

    /// "12:30:00 → 12:28:10 and 12:33:10".
    static func measured(_ o: ReplayOutcome, _ zone: TimeZone) -> String {
        guard !o.measuredAt.isEmpty else { return o.unavailable.map(outcomeReason) ?? "—" }
        let times = o.measuredAt.map { seconds($0, zone) }
        switch o.method {
        case .timeline?:
            return times.count == 1 ? "reading at \(times[0])" : "line between \(times.joined(separator: " and "))"
        case .nearestReading?:
            return "nearest reading, \(times[0])"
        case nil:
            return "—"
        }
    }
}

extension String {
    /// Nil for an empty string, for "not reported" fallbacks.
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// Opens cycle replay at a past time from another history screen (ADR 0017, PR 3). The nearest reported
/// cycle is chosen and its distance from the time is shown.
struct ReplayLinkRow: View {
    let at: Date
    var title = "Open in cycle replay"
    var id = "replayLink"

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            DetailRow(title: title, id: id) { CycleReplayView(focus: at) }
        }
    }
}
