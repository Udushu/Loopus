import Domain
import Foundation

/// The v3 collections Loopus reads.
public enum NightscoutCollection: String, CaseIterable, Sendable, Codable {
    case entries
    case treatments
    case devicestatus
    case profile

    public var endpoint: AllowlistedEndpoint {
        switch self {
        case .entries: .entries
        case .treatments: .treatments
        case .devicestatus: .deviceStatus
        case .profile: .profile
        }
    }

    /// Field that holds the event time, for date filters and sorting (docs/nightscout-api-mapping.md §3).
    public var dateField: String {
        switch self {
        case .entries: "date"
        case .treatments, .devicestatus, .profile: "created_at"
        }
    }
}

/// Why one record could not be used. The record is kept raw; the rest of the page is unaffected.
public enum ParseWarning: Error, Sendable, Hashable, CustomStringConvertible {
    case notAnObject
    case missingIdentifier
    case missingDate
    case notGlucose(type: String)
    case missingGlucose
    case invalidGlucose
    case unknownUnits

    public var description: String {
        switch self {
        case .notAnObject: "Record is not a JSON object."
        case .missingIdentifier: "Record has no identifier."
        case .missingDate: "Record has no valid time."
        case .notGlucose(let type): "Entry type \(type.prefix(20)) is not a CGM reading."
        case .missingGlucose: "Entry has no glucose value."
        case .invalidGlucose: "Glucose value is out of the plausible range."
        case .unknownUnits: "Entry has glucose units Loopus does not know."
        }
    }
}

/// A record as received: its source ID (if any) and every field, including unknown ones.
public struct NightscoutRecord: Sendable, Hashable {
    public let collection: NightscoutCollection
    /// `identifier`, else `_id` (docs/nightscout-api-mapping.md §4). Nil when neither is a non-empty string.
    public let sourceID: String?
    /// `srvModified` in epoch ms, when the server set it.
    public let serverModified: Date?
    /// `isValid == false` marks a deletion (HISTORY only).
    public let isDeleted: Bool
    public let json: JSONValue

    public init(collection: NightscoutCollection, json: JSONValue) {
        self.collection = collection
        self.json = json
        let id = json["identifier"]?.stringValue ?? json["_id"]?.stringValue
        self.sourceID = (id?.isEmpty == false) ? id : nil
        self.serverModified = json["srvModified"]?.dateValue
        self.isDeleted = json["isValid"]?.boolValue == false
    }

    /// Event time used for date windows: `date` for entries, `created_at` for the other collections
    /// (docs/nightscout-api-mapping.md §3), with the documented fallbacks.
    public var eventAt: Date? {
        switch collection {
        case .entries:
            json["date"]?.dateValue ?? json["dateString"]?.dateValue
        case .treatments, .devicestatus, .profile:
            json["created_at"]?.dateValue ?? json["date"]?.dateValue ?? json["startDate"]?.dateValue
        }
    }
}

// MARK: - Entries

/// One `sgv` entry, normalised to mg/dL. Original value and units stay in the raw record.
public struct EntryDTO: Sendable, Hashable {
    public let sourceID: String
    public let measuredAt: Date
    public let glucose: GlucoseValue
    public let trend: GlucoseTrend
    public let device: String?

    /// Plausible sensor range in mg/dL. Values outside are rejected, never clamped.
    static let plausibleMgdL: ClosedRange<Double> = 1...1000

