import Foundation
import Domain

/// CSV export of a report window (owner decision 2026-12-14, ADR 0007): glucose readings, treatments
/// as uploaded by Loop, and a summary of the report. Pure formatting, no file or network access.
///
/// - RFC 4180: comma separated, CRLF line ends, fields with a comma, quote or line break are quoted.
/// - Text fields that a spreadsheet could run as a formula (starting with `=`, `+`, `-`, `@`, a tab
///   or a carriage return) get a leading apostrophe. Numbers are written as numbers.
/// - Times are given in UTC and in the report's time zone (ISO 8601 with offset).
/// - No site address, token or host is ever written. Treatments are never called delivered and are
///   never added up (spec §6.2).
public enum CSVExport {
    public static let formatVersion = 1

    /// A field as it will be written.
    public enum Field: Sendable, Equatable {
        case text(String)
        case number(Double, decimals: Int)
        case empty

        public static func optional(_ value: Double?, decimals: Int) -> Field {
            value.map { .number($0, decimals: decimals) } ?? .empty
        }
    }

    // MARK: Low level

    public static func encode(_ field: Field) -> String {
        switch field {
        case .empty:
            return ""
        case let .number(v, decimals):
            guard v.isFinite else { return "" }
            return String(format: "%.\(max(0, decimals))f", v)
        case .text(let s):
            var t = s
            let risky: [Unicode.Scalar] = ["=", "+", "-", "@", "\t", "\r"]
            if let first = t.unicodeScalars.first, risky.contains(first) {
                t = "'" + t
            }
            let special: [Unicode.Scalar] = [",", "\"", "\n", "\r"]
            if t.unicodeScalars.contains(where: { special.contains($0) }) {
                t = "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return t
        }
    }

    public static func table(header: [String], rows: [[Field]]) -> String {
        var lines = [header.map { encode(.text($0)) }.joined(separator: ",")]
        lines.reserveCapacity(rows.count + 1)
        for row in rows {
            lines.append(row.map(encode).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    // MARK: Tables

    /// One row per reading in the window, oldest first.
    public static func glucose(_ samples: [GlucoseSample], in interval: HalfOpenDateInterval, timeZone: TimeZone) -> String {
        let clock = Clock(timeZone: timeZone)
        let rows: [[Field]] = samples
            .filter { interval.contains($0.measuredAt) }
            .sorted { ($0.measuredAt, $0.id) < ($1.measuredAt, $1.id) }
            .map { s in
                [.text(clock.utc(s.measuredAt)), .text(clock.local(s.measuredAt)),
                 .number(s.glucose.mgdL, decimals: 0), .number(s.glucose.mmolL, decimals: 1),
                 .text(s.trend.rawValue), .text(s.source)]
            }
        return table(header: ["time_utc", "time_local", "glucose_mgdl", "glucose_mmoll", "trend", "source"], rows: rows)
    }

    /// One row per treatment that starts in the window, oldest first. Amounts are as uploaded.
    public static func treatments(_ log: TreatmentLog, in interval: HalfOpenDateInterval, timeZone: TimeZone) -> String {
        let clock = Clock(timeZone: timeZone)
        var rows: [(Date, String, [Field])] = []
        func add(_ at: Date, _ id: String, type: String, units: Double? = nil, grams: Double? = nil, rate: Double? = nil,
                 minutes: Double? = nil, name: String? = nil, low: GlucoseValue? = nil, high: GlucoseValue? = nil, note: String) {
            guard interval.contains(at) else { return }
            rows.append((at, id, [
                .text(clock.utc(at)), .text(clock.local(at)), .text(type),
                .optional(units, decimals: 2), .optional(grams, decimals: 0), .optional(rate, decimals: 3),
                .optional(minutes, decimals: 0), name.map { Field.text($0) } ?? .empty,
                .optional(low?.mgdL, decimals: 0), .optional(high?.mgdL, decimals: 0), .text(note),
            ]))
        }
        for b in log.boluses {
            add(b.at, b.id, type: "bolus, \(b.kind.title.lowercased())", units: b.units,
                note: "uploaded by Loop; not proof of delivery")
        }
        for c in log.carbs {
            add(c.at, c.id, type: "carbs", grams: c.grams, minutes: c.absorptionMinutes, note: "uploaded by Loop; minutes = absorption time")
        }
        for b in log.unquantifiedBoluses {
            add(b.at, b.id, type: "bolus, amount not reported", note: "uploaded by Loop; amount unknown, not zero")
        }
        for t in log.tempBasals where t.isSuspend {
            add(t.start, t.id, type: "pump suspend", minutes: t.durationMinutes > 0 ? t.durationMinutes : nil,
                note: t.durationMinutes > 0 ? "uploaded by Loop" : "uploaded by Loop; no end reported")
        }
        for t in log.tempBasals where !t.isSuspend {
            add(t.start, t.id, type: "temp basal", rate: t.rate, minutes: t.durationMinutes,
                note: "set by Loop; planned duration; not proof of delivery")
        }
        for e in log.pumpEvents {
            add(e.at, e.id, type: e.kind == .suspend ? "pump suspend" : "pump resume", note: "uploaded by Loop")
        }
        for o in log.overrides {
            add(o.start, o.id, type: "override", minutes: o.durationMinutes, name: o.name, low: o.targetLow, high: o.targetHigh,
                note: o.durationMinutes == nil ? "uploaded by Loop; no end reported" : "uploaded by Loop")
        }
        rows.sort { ($0.0, $0.1) < ($1.0, $1.1) }
        return table(header: ["time_utc", "time_local", "type", "units", "carbs_g", "rate_u_per_h", "minutes",
                              "name", "target_low_mgdl", "target_high_mgdl", "note"],
                     rows: rows.map(\.2))
    }

    /// The report's values, one per row. Unavailable values are written as "unavailable", never 0.
    public static func summary(_ report: GlucoseReport, timeZone: TimeZone, generatedAt: Date, isSynthetic: Bool) -> String {
        let clock = Clock(timeZone: timeZone)
        var rows: [[Field]] = []
        func row(_ name: String, _ value: Field, _ unit: String = "", _ note: String = "") {
            rows.append([.text(name), value, .text(unit), .text(note)])
        }
        func value(_ v: Double?, _ decimals: Int) -> Field {
            v.map { .number($0, decimals: decimals) } ?? .text("unavailable")
        }
        let start = report.parts.first?.start
        let end = report.parts.last?.end
        row("metric", .text("\(GlucoseReport.metricID) v\(GlucoseReport.metricVersion)"), "",
            "duration-weighted; gap policy v\(GlucoseTimeline.policyVersion): readings up to 10 min apart are joined")
        row("data", .text(isSynthetic ? "synthetic demo data" : "Nightscout cache on this iPhone"))
        row("generated_utc", .text(clock.utc(generatedAt)))
        row("window_start_local", start.map { .text(clock.local($0)) } ?? .text("unavailable"))
        row("window_end_local", end.map { .text(clock.local($0)) } ?? .text("unavailable"), "", "end not included")
        row("time_zone", .text(timeZone.identifier))
        row("requested_time", .number(report.requestedDuration / 3600, decimals: 2), "h")
        row("observed_time", .number(report.observedDuration / 3600, decimals: 2), "h")
        row("missing_time", .number(report.missingDuration / 3600, decimals: 2), "h", "left out of every percentage")
        row("coverage", value(report.coveragePercent, 1), "%", report.isLowConfidence ? "below 70%: low confidence" : "")
        row("readings", .number(Double(report.readingCount), decimals: 0))
        row("duplicate_readings_dropped", .number(Double(report.duplicateCount), decimals: 0))
        for band in GlucoseBand.allCases {
            row("standard_\(band.csvName)", value(report.bandPercent(band), 1), "%", "\(band.rangeLabel(in: .mgdL)) mg/dL")
        }
        if let r = report.inRange {
            row("your_range", value(r.percent, 1), "%", "\(r.range.label(in: .mgdL)) mg/dL")
        }
        if let r = report.tightRange {
            row("your_tight_range", value(r.percent, 1), "%", "\(r.range.label(in: .mgdL)) mg/dL")
        }
        row("mean", value(report.mean?.mgdL, 1), "mg/dL")
        row("mean", value(report.mean?.mmolL, 2), "mmol/L")
        row("sd", value(report.sdMgdL, 1), "mg/dL")
        row("sd", value(report.sdMgdL.map { $0 / GlucoseConversion.mgdLPerMmolL }, 2), "mmol/L")
        row("cv", value(report.cvPercent, 1), "%")
        switch report.gmi {
        case .available(let g): row("gmi", .number(g, decimals: 2), "%", "estimate, not HbA1c")
        case .unavailable(let why): row("gmi", .text("unavailable"), "%", why.description)
        }
        return table(header: ["metric", "value", "unit", "note"], rows: rows)
    }

    // MARK: Time formatting

    private struct Clock {
        let utcFormatter: ISO8601DateFormatter
        let localFormatter: ISO8601DateFormatter

        init(timeZone: TimeZone) {
            utcFormatter = ISO8601DateFormatter()
            utcFormatter.formatOptions = [.withInternetDateTime]
            utcFormatter.timeZone = TimeZone(identifier: "UTC")
            localFormatter = ISO8601DateFormatter()
            localFormatter.formatOptions = [.withInternetDateTime]
            localFormatter.timeZone = timeZone
        }

        func utc(_ d: Date) -> String { utcFormatter.string(from: d) }
        func local(_ d: Date) -> String { localFormatter.string(from: d) }
    }
}

private extension GlucoseBand {
    var csvName: String {
        switch self {
        case .veryLow: "very_low"
        case .low: "low"
        case .inRange: "in_range"
        case .high: "high"
        case .veryHigh: "very_high"
        }
    }
}
