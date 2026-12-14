import Domain
import Foundation

/// Decodes Loop's treatment uploads (docs/nightscout-api-mapping.md §6). The shapes come from
/// Loop's Nightscout uploader and are expected, not yet verified on the owner's site.
///
/// Tolerant: a record that is not a known shape, or lacks a time or amount, gives no event.
/// It stays in the raw cache. Missing amounts are never read as zero.
public enum TreatmentDecoding {
    /// Events in one record. A "Meal Bolus" can give both a bolus and carbs.
    public enum Event: Sendable, Hashable {
        case bolus(BolusRecord)
        case carbs(CarbRecord)
        case tempBasal(TempBasalRecord)
        case pump(PumpEvent)
        case override(OverrideRecord)
    }

    public static func events(_ record: NightscoutRecord) -> [Event] {
        let json = record.json
        guard !record.isDeleted, json.objectValue != nil,
              let at = record.eventAt ?? json["timestamp"]?.dateValue else { return [] }
        let id = record.sourceID ?? "fp:\(Int(at.timeIntervalSince1970))"
        let type = (json["eventType"]?.stringValue ?? "").lowercased()
        var result: [Event] = []

        switch type {
        case "temp basal":
            if let rate = positiveOrZero(json["rate"]) ?? positiveOrZero(json["absolute"]),
               let duration = positiveOrZero(json["duration"]) {
                result.append(.tempBasal(TempBasalRecord(id: id, start: at, rate: rate, durationMinutes: duration)))
            }
            return result
        case "suspend pump":
            return [.pump(PumpEvent(id: id, at: at, kind: .suspend))]
        case "resume pump":
            return [.pump(PumpEvent(id: id, at: at, kind: .resume))]
        case "temporary override":
            return [.override(override(json, id: id, at: at))]
        default:
            break
        }

        // Any other type may carry insulin and/or carbs (Correction Bolus, Meal Bolus, Carb Correction, Bolus, …).
        if let units = positive(json["insulin"]) ?? (type.contains("bolus") ? positive(json["amount"]) : nil) {
            let kind: BolusKind = switch json["automatic"]?.boolValue {
            case true?: .automatic
            case false?: .manual
            case nil: .unknown
            }
            result.append(.bolus(BolusRecord(id: id, at: at, units: units, kind: kind)))
        }
        if let grams = positive(json["carbs"]) {
            result.append(.carbs(CarbRecord(id: id, at: at, grams: grams, absorptionMinutes: positive(json["absorptionTime"]))))
        }
        return result
    }

    /// Every event in `records`, grouped into a log.
    public static func log(_ records: [NightscoutRecord]) -> TreatmentLog {
        var boluses: [BolusRecord] = [], carbs: [CarbRecord] = [], temps: [TempBasalRecord] = []
        var pump: [PumpEvent] = [], overrides: [OverrideRecord] = []
        for record in records {
            for event in events(record) {
                switch event {
                case .bolus(let b): boluses.append(b)
                case .carbs(let c): carbs.append(c)
                case .tempBasal(let t): temps.append(t)
                case .pump(let p): pump.append(p)
                case .override(let o): overrides.append(o)
                }
            }
        }
        return TreatmentLog(boluses: boluses, carbs: carbs, tempBasals: temps, pumpEvents: pump, overrides: overrides)
    }

    private static func override(_ json: JSONValue, id: String, at: Date) -> OverrideRecord {
        let indefinite = json["durationType"]?.stringValue?.lowercased() == "indefinite"
        let duration = indefinite ? nil : positiveOrZero(json["duration"])
        let name = (json["reason"]?.stringValue ?? json["notes"]?.stringValue).flatMap { $0.isEmpty ? nil : String($0.prefix(40)) }
        var low: GlucoseValue?, high: GlucoseValue?
        if let range = json["correctionRange"]?.arrayValue, range.count == 2,
           let a = range[0].doubleValue, let b = range[1].doubleValue {
            let unit = GlucoseUnitParsing.unit(json["units"]?.stringValue, sample: max(a, b))
            low = GlucoseValue.from(min(a, b), unit)
            high = GlucoseValue.from(max(a, b), unit)
        }
        return OverrideRecord(id: id, start: at, durationMinutes: duration, name: name, targetLow: low, targetHigh: high)
    }

    private static func positive(_ v: JSONValue?) -> Double? {
        guard let d = v?.doubleValue, d > 0, d < 1000 else { return nil }
        return d
    }

    private static func positiveOrZero(_ v: JSONValue?) -> Double? {
        guard let d = v?.doubleValue, d >= 0, d < 100_000 else { return nil }
        return d
    }
}

/// Glucose units written in profiles and overrides: "mg/dl", "mg/dL", "mmol", "mmol/L".
/// When none is given, values up to 30 are taken as mmol/L (no plausible target in mg/dL is that low).
enum GlucoseUnitParsing {
    static func unit(_ text: String?, sample: Double) -> GlucoseUnit {
        if let t = text?.lowercased() {
            if t.hasPrefix("mmol") { return .mmolL }
            if t.hasPrefix("mg") { return .mgdL }
        }
        return sample <= 30 ? .mmolL : .mgdL
    }
}

extension GlucoseValue {
    static func from(_ value: Double, _ unit: GlucoseUnit) -> GlucoseValue {
        unit == .mmolL ? GlucoseValue(mmolL: value) : GlucoseValue(mgdL: value)
    }
}
