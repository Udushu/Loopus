import Domain
import Foundation

/// The pump section of one device status.
public struct PumpReport: Sendable, Hashable {
    /// Upload time.
    public let at: Date
    /// Nil when Loop sent no number, which does not mean empty.
    public let reservoirUnits: Double?
    public let manufacturer: String?
    /// Loop's short pump message, such as "Signal Loss". In the language of Loop's phone.
    public let message: String?

    public init(at: Date, reservoirUnits: Double?, manufacturer: String?, message: String?) {
        self.at = at
        self.reservoirUnits = reservoirUnits
        self.manufacturer = manufacturer
        self.message = message
    }
}

/// What the cache knows about the pump, for `PodStatus`.
public struct PodStatusInputs: Sendable, Hashable {
    /// The newest upload with a pump section.
    public var pump: PumpReport?
    /// The newest upload with a reservoir number.
    public var lastReservoir: ReservoirReading?
    public var siteChanges: [LoggedEvent]
    /// The time for which every device status was downloaded.
    public var covered: HalfOpenDateInterval?

    public init(pump: PumpReport?, lastReservoir: ReservoirReading?, siteChanges: [LoggedEvent], covered: HalfOpenDateInterval?) {
        self.pump = pump
        self.lastReservoir = lastReservoir
        self.siteChanges = siteChanges
        self.covered = covered
    }
}

/// Reservoir and pod life for Live (ADR 0018). Display only, never an alarm.
///
/// Loop sends no reservoir number while an Omnipod holds more than 50 U, because the pod cannot measure it,
/// and none when its last reading is older than 15 minutes. It never sends the expiry.
public struct PodStatus: Sendable, Hashable {
    public enum Reservoir: Sendable, Hashable {
        /// A number Loop sent, and when. Not recent: the last one of this pod.
        case units(Double, at: Date, isRecent: Bool)
        /// More than the pod can measure.
        case above(Double)
        case notReported
    }

    /// An estimate from the last site change: Loop's own times are not uploaded.
    public struct Expiry: Sendable, Hashable {
        public let expiresAt: Date
        /// When the pod stops delivering.
        public let stopsAt: Date
        /// Time until `expiresAt`, never negative.
        public let remaining: TimeInterval
        public var isExpired: Bool { remaining <= 0 }
    }

    /// Nominal life, and the life after which a pod stops (OmnipodKit `Pod.swift`).
    public static let nominalLife: TimeInterval = 72 * 3600
    public static let serviceLife: TimeInterval = 80 * 3600
    /// The highest level a pod can measure.
    public static let maximumReading = 50.0
    /// Loop repeats a reservoir number for this long. An older upload is not recent.
    public static let recentLimit: TimeInterval = 15 * 60

    public let reservoir: Reservoir
    /// Nil when the pump is not an Omnipod or the start of the pod is not known.
    public let expiry: Expiry?
    /// Loop's pump message, only from a recent upload.
    public let message: String?

    public init(_ inputs: PodStatusInputs, now: Date) {
        guard let pump = inputs.pump else {
            reservoir = .notReported
            expiry = nil
            message = nil
            return
        }
        func isRecent(_ at: Date) -> Bool { now.timeIntervalSince(at) <= Self.recentLimit }

        let text = pump.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        message = isRecent(pump.at) && !text.isEmpty ? text : nil

        // "Insulet" is the manufacturer Loop sends for every Omnipod.
        let isOmnipod = pump.manufacturer?.lowercased() == "insulet"
        let start = isOmnipod ? Self.podStart(inputs.siteChanges, now: now) : nil
        expiry = start.map {
            let expiresAt = $0.addingTimeInterval(Self.nominalLife)
            return Expiry(expiresAt: expiresAt, stopsAt: $0.addingTimeInterval(Self.serviceLife),
                          remaining: max(0, expiresAt.timeIntervalSince(now)))
        }

        // Right after a change, Loop can still send the number of the old pod. A new pod starts above 50 U.
        func isThisPod(_ at: Date) -> Bool { start.map { at > $0.addingTimeInterval(Self.recentLimit) } ?? true }

        if let units = pump.reservoirUnits, isThisPod(pump.at) {
            reservoir = .units(units, at: pump.at, isRecent: isRecent(pump.at))
        } else if start != nil, let last = inputs.lastReservoir, isThisPod(last.at) {
            reservoir = .units(last.units, at: last.at, isRecent: false)
        } else if let start, isRecent(pump.at), pump.at >= start, message == nil,
                  let covered = inputs.covered, covered.start <= start,
                  pump.at.timeIntervalSince(covered.end) <= Self.recentLimit {
            reservoir = .above(Self.maximumReading)
        } else {
            reservoir = .notReported
        }
    }

    /// The newest site change, or nil when that pod must have been replaced since.
    private static func podStart(_ events: [LoggedEvent], now: Date) -> Date? {
        guard let start = SiteReport.changes(events.filter { $0.at <= now }).last,
              now.timeIntervalSince(start) < serviceLife else { return nil }
        return start
    }
}
