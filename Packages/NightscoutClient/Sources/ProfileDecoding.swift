import Domain
import Foundation

/// Decodes a Nightscout profile record into the active therapy profile (docs/nightscout-api-mapping.md §8).
/// Expected shape, to verify on device:
/// `{ defaultProfile, startDate, units, store: { name: { basal, target_low, target_high, sens, carbratio, timezone, units } } }`,
/// schedule entries `{ time: "HH:MM", timeAsSeconds, value }`.
/// Returns nil when the record has no usable store. A schedule that does not parse stays empty,
/// so its value shows as not reported, never as zero.
public enum ProfileDecoding {
    public static func profile(_ record: NightscoutRecord) -> TherapyProfile? {
        let json = record.json
        guard !record.isDeleted, let store = json["store"]?.objectValue, !store.isEmpty else { return nil }
        let name = json["defaultProfile"]?.stringValue.flatMap { store[$0] != nil ? $0 : nil }
            ?? store.keys.sorted().first!
        guard let body = store[name], body.objectValue != nil else { return nil }

        let timeZone = body["timezone"]?.stringValue.flatMap(Self.timeZone)
        let unitText = body["units"]?.stringValue ?? json["units"]?.stringValue
        let basal = schedule(body["basal"]).filter { $0.value >= 0 && $0.value < 100 }
            .map { ScheduleEntry(startSeconds: $0.seconds, value: $0.value) }

        let lows = schedule(body["target_low"])
        let highs = schedule(body["target_high"])
        let sample = (lows + highs).map(\.value).max() ?? 0
        let unit = GlucoseUnitParsing.unit(unitText, sample: sample)
        var targets: [ScheduleEntry<TargetRange>] = []
        for low in lows {
            // Pair each low with the high that applies at the same time.
            guard let high = highs.last(where: { $0.seconds <= low.seconds }) ?? highs.first,
                  low.value > 0, high.value >= low.value else { continue }
            targets.append(ScheduleEntry(startSeconds: low.seconds,
                                         value: TargetRange(low: .from(low.value, unit), high: .from(high.value, unit))))
        }

        let sens = schedule(body["sens"]).filter { $0.value > 0 }
        // A sensitivity in mmol/L can be higher than a target, so the text unit or the targets decide.
        let sensUnit = lows.isEmpty && highs.isEmpty ? GlucoseUnitParsing.unit(unitText, sample: sens.map(\.value).max() ?? 0) : unit
        let sensitivities = sens.map { ScheduleEntry(startSeconds: $0.seconds, value: GlucoseValue.from($0.value, sensUnit)) }
        let carbRatios = schedule(body["carbratio"]).filter { $0.value > 0 && $0.value < 1000 }
            .map { ScheduleEntry(startSeconds: $0.seconds, value: $0.value) }

        let startAt = json["startDate"]?.dateValue ?? record.eventAt
        return TherapyProfile(name: String(name.prefix(40)), startAt: startAt, timeZone: timeZone, basal: basal, targets: targets,
                              sensitivities: sensitivities, carbRatios: carbRatios)
    }

    /// The profile in effect at `now`: the newest record whose start is not in the future.
    /// `records` may be in any order.
    public static func active(_ records: [NightscoutRecord], now: Date) -> TherapyProfile? {
        records.compactMap(profile)
            .filter { ($0.startAt ?? .distantPast) <= now }
            .max { ($0.startAt ?? .distantPast) < ($1.startAt ?? .distantPast) }
    }

    /// Every usable profile with the time the server received it (`srvCreated`, else `created_at`), for cycle
    /// replay (ADR 0017). The start can be earlier than the upload: such a profile describes a time Loop may not
    /// yet have had it.
    public static func versions(_ records: [NightscoutRecord]) -> [ReplayProfileVersion] {
        records.compactMap { record in
            profile(record).map { ReplayProfileVersion(profile: $0, uploadedAt: record.json["srvCreated"]?.dateValue ?? record.json["created_at"]?.dateValue) }
        }
    }

    /// Every usable profile in `records` as a history, for past windows.
    public static func history(_ records: [NightscoutRecord]) -> ProfileHistory {
        ProfileHistory(records.compactMap(profile))
    }

    /// Loop writes its schedule zone as a fixed offset such as "ETC/GMT+5", which means UTC−5 (the
    /// POSIX sign) and is not spelled like the IANA name. Anything else is an IANA identifier.
    static func timeZone(_ text: String) -> TimeZone? {
        let upper = text.uppercased()
        if upper.hasPrefix("ETC/GMT") {
            let rest = upper.dropFirst("ETC/GMT".count)
            if rest.isEmpty { return TimeZone(secondsFromGMT: 0) }
            guard let hours = Int(rest), abs(hours) <= 18 else { return nil }
            return TimeZone(secondsFromGMT: -hours * 3600)
        }
        return TimeZone(identifier: text)
    }

    private static func schedule(_ value: JSONValue?) -> [(seconds: Int, value: Double)] {
        guard let items = value?.arrayValue else { return [] }
        var result: [(seconds: Int, value: Double)] = []
        for item in items {
            guard let v = item["value"]?.doubleValue else { continue }
            let seconds = item["timeAsSeconds"]?.doubleValue.map { Int($0) } ?? item["time"]?.stringValue.flatMap(clockSeconds)
            guard let seconds, (0..<86_400).contains(seconds) else { continue }
            result.append((seconds, v))
        }
        return result.sorted { $0.seconds < $1.seconds }
    }

    private static func clockSeconds(_ text: String) -> Int? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return parts[0] * 3600 + parts[1] * 60
    }
}
