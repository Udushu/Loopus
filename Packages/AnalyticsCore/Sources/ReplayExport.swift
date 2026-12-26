import Domain
import Foundation

/// One cycle as it is exported (ADR 0017, PR 6).
public struct ReplayExportCycle: Sendable, Hashable {
    public let cycle: ReplayCycle
    /// The cycle's original forecast, nil when none was stored or it was rejected.
    public let forecast: ReplayForecast?
    public let forecastRejected: Bool
    public let outcomes: [ReplayOutcome]
    /// The owner's note; written only when the export includes notes.
    public let note: String?

    public init(cycle: ReplayCycle, forecast: ReplayForecast?, forecastRejected: Bool, outcomes: [ReplayOutcome], note: String?) {
        self.cycle = cycle
        self.forecast = forecast
        self.forecastRejected = forecastRejected
        self.outcomes = outcomes
        self.note = note
    }
}

/// Read-only export of replayed cycles as CSV (ADR 0017, PR 6), in the conventions of `CSVExport` (ADR 0007):
/// RFC 4180, formula-safe text, UTC and local times, glucose in mg/dL. Pure formatting, no file or network access.
///
/// Never written: tokens, the Nightscout host or address, opaque record IDs, the device name, raw JSON, treatment
/// notes. A failure reason is written only as `ReplayBuilder.displayableFailure` shows it. The owner's notes only
/// when `includeNotes` is true.
public enum ReplayExport {
    public static let formatVersion = 1

    public struct Context: Sendable, Hashable {
        public let range: HalfOpenDateInterval
        public let timeZone: TimeZone
        public let generatedAt: Date
        public let isSynthetic: Bool
        /// The unit shown on screen. The files are always in mg/dL.
        public let displayUnit: GlucoseUnit
        public let coverage: HalfOpenDateInterval?
        public let treatmentsCoverage: HalfOpenDateInterval?
        public let includeNotes: Bool
        /// Some uploads of the range were not read: cycles may be missing.
        public let isTruncated: Bool

        public init(range: HalfOpenDateInterval, timeZone: TimeZone, generatedAt: Date, isSynthetic: Bool, displayUnit: GlucoseUnit,
                    coverage: HalfOpenDateInterval?, treatmentsCoverage: HalfOpenDateInterval?, includeNotes: Bool, isTruncated: Bool) {
            self.range = range
            self.timeZone = timeZone
            self.generatedAt = generatedAt
            self.isSynthetic = isSynthetic
            self.displayUnit = displayUnit
            self.coverage = coverage
            self.treatmentsCoverage = treatmentsCoverage
            self.includeNotes = includeNotes
            self.isTruncated = isTruncated
        }
    }

    /// The files, by name: cycles, forecasts, outcomes and summary.
    public static func files(_ cycles: [ReplayExportCycle], context: Context) -> [(name: String, text: String)] {
        let sorted = cycles.sorted { ($0.cycle.anchor.anchorAt, $0.cycle.id) < ($1.cycle.anchor.anchorAt, $1.cycle.id) }
        return [
            ("cycles", self.cycles(sorted, context: context)),
            ("forecasts", forecasts(sorted, context: context)),
            ("outcomes", outcomes(sorted, context: context)),
            ("summary", summary(sorted, context: context)),
        ]
    }

