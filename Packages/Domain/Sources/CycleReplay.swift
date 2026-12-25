import Foundation

// Cycle replay (ADR 0017): what Loop reported at one past instant, kept as it was uploaded.
// Descriptive only. Nothing here is a dose, a recommendation or proof that a command was delivered.

/// Whether an anchor is a cycle time that Loop reported, or only the time a record was uploaded.
public enum ReplayAnchorKind: String, Sendable, Hashable {
    /// `loop.timestamp` was reported.
    case reportedCycle
    /// No cycle time: the anchor is the upload time, and it is not counted as a cycle.
    case uploadOnly
}

/// The instant a replay looks at.
public struct ReplayAnchor: Sendable, Hashable {
    /// Opaque local record ID. Never displayed, logged or exported.
    public let sourceID: String
    /// The reported cycle time, or the upload time for `.uploadOnly`.
    public let anchorAt: Date
    /// Nightscout `created_at` of the record the anchor comes from.
    public let uploadedAt: Date
    public let kind: ReplayAnchorKind
    /// The uploading device as reported (`device`), nil when not reported.
    public let sourceDiscriminator: String?

    public init(sourceID: String, anchorAt: Date, uploadedAt: Date, kind: ReplayAnchorKind, sourceDiscriminator: String?) {
        self.sourceID = sourceID
        self.anchorAt = anchorAt
        self.uploadedAt = uploadedAt
        self.kind = kind
        self.sourceDiscriminator = sourceDiscriminator
    }
}

/// The time shown for a reported value: its own time when the upload gave one, otherwise the upload time.
public struct ReplayFieldTime: Sendable, Hashable {
    public enum Basis: String, Sendable, Hashable {
        /// The value's own timestamp, as uploaded.
        case reported
        /// No timestamp of its own; the upload time is shown and labelled as such.
        case uploadTimeFallback
    }

    public let at: Date
    public let basis: Basis

    public init(at: Date, basis: Basis) {
        self.at = at
        self.basis = basis
    }

    /// The value is timed after the anchor, so it was reported later and was not known at the anchor.
    public func isAfter(_ anchor: Date) -> Bool { at > anchor }
}

/// Whether the cache holds a forecast for an upload. The values are read only for a selected upload.
public enum ReplayForecastStatus: Sendable, Hashable {
    /// None was reported, or it was rejected because an element was not a number.
    case notStored
    /// Stored. `spacingChecked` is false for records cached by an older build, which dropped elements
    /// that were not numbers and could so have moved later values earlier.
    case stored(spacingChecked: Bool)
}

/// One device-status upload as reported, for cycle replay. Every value is optional: nil is "not reported",
/// never zero or false. Values come from this upload only; nothing is filled in from another upload.
public struct ReplayTelemetry: Sendable, Hashable {
    public let sourceID: String
    public let uploadedAt: Date
    public let device: String?

    /// The upload had a Loop section at all.
    public let hasLoop: Bool
    public let loopAt: Date?
    public let loopName: String?
    public let loopVersion: String?
    /// Units. Negative values are valid.
    public let iob: Double?
    public let iobAt: Date?
    /// Grams.
    public let cob: Double?
    public let cobAt: Date?
    /// Last forecast value, mg/dL.
    public let eventualMgdL: Double?
    /// Temp basal command, U/h. A command, not proof of delivery.
    public let enactedRate: Double?
    /// As uploaded. The unit is not verified, so it is never converted.
    public let enactedDurationAsUploaded: Double?
    public let enactedAt: Date?
    public let enactedReceived: Bool?
    /// Automatic bolus command, U. Never counted as delivered.
    public let enactedBolusVolume: Double?
    public let failureReason: String?

    public let hasPump: Bool
    public let pumpClock: Date?
    public let reservoir: Double?
    public let batteryPercent: Double?
    public let suspended: Bool?
    public let bolusing: Bool?

    public let forecast: ReplayForecastStatus
    /// As reported in the pump section, for the source details.
    public let pumpManufacturer: String?
    public let pumpModel: String?

