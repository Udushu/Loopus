import Foundation

/// How a bolus was started, as Loop reported it. Missing information stays `unknown`.
public enum BolusKind: String, CaseIterable, Sendable, Hashable, Codable {
    case manual
    case automatic
    case unknown

    public var title: String {
        switch self {
        case .manual: "Manual"
        case .automatic: "Automatic"
        case .unknown: "Type not reported"
        }
    }
}

/// A bolus record as uploaded by Loop. It is not proof of delivery (spec §6.2).
public struct BolusRecord: Sendable, Hashable, Identifiable {
    public let id: String
    public let at: Date
    /// Units as uploaded. Loop sends the delivered amount when it knows it, else the programmed
    /// amount, and does not say which (docs/nightscout-api-mapping.md §8).
    public let units: Double
    public let kind: BolusKind
    /// Units programmed, when reported.
    public let programmedUnits: Double?
    /// Loop's `syncIdentifier`: the same for every upload of one dose.
    public let syncID: String?

    public init(id: String, at: Date, units: Double, kind: BolusKind, programmedUnits: Double? = nil, syncID: String? = nil) {
        self.id = id
        self.at = at
        self.units = units
        self.kind = kind
        self.programmedUnits = programmedUnits
        self.syncID = syncID
    }

    /// True when Loop reported less than was programmed.
    public var stoppedEarly: Bool { programmedUnits.map { units < $0 - 0.005 } ?? false }
}

/// A bolus record without a usable amount, for example a cancelled bolus. The amount is unknown, not zero.
public struct UnquantifiedBolus: Sendable, Hashable, Identifiable {
    public let id: String
    public let at: Date

    public init(id: String, at: Date) {
        self.id = id
        self.at = at
    }
}

/// A carbohydrate entry as uploaded by Loop.
public struct CarbRecord: Sendable, Hashable, Identifiable {
    public let id: String
    public let at: Date
    public let grams: Double
    /// Absorption time in minutes, when reported.
    public let absorptionMinutes: Double?
    /// When the user saved the entry, when reported. `at` is the time the user gave for the carbs.
    public let enteredAt: Date?

    public init(id: String, at: Date, grams: Double, absorptionMinutes: Double?, enteredAt: Date? = nil) {
        self.id = id
        self.at = at
        self.grams = grams
        self.absorptionMinutes = absorptionMinutes
        self.enteredAt = enteredAt
    }
}

/// A temporary basal rate set by Loop. Running is not the same as delivered (spec §6.2).
public struct TempBasalRecord: Sendable, Hashable, Identifiable {
    public let id: String
    public let start: Date
    /// U/h as set.
    public let rate: Double
    public let durationMinutes: Double
    /// Units Loop reported for the whole record, when known.
    public let amount: Double?
    /// Loop uploads a pump suspension as a zero temp basal with the reason "suspend".
    public let isSuspend: Bool
    /// Loop's `syncIdentifier`: the same for every upload of one dose.
    public let syncID: String?

    public init(id: String, start: Date, rate: Double, durationMinutes: Double, amount: Double? = nil,
                isSuspend: Bool = false, syncID: String? = nil) {
        self.id = id
        self.start = start
        self.rate = rate
        self.durationMinutes = durationMinutes
        self.amount = amount
        self.isSuspend = isSuspend
        self.syncID = syncID
    }

    /// Planned end. A later temp basal or a suspend ends it earlier.
    public var plannedEnd: Date { start.addingTimeInterval(max(0, durationMinutes) * 60) }
}

/// A pump suspend or resume event.
public struct PumpEvent: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable { case suspend, resume }
    public let id: String
    public let at: Date
    public let kind: Kind

    public init(id: String, at: Date, kind: Kind) {
        self.id = id
        self.at = at
        self.kind = kind
    }
}

/// A Loop override ("Temporary Override") with its correction range, when reported.
public struct OverrideRecord: Sendable, Hashable, Identifiable {
    public let id: String
    public let start: Date
    /// Nil for an indefinite override.
    public let durationMinutes: Double?
    public let name: String?
    public let targetLow: GlucoseValue?
    public let targetHigh: GlucoseValue?

    public init(id: String, start: Date, durationMinutes: Double?, name: String?, targetLow: GlucoseValue?, targetHigh: GlucoseValue?) {
        self.id = id
        self.start = start
        self.durationMinutes = durationMinutes
        self.name = name
        self.targetLow = targetLow
        self.targetHigh = targetHigh
    }

    public var end: Date? { durationMinutes.map { start.addingTimeInterval(max(0, $0) * 60) } }

    public func isActive(at date: Date) -> Bool {
        date >= start && (end.map { date < $0 } ?? true)
    }
}

/// Treatments read from Nightscout, each list sorted oldest first.
public struct TreatmentLog: Sendable, Hashable {
    public var boluses: [BolusRecord]
    public var carbs: [CarbRecord]
    public var tempBasals: [TempBasalRecord]
    public var pumpEvents: [PumpEvent]
    public var overrides: [OverrideRecord]
    /// Bolus records whose amount is unknown. Never counted as zero units.
    public var unquantifiedBoluses: [UnquantifiedBolus]
    /// Sensor and site changes, exercise and notes: context only.
    public var events: [LoggedEvent]