    /// One row per cycle: what the chosen upload reported, each value with its time and how that time is known.
    public static func cycles(_ cycles: [ReplayExportCycle], context: Context) -> String {
        let clock = Clock(timeZone: context.timeZone)
        var header = ["anchor_utc", "anchor_local", "anchor_kind", "uploaded_utc", "upload_count", "loop", "loop_version",
                      "iob_u", "iob_time_utc", "iob_time_basis", "cob_g", "cob_time_utc", "cob_time_basis", "eventual_mgdl",
                      "temp_basal_command_u_per_h", "temp_basal_command_minutes", "command_time_utc", "command_received",
                      "automatic_bolus_command_u", "failure", "pump_suspended", "pump_bolusing", "reservoir_u",
                      "forecast", "note_about_commands"]
        if context.includeNotes { header.append("my_note") }
        let rows: [[CSVExport.Field]] = cycles.map { e in
            let t = e.cycle.original
            let a = e.cycle.anchor
            var row: [CSVExport.Field] = [
                .text(clock.utc(a.anchorAt)), .text(clock.local(a.anchorAt)),
                .text(a.kind == .reportedCycle ? "reported cycle time" : "upload time, no cycle time"),
                .text(clock.utc(a.uploadedAt)), .number(Double(e.cycle.uploadCount), decimals: 0),
                text(t.loopName), text(t.loopVersion),
                .optional(t.iob, decimals: 2), time(t.iobTime, clock), basis(t.iobTime),
                .optional(t.cob, decimals: 0), time(t.cobTime, clock), basis(t.cobTime),
                .optional(t.eventualMgdL, decimals: 0),
                .optional(t.enactedRate, decimals: 3), .optional(t.enactedDurationAsUploaded, decimals: 0),
                t.enactedAt.map { CSVExport.Field.text(clock.utc($0)) } ?? .empty, flag(t.enactedReceived),
                .optional(t.enactedBolusVolume, decimals: 2), failure(t.failureReason),
                flag(t.suspended), flag(t.bolusing), .optional(t.reservoir, decimals: 1),
                .text(forecastStatus(e)),
                .text("commands as reported by Loop; not proof of delivery"),
            ]
            if context.includeNotes { row.append(e.note.map { CSVExport.Field.text($0) } ?? .empty) }
            return row
        }
        return CSVExport.table(header: header, rows: rows)
    }

    /// The original forecast of each cycle, point by point, from its own start.
    public static func forecasts(_ cycles: [ReplayExportCycle], context: Context) -> String {
        let clock = Clock(timeZone: context.timeZone)
        var rows: [[CSVExport.Field]] = []
        for e in cycles {
            guard let f = e.forecast else { continue }
            for (i, v) in f.valuesMgdL.enumerated() {
                let at = f.startAt.addingTimeInterval(Double(i) * f.interval)
                rows.append([.text(clock.utc(e.cycle.anchor.anchorAt)), .text(clock.utc(at)),
                             .number(at.timeIntervalSince(e.cycle.anchor.anchorAt) / 60, decimals: 1), .number(v, decimals: 0),
                             .text(f.intervalIsAssumed ? "5-minute spacing assumed" : "spacing as uploaded")])
            }
        }
        return CSVExport.table(header: ["anchor_utc", "point_utc", "minutes_from_anchor", "forecast_mgdl", "spacing"], rows: rows)
    }

    /// Each horizon of each cycle: the original forecast against what was measured, with the method, or why not.
    public static func outcomes(_ cycles: [ReplayExportCycle], context: Context) -> String {
        let clock = Clock(timeZone: context.timeZone)
        var rows: [[CSVExport.Field]] = []
        for e in cycles {
            for o in e.outcomes {
                let method: String
                switch o.method {
                case .timeline?: method = "glucose line"
                case .nearestReading?: method = "nearest reading within 150 s"
                case nil: method = ""
                }
                rows.append([
                    .text(clock.utc(e.cycle.anchor.anchorAt)), .number(Double(o.horizonMinutes), decimals: 0), .text(clock.utc(o.targetAt)),
                    .optional(o.forecastMgdL, decimals: 0), .optional(o.actualMgdL, decimals: 0), .optional(o.signedErrorMgdL, decimals: 0),
                    .text(method), .text(o.measuredAt.map { clock.utc($0) }.joined(separator: " ")),
                    o.unavailable.map { CSVExport.Field.text(unavailable($0)) } ?? .empty,
                ])
            }
        }
        return CSVExport.table(header: ["anchor_utc", "horizon_minutes", "target_utc", "forecast_mgdl", "measured_mgdl",
                                        "forecast_minus_measured_mgdl", "method", "measured_from_utc", "unavailable"], rows: rows)
    }