    public static func decode(_ record: NightscoutRecord) -> Result<EntryDTO, ParseWarning> {
        let json = record.json
        guard json.objectValue != nil else { return .failure(.notAnObject) }
        guard let id = record.sourceID else { return .failure(.missingIdentifier) }
        let type = json["type"]?.stringValue ?? "sgv"
        guard type == "sgv" else { return .failure(.notGlucose(type: type)) }
        guard let date = json["date"]?.dateValue ?? json["dateString"]?.dateValue else {
            return .failure(.missingDate)
        }
        guard let raw = json["sgv"]?.doubleValue else { return .failure(.missingGlucose) }

        let value: GlucoseValue
        switch json["units"]?.stringValue?.lowercased() {
        case nil, "mg", "mg/dl", "mgdl":
            value = GlucoseValue(mgdL: raw)
        case "mmol", "mmol/l", "mmoll":
            value = GlucoseValue(mmolL: raw)
        default:
            return .failure(.unknownUnits)
        }
        guard plausibleMgdL.contains(value.mgdL) else { return .failure(.invalidGlucose) }

        return .success(EntryDTO(
            sourceID: id,
            measuredAt: date,
            glucose: value,
            trend: trend(from: json["direction"]?.stringValue),
            device: json["device"]?.stringValue
        ))
    }

    public var sample: GlucoseSample {
        GlucoseSample(id: sourceID, measuredAt: measuredAt, glucose: glucose, trend: trend, source: device ?? "Nightscout")
    }

    /// Nightscout direction names (docs/nightscout-api-mapping.md §6). Anything else is `unknown`.
    public static func trend(from direction: String?) -> GlucoseTrend {
        switch direction {
        case "DoubleUp": .doubleUp
        case "SingleUp": .singleUp
        case "FortyFiveUp": .fortyFiveUp
        case "Flat": .flat
        case "FortyFiveDown": .fortyFiveDown
        case "SingleDown": .singleDown
        case "DoubleDown": .doubleDown
        default: .unknown
        }
    }
}

// MARK: - Device status (Loop)

/// The Loop and pump fields Live uses (docs/nightscout-api-mapping.md §7).
/// Every field is optional: absent means "not reported", never zero.
public struct DeviceStatusDTO: Sendable, Hashable {
    public let sourceID: String
    public let createdAt: Date
    public let device: String?
    public let loop: LoopStatus?
    public let pump: PumpStatus?

    public struct LoopStatus: Sendable, Hashable {
        public let timestamp: Date?
        public let name: String?
        public let version: String?
        /// Units. Negative values are valid.
        public let iob: Double?
        public let iobAt: Date?
        /// Grams.
        public let cob: Double?
        public let cobAt: Date?
        public let predictedStart: Date?
        /// mg/dL, assumed 5 minutes apart (to verify on device). Empty when the forecast was rejected.
        public let predictedValues: [Double]
        /// True when `predicted.values` held something that is not a finite number. Dropping that element
        /// would move every later value 5 minutes earlier, so the whole forecast is rejected instead.
        public let predictedValuesRejected: Bool
        /// Enacted temp basal rate, U/h.
        public let enactedRate: Double?
        /// Enacted duration as uploaded (unit to verify on device).
        public let enactedDuration: Double?
        public let enactedAt: Date?
        public let enactedReceived: Bool?
        /// Automatic bolus sent with the enacted command, U. Not proof of delivery.
        public let enactedBolusVolume: Double?
        public let failureReason: String?

        /// Last predicted value; Loop has no separate eventual-BG field.
        public var eventualGlucose: GlucoseValue? {
            predictedValues.last.map { GlucoseValue(mgdL: $0) }
        }
    }

    public struct PumpStatus: Sendable, Hashable {
        public let clock: Date?
        public let reservoir: Double?
        public let batteryPercent: Double?
        public let batteryVoltage: Double?
        public let suspended: Bool?
        public let bolusing: Bool?
        public let manufacturer: String?
        public let model: String?
        /// Loop's pump message, such as "Signal Loss" (`reservoir_display_override`).
        public let message: String?
    }