    public init(boluses: [BolusRecord] = [], carbs: [CarbRecord] = [], tempBasals: [TempBasalRecord] = [],
                pumpEvents: [PumpEvent] = [], overrides: [OverrideRecord] = [], unquantifiedBoluses: [UnquantifiedBolus] = [],
                events: [LoggedEvent] = []) {
        self.boluses = boluses.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        self.carbs = carbs.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        self.tempBasals = tempBasals.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        self.pumpEvents = pumpEvents.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        self.overrides = overrides.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        self.unquantifiedBoluses = unquantifiedBoluses.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        self.events = events.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    public static let empty = TreatmentLog()

    /// Boluses and carbs with a time in `[start, end)`.
    public func boluses(from start: Date, to end: Date) -> [BolusRecord] {
        boluses.filter { $0.at >= start && $0.at < end }
    }

    public func carbs(from start: Date, to end: Date) -> [CarbRecord] {
        carbs.filter { $0.at >= start && $0.at < end }
    }
}

/// One entry of a daily schedule: the value from `startSeconds` after midnight (profile time zone)
/// until the next entry.
public struct ScheduleEntry<Value: Sendable & Hashable>: Sendable, Hashable {
    public let startSeconds: Int
    public let value: Value

    public init(startSeconds: Int, value: Value) {
        self.startSeconds = startSeconds
        self.value = value
    }
}

/// A correction range (Loop target), low to high.
public struct TargetRange: Sendable, Hashable {
    public let low: GlucoseValue
    public let high: GlucoseValue

    public init(low: GlucoseValue, high: GlucoseValue) {
        self.low = low
        self.high = high
    }

    /// "5.5–6.1", or a single value when both ends are equal as shown.
    public func label(in unit: GlucoseUnit) -> String {
        let l = low.formatted(in: unit), h = high.formatted(in: unit)
        return l == h ? l : "\(l)–\(h)"
    }
}

/// The active therapy profile as uploaded by Loop: name, start, basal and correction-range schedules.
/// Descriptive only. Loopus never edits or recommends therapy settings.
public struct TherapyProfile: Sendable, Hashable {
    public let name: String
    public let startAt: Date?
    public let timeZone: TimeZone?
    public let basal: [ScheduleEntry<Double>]
    public let targets: [ScheduleEntry<TargetRange>]
    /// Glucose change per unit of insulin, as uploaded. Shown only when settings are compared.
    public let sensitivities: [ScheduleEntry<GlucoseValue>]
    /// Grams of carbohydrate per unit of insulin, as uploaded.
    public let carbRatios: [ScheduleEntry<Double>]

    public init(name: String, startAt: Date?, timeZone: TimeZone?, basal: [ScheduleEntry<Double>], targets: [ScheduleEntry<TargetRange>],
                sensitivities: [ScheduleEntry<GlucoseValue>] = [], carbRatios: [ScheduleEntry<Double>] = []) {
        self.name = name
        self.startAt = startAt
        self.timeZone = timeZone
        self.basal = basal.sorted { $0.startSeconds < $1.startSeconds }
        self.targets = targets.sorted { $0.startSeconds < $1.startSeconds }
        self.sensitivities = sensitivities.sorted { $0.startSeconds < $1.startSeconds }
        self.carbRatios = carbRatios.sorted { $0.startSeconds < $1.startSeconds }
    }

    /// Scheduled basal rate (U/h) at `date`, or nil when the profile has no basal schedule.
    public func scheduledBasal(at date: Date) -> Double? {
        Self.value(in: basal, at: secondsOfDay(date))
    }

    /// Scheduled correction range at `date`, or nil when the profile has none.
    public func target(at date: Date) -> TargetRange? {
        Self.value(in: targets, at: secondsOfDay(date))
    }

    /// Uploaded carb ratio (g per U) at `date`, or nil when the profile has none.
    public func carbRatio(at date: Date) -> Double? {
        Self.value(in: carbRatios, at: secondsOfDay(date))
    }

    /// The next moment after `date` when the basal schedule changes, if it has more than one entry.
    public func nextBasalChange(after date: Date) -> Date? {
        guard basal.count > 1 else { return nil }
        let now = secondsOfDay(date)
        let next = basal.first { $0.startSeconds > now }?.startSeconds ?? (basal[0].startSeconds + 86_400)
        let change = date.addingTimeInterval(Double(next - now))
        // A DST change in between moves the clock, so correct by the change of the zone's offset.
        let zone = timeZone ?? .current
        let shifted = change.addingTimeInterval(Double(zone.secondsFromGMT(for: date) - zone.secondsFromGMT(for: change)))
        return shifted > date ? shifted : change
    }

    /// Seconds since midnight in the profile's time zone (the device's when it has none).
    public func secondsOfDay(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone ?? .current
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        return (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
    }

    private static func value<V: Sendable & Hashable>(in schedule: [ScheduleEntry<V>], at seconds: Int) -> V? {
        guard !schedule.isEmpty else { return nil }
        // Before the first entry the last entry of the previous day still applies.
        return (schedule.last { $0.startSeconds <= seconds } ?? schedule.last)?.value
    }
}