    public static func summary(_ cycles: [ReplayExportCycle], context: Context) -> String {
        let clock = Clock(timeZone: context.timeZone)
        var rows: [[CSVExport.Field]] = []
        func row(_ name: String, _ value: String, _ note: String = "") { rows.append([.text(name), .text(value), .text(note)]) }
        row("export", "cycle replay v\(formatVersion)",
            "\(ReplayBuilder.policyID) v\(ReplayBuilder.policyVersion), \(ReplayOutcomeEvaluation.metricID) v\(ReplayOutcomeEvaluation.metricVersion)")
        row("synthetic", context.isSynthetic ? "true" : "false", context.isSynthetic ? "made-up demo data" : "")
        row("data", context.isSynthetic ? "synthetic demo data" : "Nightscout cache on this iPhone")
        row("generated_utc", clock.utc(context.generatedAt))
        row("range_start_local", clock.local(context.range.start))
        row("range_end_local", clock.local(context.range.end), "end not included")
        row("time_zone", context.timeZone.identifier)
        row("cycles", String(cycles.count))
        row("glucose_unit", "mg/dL", "shown in the app as \(context.displayUnit.symbol)")
        row("device_status_saved_from", context.coverage.map { clock.utc($0.start) } ?? "unknown")
        row("device_status_saved_until", context.coverage.map { clock.utc($0.end) } ?? "unknown")
        row("treatments_saved_from", context.treatmentsCoverage.map { clock.utc($0.start) } ?? "unknown")
        row("treatments_saved_until", context.treatmentsCoverage.map { clock.utc($0.end) } ?? "unknown")
        if context.isTruncated { row("incomplete", "true", "some saved uploads of the range were not read") }
        row("my_notes", context.includeNotes ? "included" : "not included")
        row("note", "A record of what Loop uploaded. Commands are not proof of delivery. Forecast errors compare a forecast with later readings; carbs, insulin and Loop's later actions also changed them.")
        return CSVExport.table(header: ["item", "value", "note"], rows: rows)
    }

    // MARK: Fields

    static func failure(_ reason: String?) -> CSVExport.Field {
        guard let reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        return .text(ReplayBuilder.displayableFailure(reason) ?? "failure reported; text not shown")
    }

    private static func text(_ s: String?) -> CSVExport.Field { s.map { CSVExport.Field.text($0) } ?? .empty }

    private static func flag(_ b: Bool?) -> CSVExport.Field { b.map { CSVExport.Field.text($0 ? "yes" : "no") } ?? .empty }

    private static func time(_ t: ReplayFieldTime?, _ clock: Clock) -> CSVExport.Field { t.map { CSVExport.Field.text(clock.utc($0.at)) } ?? .empty }

    private static func basis(_ t: ReplayFieldTime?) -> CSVExport.Field {
        t.map { CSVExport.Field.text($0.basis == .reported ? "own time" : "upload time") } ?? .empty
    }

    private static func forecastStatus(_ e: ReplayExportCycle) -> String {
        if e.forecast != nil { return "stored" }
        if e.forecastRejected { return "stored but not readable" }
        return "not stored"
    }

    private static func unavailable(_ u: ReplayOutcome.Unavailable) -> String {
        switch u {
        case .uploadOnly: "no cycle time"
        case .noForecast: "no forecast"
        case .beyondForecast: "beyond the forecast"
        case .notYetObserved: "not yet observed"
        case .noReading: "no reading"
        }
    }

    private struct Clock {
        let utcFormatter = ISO8601DateFormatter()
        let localFormatter = ISO8601DateFormatter()

        init(timeZone: TimeZone) {
            utcFormatter.formatOptions = [.withInternetDateTime]
            utcFormatter.timeZone = TimeZone(identifier: "UTC")
            localFormatter.formatOptions = [.withInternetDateTime]
            localFormatter.timeZone = timeZone
        }

        func utc(_ d: Date) -> String { utcFormatter.string(from: d) }
        func local(_ d: Date) -> String { localFormatter.string(from: d) }
    }
}