    public init(
        sourceID: String, uploadedAt: Date, device: String? = nil,
        hasLoop: Bool, loopAt: Date? = nil, loopName: String? = nil, loopVersion: String? = nil,
        iob: Double? = nil, iobAt: Date? = nil, cob: Double? = nil, cobAt: Date? = nil, eventualMgdL: Double? = nil,
        enactedRate: Double? = nil, enactedDurationAsUploaded: Double? = nil, enactedAt: Date? = nil,
        enactedReceived: Bool? = nil, enactedBolusVolume: Double? = nil, failureReason: String? = nil,
        hasPump: Bool = false, pumpClock: Date? = nil, reservoir: Double? = nil, batteryPercent: Double? = nil,
        suspended: Bool? = nil, bolusing: Bool? = nil,
        forecast: ReplayForecastStatus = .notStored,
        pumpManufacturer: String? = nil, pumpModel: String? = nil
    ) {
        self.sourceID = sourceID
        self.uploadedAt = uploadedAt
        self.device = device
        self.hasLoop = hasLoop
        self.loopAt = loopAt
        self.loopName = loopName
        self.loopVersion = loopVersion
        self.iob = iob
        self.iobAt = iobAt
        self.cob = cob
        self.cobAt = cobAt
        self.eventualMgdL = eventualMgdL
        self.enactedRate = enactedRate
        self.enactedDurationAsUploaded = enactedDurationAsUploaded
        self.enactedAt = enactedAt
        self.enactedReceived = enactedReceived
        self.enactedBolusVolume = enactedBolusVolume
        self.failureReason = failureReason
        self.hasPump = hasPump
        self.pumpClock = pumpClock
        self.reservoir = reservoir
        self.batteryPercent = batteryPercent
        self.suspended = suspended
        self.bolusing = bolusing
        self.forecast = forecast
        self.pumpManufacturer = pumpManufacturer
        self.pumpModel = pumpModel
    }

    /// Time of the IOB value, nil when no IOB was reported.
    public var iobTime: ReplayFieldTime? { iob == nil ? nil : Self.time(iobAt, fallback: uploadedAt) }
    /// Time of the COB value, nil when no COB was reported.
    public var cobTime: ReplayFieldTime? { cob == nil ? nil : Self.time(cobAt, fallback: uploadedAt) }

    private static func time(_ own: Date?, fallback: Date) -> ReplayFieldTime {
        own.map { ReplayFieldTime(at: $0, basis: .reported) } ?? ReplayFieldTime(at: fallback, basis: .uploadTimeFallback)
    }
}

/// What a replay cycle needs to be read with care.
public enum ReplayFlag: String, Sendable, Hashable, CaseIterable {
    /// No device was reported, so repeated uploads cannot be shown to be the same cycle. Kept apart.
    case sourceNotReported
    /// Another device reported a cycle at the same instant. Kept apart, never merged.
    case timestampSharedWithOtherSource
    /// A later upload repeated an earlier cycle time with a new failure. Shown at its upload time;
    /// it is not proof that a cycle ran at the old time.
    case repeatsEarlierCycleTime
    /// The upload time is before the cycle time: a clock may be off.
    case uploadedBeforeCycleTime
}

/// One anchor with the uploads that report it. The original is the earliest retained upload: the server
/// may have replaced an earlier revision, so it is not guaranteed to be the first version ever sent.
/// Fields are never merged across uploads; alternates stay whole and separate.
public struct ReplayCycle: Sendable, Hashable, Identifiable {
    public let anchor: ReplayAnchor
    public let original: ReplayTelemetry
    /// Later uploads with the same device and cycle time, oldest first.
    public let alternates: [ReplayTelemetry]
    public let flags: Set<ReplayFlag>
    /// For `.repeatsEarlierCycleTime`: the cycle time that was repeated.
    public let repeatedCycleAt: Date?

    public init(anchor: ReplayAnchor, original: ReplayTelemetry, alternates: [ReplayTelemetry] = [],
                flags: Set<ReplayFlag> = [], repeatedCycleAt: Date? = nil) {
        self.anchor = anchor
        self.original = original
        self.alternates = alternates
        self.flags = flags
        self.repeatedCycleAt = repeatedCycleAt
    }

    public var id: String { anchor.sourceID }
    /// Uploads behind this anchor, the original included.
    public var uploadCount: Int { 1 + alternates.count }
}

/// The anchors of one interval and the device-only uploads in it, in a stable order.
/// Scoped to one site and one read of the cache.
public struct ReplayWindow: Sendable, Hashable {
    public let interval: HalfOpenDateInterval
    /// By anchor time, then reported cycles before upload-only records, then record ID.
    public let cycles: [ReplayCycle]
    /// Uploads without a Loop section: context only, never cycles.
    public let deviceOnly: [ReplayTelemetry]

    public init(interval: HalfOpenDateInterval, cycles: [ReplayCycle], deviceOnly: [ReplayTelemetry]) {
        self.interval = interval
        self.cycles = cycles
        self.deviceOnly = deviceOnly
    }