    public static func decode(_ record: NightscoutRecord) -> Result<DeviceStatusDTO, ParseWarning> {
        let json = record.json
        guard json.objectValue != nil else { return .failure(.notAnObject) }
        guard let id = record.sourceID else { return .failure(.missingIdentifier) }
        guard let created = json["created_at"]?.dateValue
            ?? json["date"]?.dateValue
            ?? json.value(at: "loop.timestamp")?.dateValue else {
            return .failure(.missingDate)
        }
        return .success(DeviceStatusDTO(
            sourceID: id,
            createdAt: created,
            device: json["device"]?.stringValue,
            loop: json["loop"].flatMap(loopStatus),
            pump: json["pump"].flatMap(pumpStatus)
        ))
    }

    private static func loopStatus(_ l: JSONValue) -> LoopStatus? {
        guard l.objectValue != nil else { return nil }
        let elements = l.value(at: "predicted.values")?.arrayValue ?? []
        let numbers = elements.compactMap(\.doubleValue)
        let rejected = numbers.count != elements.count
        return LoopStatus(
            timestamp: l["timestamp"]?.dateValue,
            name: l["name"]?.stringValue,
            version: l["version"]?.stringValue,
            iob: l.value(at: "iob.iob")?.doubleValue,
            iobAt: l.value(at: "iob.timestamp")?.dateValue,
            cob: l.value(at: "cob.cob")?.doubleValue,
            cobAt: l.value(at: "cob.timestamp")?.dateValue,
            predictedStart: l.value(at: "predicted.startDate")?.dateValue,
            predictedValues: rejected ? [] : numbers,
            predictedValuesRejected: rejected,
            enactedRate: l.value(at: "enacted.rate")?.doubleValue,
            enactedDuration: l.value(at: "enacted.duration")?.doubleValue,
            enactedAt: l.value(at: "enacted.timestamp")?.dateValue,
            enactedReceived: l.value(at: "enacted.received")?.boolValue,
            enactedBolusVolume: l.value(at: "enacted.bolusVolume")?.doubleValue,
            failureReason: l["failureReason"]?.stringValue
        )
    }

    private static func pumpStatus(_ p: JSONValue) -> PumpStatus? {
        guard p.objectValue != nil else { return nil }
        return PumpStatus(
            clock: p["clock"]?.dateValue,
            reservoir: p["reservoir"]?.doubleValue,
            batteryPercent: p.value(at: "battery.percent")?.doubleValue,
            batteryVoltage: p.value(at: "battery.voltage")?.doubleValue,
            suspended: p["suspended"]?.boolValue,
            bolusing: p["bolusing"]?.boolValue,
            manufacturer: p["manufacturer"]?.stringValue,
            model: p["model"]?.stringValue,
            message: p["reservoir_display_override"]?.stringValue
        )
    }
}

// MARK: - Server information

/// `/api/v3/version` and `/api/v3/status` results (docs/nightscout-api-mapping.md §2).
public struct ServerStatus: Sendable, Hashable {
    public let version: String?
    public let apiVersion: String?
    public let serverDate: Date?
    /// Per collection, e.g. `"r"` or `"crud"`. Empty from `/version`.
    public let apiPermissions: [String: String]

    public func canRead(_ collection: NightscoutCollection) -> Bool {
        apiPermissions[collection.rawValue]?.contains("r") == true
    }

    init(result: JSONValue) {
        version = result["version"]?.stringValue
        apiVersion = result["apiVersion"]?.stringValue
        serverDate = result["srvDate"]?.dateValue
        var perms: [String: String] = [:]
        for (k, v) in result["apiPermissions"]?.objectValue ?? [:] {
            if let s = v.stringValue { perms[k] = s }
        }
        apiPermissions = perms
    }
}

/// `/api/v3/lastModified` result: last modification per collection, nil when unknown.
public struct LastModified: Sendable, Hashable {
    public let serverDate: Date?
    public let collections: [NightscoutCollection: Date]

    init(result: JSONValue) {
        serverDate = result["srvDate"]?.dateValue
        var map: [NightscoutCollection: Date] = [:]
        for c in NightscoutCollection.allCases {
            if let d = result.value(at: "collections.\(c.rawValue)")?.dateValue { map[c] = d }
        }
        collections = map
    }
}
