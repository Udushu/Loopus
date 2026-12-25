import AnalyticsCore
import Domain
import SwiftUI

/// What one upload reported, as it was reported (ADR 0017). Two layers are kept apart: values reported in the
/// snapshot, and context read from the cache now. Nothing here says why Loop did something, and a command is
/// never shown as delivered.
struct CycleInspectorView: View {
    let cycle: ReplayCycle
    let detail: ReplayDetail?
    let day: ReplayDay
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme

    private var t: ReplayTelemetry { cycle.original }
    private var anchor: Date { cycle.anchor.anchorAt }
    private var zone: TimeZone { day.timeZone }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(ReplayFormat.anchorLine(cycle, zone)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                Text(ReplayFormat.sourceLine(cycle)).font(.footnote).foregroundStyle(theme.ink2)
                ForEach(ReplayFormat.flagLines(cycle, zone), id: \.self) { line in
                    Label(line, systemImage: "flag").font(.footnote).foregroundStyle(theme.ink)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("replayAnchor")
            SectionTitle(title: "Reported in this upload")
            RuledStrip(cells: cells, perRow: 3)
                .accessibilityIdentifier("replayInspector")
            Footnote("Glucose is the CGM reading before the cycle, from the cache: not necessarily the one Loop used. Commands are what Loop reported sending, not proof of delivery.")
        }
    }

    private var cells: [StripCell] {
        [glucoseCell, iobCell, cobCell, forecastCell, commandCell, bolusCell, pumpCell, statusCell]
    }

    private var glucoseCell: StripCell {
        guard let r = detail?.reading else {
            return StripCell(label: "Glucose before", value: "—", note: detail == nil ? "reading…" : "no reading in the hour before")
        }
        let age = ReplayFormat.age(r.age)
        let note = r.freshness == .stale || r.freshness == .warning ? "\(age) before, \(r.freshness.title.lowercased())" : "\(age) before"
        return StripCell(label: "Glucose before", value: r.sample.glucose.formatted(in: unit), unit: unit.symbol, note: note)
    }

    private var iobCell: StripCell {
        guard let iob = t.iob, let time = t.iobTime else { return StripCell(label: "IOB", value: "—", note: "not reported") }
        return StripCell(label: "IOB", value: ReplayFormat.signedUnits(iob), unit: "U", note: ReplayFormat.fieldTime(time, anchor: anchor, zone),
                         spoken: "\(iob < 0 ? "minus " : "")\(LiveFormat.units(abs(iob))) units")
    }

    private var cobCell: StripCell {
        guard let cob = t.cob, let time = t.cobTime else { return StripCell(label: "COB", value: "—", note: "not reported") }
        return StripCell(label: "COB", value: LiveFormat.grams(cob), unit: "g", note: ReplayFormat.fieldTime(time, anchor: anchor, zone))
    }

    private var forecastCell: StripCell {
        switch t.forecast {
        case .notStored:
            return StripCell(label: "Forecast", value: "—", note: "not stored")
        case .stored:
            guard let detail else { return StripCell(label: "Forecast", value: "…", note: "reading") }
            guard let f = detail.forecast, let last = f.valuesMgdL.last else {
                return StripCell(label: "Forecast", value: "—", note: detail.forecastIssue == nil ? "not stored" : "rejected: not readable")
            }
            return StripCell(label: "Forecast", value: GlucoseValue(mgdL: last).formatted(in: unit), unit: unit.symbol,
                             note: "at \(AnalysisFormat.time(f.endAt, zone)), last value")
        }
    }

    private var commandCell: StripCell {
        guard let rate = t.enactedRate else { return StripCell(label: "Temp basal", value: "—", note: "no command reported") }
        var notes = ["command"]
        if let at = t.enactedAt { notes.append("at \(ReplayFormat.seconds(at, zone))") }
        if let received = t.enactedReceived { notes.append(received ? "pump receipt reported" : "pump receipt not reported") }
        if let duration = t.enactedDurationAsUploaded { notes.append("duration \(ReplayFormat.number(duration)) as uploaded, unit not verified") }
        return StripCell(label: "Temp basal", value: LiveFormat.rate(rate), unit: "U/h", note: notes.joined(separator: ", "))
    }

    private var bolusCell: StripCell {
        guard let volume = t.enactedBolusVolume else { return StripCell(label: "Automatic bolus", value: "—", note: "not reported") }
        return StripCell(label: "Automatic bolus", value: LiveFormat.units(volume), unit: "U", note: "command, not counted as given")
    }

