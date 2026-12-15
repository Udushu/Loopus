import Foundation

/// What a site's treatment and profile records look like: event types and how many records have each
/// field. Counts only. It never holds an amount, a time, a note or a record ID, so the owner can
/// describe the result in words for docs/capability-matrix.md (spec §4 step 6).
public struct TreatmentShapeSummary: Sendable, Hashable {
    public struct Row: Sendable, Hashable, Identifiable {
        public let name: String
        public let present: Int
        public let total: Int
        public var id: String { name }
    }

    public struct Group: Sendable, Hashable, Identifiable {
        public let title: String
        public let total: Int
        public let rows: [Row]
        public var id: String { title }
    }

    /// Event types with their record counts, most frequent first.
    public let eventTypes: [Row]
    public let groups: [Group]
    /// Records dropped because another upload has the same `syncIdentifier`.
    public let repeatedUploads: Int

    public init(treatments: [NightscoutRecord], profiles: [NightscoutRecord]) {
        let live = treatments.filter { !$0.isDeleted && $0.json.objectValue != nil }
        func type(_ r: NightscoutRecord) -> String { r.json["eventType"]?.stringValue ?? "" }

        var counts: [String: Int] = [:]
        for r in live { counts[type(r).isEmpty ? "(none)" : String(type(r).prefix(30)), default: 0] += 1 }
        eventTypes = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
            .map { Row(name: $0.key, present: $0.value, total: live.count) }
        repeatedUploads = live.count - TreatmentDecoding.deduplicated(live).count

        func number(_ key: String) -> (NightscoutRecord) -> Bool { { $0.json[key]?.doubleValue != nil } }
        func text(_ key: String) -> (NightscoutRecord) -> Bool { { $0.json[key]?.stringValue != nil } }
        func group(_ title: String, _ records: [NightscoutRecord], _ fields: [(String, (NightscoutRecord) -> Bool)]) -> Group {
            Group(title: title, total: records.count, rows: fields.map { name, test in
                Row(name: name, present: records.filter(test).count, total: records.count)
            })
        }

        let temps = live.filter { type($0).lowercased() == "temp basal" }
        let boluses = live.filter { r in
            type(r).lowercased() != "temp basal" && (type(r).lowercased().contains("bolus") || r.json["insulin"]?.doubleValue != nil)
        }
        let carbs = live.filter { $0.json["carbs"]?.doubleValue != nil }
        // Loop's brand name of the insulin, for example "Fiasp".
        var insulins: [String: Int] = [:]
        for r in boluses {
            let name = r.json["insulinType"]?.stringValue ?? ""
            insulins[name.isEmpty ? "not reported" : String(name.prefix(30)), default: 0] += 1
        }
        let usable = profiles.filter { !$0.isDeleted }
        groups = [
            group("Boluses", boluses, [
                ("insulin, number", number("insulin")),
                ("programmed, number", number("programmed")),
                ("programmed above insulin", { r in
                    guard let p = r.json["programmed"]?.doubleValue, let i = r.json["insulin"]?.doubleValue else { return false }
                    return i < p - 0.005
                }),
                ("automatic, true or false", { $0.json["automatic"]?.boolValue != nil }),
                ("automatic is true", { $0.json["automatic"]?.boolValue == true }),
                ("syncIdentifier", text("syncIdentifier")),
            ]),
            group("Temp basals", temps, [
                ("rate, number", number("rate")),
                ("absolute, number", number("absolute")),
                ("duration, number", number("duration")),
                ("amount, number", number("amount")),
                ("reason is suspend", { $0.json["reason"]?.stringValue?.lowercased() == "suspend" }),
                ("syncIdentifier", text("syncIdentifier")),
            ]),
            Group(title: "Insulin type of boluses", total: boluses.count, rows: insulins.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
                .map { Row(name: $0.key, present: $0.value, total: boluses.count) }),
            group("Carbs", carbs, [
                ("absorptionTime, number", number("absorptionTime")),
                ("userEnteredAt, time", { $0.json["userEnteredAt"]?.dateValue != nil }),
            ]),
            group("Profiles", usable, [
                ("readable", { ProfileDecoding.profile($0) != nil }),
                ("basal schedule", { ProfileDecoding.profile($0)?.basal.isEmpty == false }),
                ("correction range", { ProfileDecoding.profile($0)?.targets.isEmpty == false }),
                ("sensitivity (sens)", { ProfileDecoding.profile($0)?.sensitivities.isEmpty == false }),
                ("carb ratio (carbratio)", { ProfileDecoding.profile($0)?.carbRatios.isEmpty == false }),
                ("time zone understood", { ProfileDecoding.profile($0)?.timeZone != nil }),
                ("start date", text("startDate")),
            ]),
        ]
    }
}
