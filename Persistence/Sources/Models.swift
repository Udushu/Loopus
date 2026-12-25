import Domain
import Foundation
import NightscoutClient

/// A stored device status, flattened. Every Loop and pump value is optional:
/// nil means "not reported", never zero. `hasLoop` / `hasPump` say whether the section existed at all.
public struct DeviceSnapshot: Sendable, Hashable {
    public var sourceID: String
    public var createdAt: Date
    public var device: String?

    public var hasLoop: Bool
    public var loopAt: Date?
    public var loopName: String?
    public var loopVersion: String?
    /// Units; negative values are valid.
    public var iob: Double?
    public var iobAt: Date?
    /// Grams.
    public var cob: Double?
    public var cobAt: Date?
    public var eventualGlucose: GlucoseValue?
    public var enactedRate: Double?
    public var enactedDuration: Double?
    public var enactedAt: Date?
    public var enactedReceived: Bool?
    public var enactedBolusVolume: Double?
    public var failureReason: String?

    public var hasPump: Bool
    public var pumpClock: Date?
    public var reservoir: Double?
    public var batteryPercent: Double?
    public var batteryVoltage: Double?
    public var suspended: Bool?
    public var bolusing: Bool?
    public var pumpManufacturer: String?
    public var pumpModel: String?

    public init(_ dto: DeviceStatusDTO) {
        sourceID = dto.sourceID
        createdAt = dto.createdAt
        device = dto.device
        let loop = dto.loop
        hasLoop = loop != nil
        loopAt = loop?.timestamp
        loopName = loop?.name
        loopVersion = loop?.version
        iob = loop?.iob
        iobAt = loop?.iobAt
        cob = loop?.cob
        cobAt = loop?.cobAt
        eventualGlucose = loop?.eventualGlucose
        enactedRate = loop?.enactedRate
        enactedDuration = loop?.enactedDuration
        enactedAt = loop?.enactedAt
        enactedReceived = loop?.enactedReceived
        enactedBolusVolume = loop?.enactedBolusVolume
        failureReason = loop?.failureReason
        let pump = dto.pump
        hasPump = pump != nil
        pumpClock = pump?.clock
        reservoir = pump?.reservoir
        batteryPercent = pump?.batteryPercent
        batteryVoltage = pump?.batteryVoltage
        suspended = pump?.suspended
        bolusing = pump?.bolusing
        pumpManufacturer = pump?.manufacturer
        pumpModel = pump?.model
    }

    init(sourceID: String, createdAt: Date, hasLoop: Bool, hasPump: Bool) {
        self.sourceID = sourceID
        self.createdAt = createdAt
        self.hasLoop = hasLoop
        self.hasPump = hasPump
    }
}

/// Loop's forecast from one device status: values in mg/dL from `startAt`, `interval` apart.
public struct StoredPrediction: Sendable, Hashable {
    public var snapshotID: String
    public var startAt: Date
    public var interval: TimeInterval
    public var valuesMgdL: [Double]

    /// Loop uploads 5-minute predictions (docs/nightscout-api-mapping.md §7, to verify on device).
    public static let loopInterval: TimeInterval = 5 * 60

    public var points: [(at: Date, glucose: GlucoseValue)] {
        valuesMgdL.enumerated().map { (startAt.addingTimeInterval(Double($0.offset) * interval), GlucoseValue(mgdL: $0.element)) }
    }
}

/// Uploads read for cycle replay. `isTruncated` is true when the interval held more than the limit.
public struct ReplayTelemetryPage: Sendable, Hashable {
    public var telemetry: [ReplayTelemetry]
    public var isTruncated: Bool

    public init(telemetry: [ReplayTelemetry], isTruncated: Bool) {
        self.telemetry = telemetry
        self.isTruncated = isTruncated
    }
}

extension ReplayTelemetry {
    /// The stored snapshot as reported, for cycle replay. The enacted duration keeps its uploaded number.
    public init(_ s: DeviceSnapshot, forecast: ReplayForecastStatus) {
        self.init(
            sourceID: s.sourceID, uploadedAt: s.createdAt, device: s.device,
            hasLoop: s.hasLoop, loopAt: s.loopAt, loopName: s.loopName, loopVersion: s.loopVersion,
            iob: s.iob, iobAt: s.iobAt, cob: s.cob, cobAt: s.cobAt, eventualMgdL: s.eventualGlucose?.mgdL,
            enactedRate: s.enactedRate, enactedDurationAsUploaded: s.enactedDuration, enactedAt: s.enactedAt,
            enactedReceived: s.enactedReceived, enactedBolusVolume: s.enactedBolusVolume, failureReason: s.failureReason,
            hasPump: s.hasPump, pumpClock: s.pumpClock, reservoir: s.reservoir, batteryPercent: s.batteryPercent,
            suspended: s.suspended, bolusing: s.bolusing,
            forecast: forecast, pumpManufacturer: s.pumpManufacturer, pumpModel: s.pumpModel
        )
    }
}

/// Sync checkpoint of one collection of one site. Persisted in the same transaction as the page it describes.
public struct SyncState: Sendable, Hashable {
    public var site: SiteID
    public var collection: NightscoutCollection
    /// Event time of the newest record seen; incremental sync starts an overlap window before it.
    public var newestEventAt: Date?
    /// Oldest time the cache covers for this collection (not proof that data exists there).
    public var oldestCoveredAt: Date?
    /// Backfill moves backwards from now; this is the start of the newest window not yet fetched.
    public var backfillCursor: Date?
    public var backfillComplete: Bool
    public var lastSuccessAt: Date?
    public var lastAttemptAt: Date?
    /// A redacted, user-facing description of the last error.
    public var lastError: String?

    public init(site: SiteID, collection: NightscoutCollection) {
        self.site = site
        self.collection = collection
        backfillComplete = false
    }
}

/// What one ingest did.
public struct IngestSummary: Sendable, Equatable {
    /// Raw records inserted or updated.
    public var stored = 0
    /// Records ignored because the cache already holds a newer server version.
    public var skippedOlder = 0
    /// Records the server marked as deleted (`isValid: false`).
    public var deleted = 0
    /// Records kept raw but not usable (see `ParseWarning`).
    public var warnings = 0
    /// Records without `identifier` or `_id`, keyed by a content fingerprint instead.
    public var fingerprinted = 0
    /// Newest event time among the records.
    public var newestEventAt: Date?
    /// Oldest event time among the records.
    public var oldestEventAt: Date?

    public init() {}
}