    private var pumpCell: StripCell {
        guard t.hasPump else { return StripCell(label: "Pump", value: "—", note: "no pump section") }
        var parts: [String] = []
        switch t.suspended {
        case true?: parts.append("suspended")
        case false?: parts.append("not suspended")
        case nil: parts.append("suspension not reported")
        }
        if t.bolusing == true { parts.append("bolusing") }
        if let r = t.reservoir { parts.append("reservoir \(ReplayFormat.number(r)) U") }
        if let clock = t.pumpClock { parts.append("pump clock \(ReplayFormat.seconds(clock, zone))") }
        return StripCell(label: "Pump", value: t.suspended == true ? "Suspended" : "Reported", note: parts.joined(separator: ", "))
    }

    private var statusCell: StripCell {
        if t.failureReason != nil {
            let shown = ReplayBuilder.displayableFailure(t.failureReason)
            return StripCell(label: "Status", value: "Failure reported", note: shown.map { "“\($0)”" } ?? "details not shown")
        }
        return StripCell(label: "Status", value: "—", note: "no failure reason reported; not proof of success")
    }
}

// MARK: - Formatting (display only)

enum ReplayFormat {
    static func seconds(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute().second()
        style.timeZone = zone
        return date.formatted(style)
    }

    static func number(_ v: Double) -> String {
        v.rounded() == v ? String(format: "%.0f", v) : String(format: "%.1f", v)
    }

    static func signedUnits(_ v: Double) -> String { v < 0 ? "−" + LiveFormat.units(-v) : LiveFormat.units(v) }

    /// "45 s", "4 min", "1 h 5 min".
    static func age(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "\(Int(seconds.rounded())) s" : LiveFormat.duration(minutes: seconds / 60)
    }

    static func anchorLine(_ c: ReplayCycle, _ zone: TimeZone) -> String {
        switch c.anchor.kind {
        case .reportedCycle:
            "Reported cycle \(seconds(c.anchor.anchorAt, zone)) · uploaded \(seconds(c.anchor.uploadedAt, zone))"
        case .uploadOnly:
            "Upload time only, cycle time not reported · uploaded \(seconds(c.anchor.uploadedAt, zone))"
        }
    }

    static func sourceLine(_ c: ReplayCycle) -> String {
        let t = c.original
        var parts: [String] = []
        if let name = t.loopName { parts.append([name, t.loopVersion].compactMap { $0 }.joined(separator: " ")) }
        parts.append(c.anchor.sourceDiscriminator ?? "device not reported")
        parts.append(c.alternates.isEmpty ? "one upload" : "earliest of \(c.uploadCount) uploads")
        return "Source: " + parts.joined(separator: " · ")
    }

    static func flagLines(_ c: ReplayCycle, _ zone: TimeZone) -> [String] {
        ReplayFlag.allCases.filter { c.flags.contains($0) }.map { flag in
            switch flag {
            case .sourceNotReported: "No device reported: other uploads cannot be shown to be this cycle."
            case .timestampSharedWithOtherSource: "Another upload reports a cycle at the same time. Kept apart."
            case .repeatsEarlierCycleTime:
                "Repeats the cycle time \(c.repeatedCycleAt.map { seconds($0, zone) } ?? "") with a new failure. Not a new cycle."
            case .uploadedBeforeCycleTime: "Uploaded before its cycle time: a clock may be off."
            }
        }
    }

    /// The time of a reported value against the anchor.
    static func fieldTime(_ time: ReplayFieldTime, anchor: Date, _ zone: TimeZone) -> String {
        let clock = seconds(time.at, zone)
        switch time.basis {
        case .uploadTimeFallback: return "no own time; upload \(clock)"
        case .reported: return time.isAfter(anchor) ? "at \(clock), reported later" : "at \(clock)"
        }
    }

    static func outcomeReason(_ reason: ReplayOutcome.Unavailable) -> String {
        switch reason {
        case .uploadOnly: "no cycle time"
        case .noForecast: "no forecast"
        case .beyondForecast: "past the forecast"
        case .notYetObserved: "not yet observed"
        case .noReading: "no reading"
        }
    }

    static func method(_ m: ForecastMatching.Method?, _ zone: TimeZone) -> String? {
        switch m {
        case .timeline?: "on the glucose line"
        case .nearestReading(let at)?: "nearest reading, \(seconds(at, zone))"
        case nil: nil
        }
    }
}
