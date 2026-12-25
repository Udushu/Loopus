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
        case bolusWithoutAmount(UnquantifiedBolus)
        case logged(LoggedEvent)
    }

    public static func events(_ record: NightscoutRecord) -> [Event] {
        let json = record.json
        guard !record.isDeleted, json.objectValue != nil,
              let at = record.eventAt ?? json["timestamp"]?.dateValue else { return [] }
        let id = record.sourceID ?? "fp:\(Int(at.timeIntervalSince1970))"
        let type = (json["eventType"]?.stringValue ?? "").lowercased()
        let syncID = syncIdentifier(record)
        var result: [Event] = []

        switch type {
        case "temp basal":
            // Loop has no suspend event: it uploads a zero temp basal with the reason "suspend".
            let isSuspend = json["reason"]?.stringValue?.lowercased() == "suspend"
            let rate = isSuspend ? 0 : positiveOrZero(json["rate"]) ?? positiveOrZero(json["absolute"])
            // A suspension without a duration has no known end; a temp basal without one is unusable.
            if let rate, let duration = positiveOrZero(json["duration"]) ?? (isSuspend ? 0 : nil) {
                result.append(.tempBasal(TempBasalRecord(id: id, start: at, rate: rate, durationMinutes: duration,
                                                         amount: positiveOrZero(json["amount"]), isSuspend: isSuspend, syncID: syncID)))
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
            result.append(.bolus(BolusRecord(id: id, at: at, units: units, kind: kind,
                                             programmedUnits: positive(json["programmed"]), syncID: syncID)))
        } else if type.contains("bolus"), json["insulin"]?.doubleValue != 0, positive(json["carbs"]) == nil {
            // A bolus record whose amount is missing or unusable. An explicit 0 is a known zero.
            result.append(.bolusWithoutAmount(UnquantifiedBolus(id: id, at: at)))
        }
        if let grams = positive(json["carbs"]) {
            result.append(.carbs(CarbRecord(id: id, at: at, grams: grams, absorptionMinutes: positive(json["absorptionTime"]),
                                            enteredAt: json["userEnteredAt"]?.dateValue)))
        }
        if result.isEmpty, let kind = loggedKind(type) {
            result.append(.logged(LoggedEvent(id: id, at: at, kind: kind)))
        }
        return result
    }

    /// Nightscout's care-portal types that can explain a pattern. The type only: note text is never read.
    static func loggedKind(_ type: String) -> LoggedEvent.Kind? {
        switch type {
        case "sensor change", "sensor start", "sensor stop": .sensorChange
        case "site change", "insulin change": .siteChange
        case "exercise": .exercise
        case "note", "announcement", "question": .note
        default: nil
        }
    }

    /// Only the pod or site changes, oldest first. Other records are not decoded, so a long time is cheap to read.
    public static func siteChanges(_ records: [NightscoutRecord]) -> [LoggedEvent] {
        log(records.filter { loggedKind(($0.json["eventType"]?.stringValue ?? "").lowercased()) == .siteChange }).events
    }

    /// Loop's `syncIdentifier`, or nil.
    static func syncIdentifier(_ record: NightscoutRecord) -> String? {
        record.json["syncIdentifier"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Keeps one record per dose: records with the same event type and `syncIdentifier` are repeated
    /// uploads, and the newest server version (then the highest ID) wins. Records that only share a
    /// time or an amount are different events and are all kept (spec §5).
    public static func deduplicated(_ records: [NightscoutRecord]) -> [NightscoutRecord] {
        func key(_ r: NightscoutRecord) -> String? {
            syncIdentifier(r).map { "\((r.json["eventType"]?.stringValue ?? "").lowercased())|\($0)" }
        }
        func rank(_ r: NightscoutRecord) -> (Date, String) { (r.serverModified ?? .distantPast, r.sourceID ?? "") }
        var winner: [String: Int] = [:]
        for (i, r) in records.enumerated() where !r.isDeleted {
            guard let k = key(r) else { continue }
            if let j = winner[k], rank(records[j]) >= rank(r) { continue }
            winner[k] = i
        }
        return records.enumerated().filter { i, r in key(r).map { winner[$0] == i } ?? true }.map(\.element)
    }

    /// Every event in `records`, grouped into a log. Repeated uploads of one dose count once.
    public static func log(_ records: [NightscoutRecord]) -> TreatmentLog {
        var boluses: [BolusRecord] = [], carbs: [CarbRecord] = [], temps: [TempBasalRecord] = []
        var pump: [PumpEvent] = [], overrides: [OverrideRecord] = [], unquantified: [UnquantifiedBolus] = []
        var logged: [LoggedEvent] = []
        for record in deduplicated(records) {
            for event in events(record) {
                switch event {
                case .bolus(let b): boluses.append(b)
                case .carbs(let c): carbs.append(c)
                case .tempBasal(let t): temps.append(t)
                case .pump(let p): pump.append(p)
                case .override(let o): overrides.append(o)
                case .bolusWithoutAmount(let b): unquantified.append(b)
                case .logged(let e): logged.append(e)
                }
            }
        }
        return TreatmentLog(boluses: boluses, carbs: carbs, tempBasals: temps, pumpEvents: pump, overrides: overrides,
                            unquantifiedBoluses: unquantified, events: logged)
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