    public var reportedCycleCount: Int { cycles.filter { $0.anchor.kind == .reportedCycle }.count }
}

/// The measured reading at or before an anchor. It is the preceding CGM reading, not necessarily what Loop used.
public struct ReplayAnchorReading: Sendable, Hashable {
    public let sample: GlucoseSample
    /// Anchor time minus measured time, ≥ 0.
    public let age: TimeInterval
    /// Display-only freshness at the anchor, from `FreshnessPolicy`.
    public let freshness: Freshness

    public init(sample: GlucoseSample, age: TimeInterval, freshness: Freshness) {
        self.sample = sample
        self.age = age
        self.freshness = freshness
    }
}

/// A stored forecast that passed the replay checks. Values in mg/dL from `startAt`, `interval` apart.
/// It belongs to one upload. Never a measurement and never a dose.
public struct ReplayForecast: Sendable, Hashable {
    public let sourceID: String
    /// The forecast's own start, not the cycle time.
    public let startAt: Date
    public let interval: TimeInterval
    public let valuesMgdL: [Double]
    /// True while the 5-minute spacing is an assumption, not read from the upload.
    public let intervalIsAssumed: Bool

    public init(sourceID: String, startAt: Date, interval: TimeInterval, valuesMgdL: [Double], intervalIsAssumed: Bool) {
        self.sourceID = sourceID
        self.startAt = startAt
        self.interval = interval
        self.valuesMgdL = valuesMgdL
        self.intervalIsAssumed = intervalIsAssumed
    }

    /// Time of the last value.
    public var endAt: Date { startAt.addingTimeInterval(Double(max(valuesMgdL.count - 1, 0)) * interval) }

    /// The forecast at `date`, linear between its two nearest points. Nil outside its points: never extrapolated.
    public func value(at date: Date) -> Double? {
        LoopForecast(id: sourceID, issuedAt: startAt, startAt: startAt, interval: interval, valuesMgdL: valuesMgdL).value(at: date)
    }
}

// MARK: - Context reconstructed from the cache (PR 3)

/// One uploaded profile with the time the server received it, when that is known.
public struct ReplayProfileVersion: Sendable, Hashable {
    public let profile: TherapyProfile
    /// `srvCreated`, else `created_at`. Nil when neither is reported.
    public let uploadedAt: Date?

    public init(profile: TherapyProfile, uploadedAt: Date?) {
        self.profile = profile
        self.uploadedAt = uploadedAt
    }
}

/// What the saved data says about the time of a cycle, read now. Not necessarily what Loop knew then.
public struct ReplayContext: Sendable, Hashable {
    public enum ProfileProvenance: Sendable, Hashable {
        /// Uploaded at or before the cycle (within the clock tolerance).
        case uploadedBefore
        /// Uploaded after the cycle, with an earlier start: it describes the time, but Loop may not have had it.
        case uploadedAfter
        /// The server gave no upload time.
        case uploadTimeUnknown
    }

    /// The profile version whose start is the latest at or before the anchor. Nil before the first known one:
    /// no later profile is ever used for an earlier time.
    public let profile: TherapyProfile?
    public let profileUploadedAt: Date?
    public let profileProvenance: ProfileProvenance?
    /// From that profile's schedule at the anchor. Nil when unknown.
    public let scheduledBasal: Double?
    public let target: TargetRange?
    /// The logged override running at the anchor.
    public let override: OverrideRecord?
    /// The logged temp basal running at the anchor. Separate from the command in the upload: never added to it.
    public let loggedTempBasal: TempBasalRecord?
    /// Treatments were downloaded for the anchor, so "no override" and "no temp basal" can be said.
    public let treatmentsCovered: Bool

    public init(profile: TherapyProfile?, profileUploadedAt: Date?, profileProvenance: ProfileProvenance?,
                scheduledBasal: Double?, target: TargetRange?, override: OverrideRecord?,
                loggedTempBasal: TempBasalRecord?, treatmentsCovered: Bool) {
        self.profile = profile
        self.profileUploadedAt = profileUploadedAt
        self.profileProvenance = profileProvenance
        self.scheduledBasal = scheduledBasal
        self.target = target
        self.override = override
        self.loggedTempBasal = loggedTempBasal
        self.treatmentsCovered = treatmentsCovered
    }
}

/// A reported value of an upload, for comparing the uploads of one cycle. Values are never merged.
public enum ReplayField: String, Sendable, Hashable, CaseIterable {
    case iob, cob, eventual, forecast, command, automaticBolus, failure, pump
}
