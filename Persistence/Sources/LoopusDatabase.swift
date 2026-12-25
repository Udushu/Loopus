import Domain
import Foundation
import GRDB
import NightscoutClient

/// The local cache (ADR 0005). Every write is one transaction; every row is scoped to a `SiteID`.
public final class LoopusDatabase: Sendable {
    let writer: any DatabaseWriter

    init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try Schema.migrator.migrate(writer)
    }

    /// An in-memory database, for tests and previews.
    public static func inMemory() throws -> LoopusDatabase {
        try LoopusDatabase(writer: DatabaseQueue())
    }

    /// The on-disk cache in Application Support/LoopusCache: excluded from backups,
    /// protected `completeUntilFirstUserAuthentication` on iOS.
    public static func openDefault() throws -> LoopusDatabase {
        let directory = try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("LoopusCache", isDirectory: true)
        return try open(directory: directory)
    }

    /// Opens (or creates) the cache in `directory`.
    public static func open(directory: URL) throws -> LoopusDatabase {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: protectionAttributes)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var dir = directory
        try dir.setResourceValues(excluded)

        let pool = try DatabasePool(path: directory.appendingPathComponent("cache.sqlite").path)
        let db = try LoopusDatabase(writer: pool)
        try protectFiles(in: directory)
        return db
    }

    private static var protectionAttributes: [FileAttributeKey: Any]? {
        #if os(iOS)
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        nil
        #endif
    }

    private static func protectFiles(in directory: URL) throws {
        guard let attributes = protectionAttributes else { return }
        let fm = FileManager.default
        for name in try fm.contentsOfDirectory(atPath: directory.path) {
            try fm.setAttributes(attributes, ofItemAtPath: directory.appendingPathComponent(name).path)
        }
    }

    // MARK: Ingest

    /// Stores one page of records and, if given, the sync checkpoint, in a single transaction.
    /// A record replaces a stored one unless the stored copy has a newer `srvModified`.
    /// Short or empty pages never delete anything; only `isValid: false` does.
    @discardableResult
    public func ingest(
        site: SiteID,
        collection: NightscoutCollection,
        records: [NightscoutRecord],
        receivedAt: Date,
        checkpoint: SyncState? = nil
    ) throws -> IngestSummary {
        try writer.write { db in
            var summary = IngestSummary()
            for record in records {
                try Self.ingest(record, site: site, collection: collection, receivedAt: receivedAt, db: db, summary: &summary)
            }
            if let checkpoint {
                try Self.save(checkpoint, db: db)
            }
            return summary
        }
    }

    private static func ingest(
        _ record: NightscoutRecord,
        site: SiteID,
        collection: NightscoutCollection,
        receivedAt: Date,
        db: Database,
        summary: inout IngestSummary
    ) throws {
        let payload = record.json.encoded()
        let sourceID: String
        let fingerprinted: Bool
        if let id = record.sourceID {
            sourceID = id
            fingerprinted = false
        } else {
            sourceID = "fp:" + Hashing.hex(payload)
            fingerprinted = true
            summary.fingerprinted += 1
        }

        // Decode first so the warning is stored with the raw record.
        var entry: EntryDTO?
        var status: DeviceStatusDTO?
        var warning: ParseWarning?
        let keyed = fingerprinted ? NightscoutRecord(collection: collection, json: Self.withIdentifier(record.json, sourceID)) : record
        if !record.isDeleted {
            switch collection {
            case .entries:
                switch EntryDTO.decode(keyed) {
                case .success(let e): entry = e
                case .failure(let w): warning = w
                }
            case .devicestatus:
                switch DeviceStatusDTO.decode(keyed) {
                case .success(let s): status = s
                case .failure(let w): warning = w
                }
            case .treatments, .profile:
                if record.json.objectValue == nil { warning = .notAnObject }
            }
        }
        if warning != nil { summary.warnings += 1 }

        let eventAt = record.eventAt
        try db.execute(
            sql: """
                INSERT INTO rawRecord
                    (site, collection, sourceID, idIsFingerprint, serverModified, eventAt, ingestedAt,
                     payload, schemaVersion, parseWarning, isDeleted)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (site, collection, sourceID) DO UPDATE SET
                    serverModified = excluded.serverModified,
                    eventAt = excluded.eventAt,
                    ingestedAt = excluded.ingestedAt,
                    payload = excluded.payload,
                    schemaVersion = excluded.schemaVersion,
                    parseWarning = excluded.parseWarning,
                    isDeleted = excluded.isDeleted
                WHERE rawRecord.serverModified IS NULL
                   OR excluded.serverModified IS NULL
                   OR excluded.serverModified >= rawRecord.serverModified
                """,
            arguments: StatementArguments([
                site.rawValue, collection.rawValue, sourceID, fingerprinted,
                record.serverModified?.timeIntervalSince1970, eventAt?.timeIntervalSince1970,
                receivedAt.timeIntervalSince1970, payload, Schema.parserVersion,
                warning.map { String(describing: $0) }, record.isDeleted,
            ] as [(any DatabaseValueConvertible)?])
        )
        guard db.changesCount > 0 else {
            summary.skippedOlder += 1
            return
        }
        summary.stored += 1
        if let eventAt {
            summary.newestEventAt = max(summary.newestEventAt ?? eventAt, eventAt)
            summary.oldestEventAt = min(summary.oldestEventAt ?? eventAt, eventAt)
        }
        if record.isDeleted { summary.deleted += 1 }

        // Derived rows follow the raw record: replaced when valid, removed when deleted or now invalid.
        switch collection {
        case .entries:
            if let entry {
                try upsert(entry, site: site, db: db)
            } else {
                try db.execute(sql: "DELETE FROM glucoseSample WHERE site = ? AND sourceID = ?", arguments: [site.rawValue, sourceID])
            }
        case .devicestatus:
            if let status {
                try upsert(DeviceSnapshot(status), prediction: status.loop, site: site, db: db)
            } else {
                try db.execute(sql: "DELETE FROM deviceSnapshot WHERE site = ? AND sourceID = ?", arguments: [site.rawValue, sourceID])
                try db.execute(sql: "DELETE FROM prediction WHERE site = ? AND snapshotID = ?", arguments: [site.rawValue, sourceID])
            }
        case .treatments, .profile:
            break
        }
    }

    private static func withIdentifier(_ json: JSONValue, _ id: String) -> JSONValue {
        guard var object = json.objectValue else { return json }
        object["identifier"] = .string(id)
        return .object(object)
    }

    private static func upsert(_ e: EntryDTO, site: SiteID, db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO glucoseSample (site, sourceID, measuredAt, mgdL, trend, source)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT (site, sourceID) DO UPDATE SET
                    measuredAt = excluded.measuredAt, mgdL = excluded.mgdL,
                    trend = excluded.trend, source = excluded.source
                """,
            arguments: [site.rawValue, e.sourceID, e.measuredAt.timeIntervalSince1970, e.glucose.mgdL, e.trend.rawValue, e.sample.source]
        )
    }

    private static func upsert(_ s: DeviceSnapshot, prediction loop: DeviceStatusDTO.LoopStatus?, site: SiteID, db: Database) throws {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO deviceSnapshot (
                    site, sourceID, createdAt, device,
                    hasLoop, loopAt, loopName, loopVersion, iob, iobAt, cob, cobAt, eventualMgdL,
                    enactedRate, enactedDuration, enactedAt, enactedReceived, enactedBolusVolume, failureReason,
                    hasPump, pumpClock, reservoir, batteryPercent, batteryVoltage, suspended, bolusing,
                    pumpManufacturer, pumpModel)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: StatementArguments([
                site.rawValue, s.sourceID, s.createdAt.timeIntervalSince1970, s.device,
                s.hasLoop, s.loopAt?.timeIntervalSince1970, s.loopName, s.loopVersion,
                s.iob, s.iobAt?.timeIntervalSince1970, s.cob, s.cobAt?.timeIntervalSince1970, s.eventualGlucose?.mgdL,
                s.enactedRate, s.enactedDuration, s.enactedAt?.timeIntervalSince1970, s.enactedReceived,
                s.enactedBolusVolume, s.failureReason,
                s.hasPump, s.pumpClock?.timeIntervalSince1970, s.reservoir, s.batteryPercent, s.batteryVoltage,
                s.suspended, s.bolusing, s.pumpManufacturer, s.pumpModel,
            ] as [(any DatabaseValueConvertible)?])
        )
        if let loop, let start = loop.predictedStart, !loop.predictedValues.isEmpty {
            let json = String(decoding: try JSONEncoder().encode(loop.predictedValues), as: UTF8.self)
            try db.execute(
                sql: "INSERT OR REPLACE INTO prediction (site, snapshotID, startAt, intervalSeconds, valuesJSON) VALUES (?, ?, ?, ?, ?)",
                arguments: [site.rawValue, s.sourceID, start.timeIntervalSince1970, StoredPrediction.loopInterval, json]
            )
        } else {
            try db.execute(sql: "DELETE FROM prediction WHERE site = ? AND snapshotID = ?", arguments: [site.rawValue, s.sourceID])
        }
    }

    // MARK: Sync state

    public func syncState(site: SiteID, collection: NightscoutCollection) throws -> SyncState? {
        try writer.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM syncState WHERE site = ? AND collection = ?",
                arguments: [site.rawValue, collection.rawValue]
            ) else { return nil }
            var s = SyncState(site: site, collection: collection)
            s.newestEventAt = Self.date(row["newestEventAt"])
            s.oldestCoveredAt = Self.date(row["oldestCoveredAt"])
            s.backfillCursor = Self.date(row["backfillCursor"])
            s.backfillComplete = row["backfillComplete"]
            s.lastSuccessAt = Self.date(row["lastSuccessAt"])
            s.lastAttemptAt = Self.date(row["lastAttemptAt"])
            s.lastError = row["lastError"]
            return s
        }
    }

    public func save(_ state: SyncState) throws {
        try writer.write { db in try Self.save(state, db: db) }
    }

    private static func save(_ s: SyncState, db: Database) throws {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO syncState
                    (site, collection, newestEventAt, oldestCoveredAt, backfillCursor, backfillComplete,
                     lastSuccessAt, lastAttemptAt, lastError)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                s.site.rawValue, s.collection.rawValue, s.newestEventAt?.timeIntervalSince1970,
                s.oldestCoveredAt?.timeIntervalSince1970, s.backfillCursor?.timeIntervalSince1970, s.backfillComplete,
                s.lastSuccessAt?.timeIntervalSince1970, s.lastAttemptAt?.timeIntervalSince1970, s.lastError,
            ]
        )
    }

    // MARK: Queries

    /// Glucose samples with `measuredAt` in `[start, end)`, oldest first.
    public func glucoseSamples(site: SiteID, from start: Date, to end: Date) throws -> [GlucoseSample] {
        try writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM glucoseSample
                    WHERE site = ? AND measuredAt >= ? AND measuredAt < ?
                    ORDER BY measuredAt, sourceID
                    """,
                arguments: [site.rawValue, start.timeIntervalSince1970, end.timeIntervalSince1970]
            ).map(Self.sample)
        }
    }

    public func latestGlucoseSample(site: SiteID) throws -> GlucoseSample? {
        try writer.read { db in
            try Row.fetchOne(
                db,
                sql: "SELECT * FROM glucoseSample WHERE site = ? ORDER BY measuredAt DESC, sourceID DESC LIMIT 1",
                arguments: [site.rawValue]
            ).map(Self.sample)
        }
    }

    public func latestDeviceSnapshot(site: SiteID) throws -> DeviceSnapshot? {
        try writer.read { db in
            try Row.fetchOne(
                db,
                sql: "SELECT * FROM deviceSnapshot WHERE site = ? ORDER BY createdAt DESC, sourceID DESC LIMIT 1",
                arguments: [site.rawValue]
            ).map(Self.snapshot)
        }
    }

    /// The newest device status with a pump section, which can be older than the newest device status.
    public func latestPumpSnapshot(site: SiteID) throws -> DeviceSnapshot? {
        try writer.read { db in
            try Row.fetchOne(
                db,
                sql: "SELECT * FROM deviceSnapshot WHERE site = ? AND hasPump = 1 ORDER BY createdAt DESC, sourceID DESC LIMIT 1",
                arguments: [site.rawValue]
            ).map(Self.snapshot)
        }
    }

    /// The newest reservoir number uploaded at or after `start`, by upload time. Loop leaves the number out
    /// of many uploads, so it can be older than the newest device status (ADR 0018).
    public func latestReservoir(site: SiteID, from start: Date) throws -> ReservoirReading? {
        try writer.read { db in
            try Row.fetchOne(
                db,
                sql: """
                    SELECT createdAt, reservoir FROM deviceSnapshot
                    WHERE site = ? AND reservoir IS NOT NULL AND createdAt >= ?
                    ORDER BY createdAt DESC, sourceID DESC LIMIT 1
                    """,
                arguments: [site.rawValue, start.timeIntervalSince1970]
            ).map { ReservoirReading(at: Date(timeIntervalSince1970: $0["createdAt"]), units: $0["reservoir"]) }
        }
    }

    /// Upload times of device statuses with a Loop section in `[start, end)`, oldest first, and
    /// whether the pump said it was suspended. Evidence that Loop was working, not of delivery.
    public func loopActivity(site: SiteID, from start: Date, to end: Date) throws -> [LoopActivity] {
        try writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT createdAt, suspended FROM deviceSnapshot
                    WHERE site = ? AND hasLoop = 1 AND createdAt >= ? AND createdAt < ?
                    ORDER BY createdAt
                    """,
                arguments: [site.rawValue, start.timeIntervalSince1970, end.timeIntervalSince1970]
            ).map { row in
                let suspended: Bool? = row["suspended"]
                return LoopActivity(at: Date(timeIntervalSince1970: row["createdAt"]), isSuspended: suspended ?? false)
            }
        }
    }

    /// Insulin on board as reported by Loop in uploads of `[start, end)`, by upload time. Uploads without a value are left out.
    public func reportedIOB(site: SiteID, from start: Date, to end: Date) throws -> [ReportedIOB] {
        try writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT createdAt, iobAt, loopAt, iob FROM deviceSnapshot
                    WHERE site = ? AND iob IS NOT NULL AND createdAt >= ? AND createdAt < ?
                    ORDER BY createdAt, sourceID
                    """,
                arguments: [site.rawValue, start.timeIntervalSince1970, end.timeIntervalSince1970]
            ).map { row in
                let createdAt: Double = row["createdAt"]
                let iobAt: Double? = row["iobAt"]
                let loopAt: Double? = row["loopAt"]
                return ReportedIOB(at: Date(timeIntervalSince1970: iobAt ?? loopAt ?? createdAt),
                                   uploadedAt: Date(timeIntervalSince1970: createdAt), units: row["iob"])
            }
        }
    }

    public func prediction(site: SiteID, snapshotID: String) throws -> StoredPrediction? {
        try writer.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM prediction WHERE site = ? AND snapshotID = ?",
                arguments: [site.rawValue, snapshotID]
            ) else { return nil }
            let json: String = row["valuesJSON"]
            let values = (try? JSONDecoder().decode([Double].self, from: Data(json.utf8))) ?? []
            return StoredPrediction(
                snapshotID: snapshotID,
                startAt: Date(timeIntervalSince1970: row["startAt"]),
                interval: row["intervalSeconds"],
                valuesMgdL: values
            )
        }
    }

    /// Loop's forecasts uploaded in `[start, end)`, oldest first. Only the first `maxValues` values are read
    /// (30 values are 145 minutes), because 90 days hold about 26,000 forecasts.
    public func forecasts(site: SiteID, from start: Date, to end: Date, maxValues: Int = 30) throws -> [LoopForecast] {
        try writer.read { db in
            var result: [LoopForecast] = []
            let rows = try Row.fetchCursor(
                db,
                sql: """
                    SELECT s.sourceID, s.createdAt, s.loopAt, p.startAt, p.intervalSeconds, p.valuesJSON
                    FROM deviceSnapshot s JOIN prediction p ON p.site = s.site AND p.snapshotID = s.sourceID
                    WHERE s.site = ? AND s.createdAt >= ? AND s.createdAt < ?
                    ORDER BY s.createdAt, s.sourceID
                    """,
                arguments: [site.rawValue, start.timeIntervalSince1970, end.timeIntervalSince1970]
            )
            while let row = try rows.next() {
                let values = Self.leadingValues(row["valuesJSON"], maxValues)
                guard !values.isEmpty else { continue }
                let createdAt: Double = row["createdAt"]
                let loopAt: Double? = row["loopAt"]
                result.append(LoopForecast(
                    id: row["sourceID"],
                    issuedAt: Date(timeIntervalSince1970: loopAt ?? createdAt),
                    startAt: Date(timeIntervalSince1970: row["startAt"]),
                    interval: row["intervalSeconds"],
                    valuesMgdL: values
                ))
            }
            return result
        }
    }

    /// Device statuses uploaded in `[start, end)` for cycle replay (ADR 0017), oldest first, at most `limit`.
    /// Uploads without a Loop section, without a cycle time and without a forecast are all kept. Forecast values
    /// are not read: `prediction(site:snapshotID:)` reads them for the one upload that is selected.
    /// The interval is by upload time; callers widen it with `ReplayBuilder.uploadInterval(for:)`.
    public func replayTelemetry(site: SiteID, uploadedFrom start: Date, to end: Date, limit: Int = 20_000) throws -> ReplayTelemetryPage {
        try writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT s.*, p.snapshotID IS NOT NULL AS hasPrediction, r.schemaVersion AS parserVersion
                    FROM deviceSnapshot s
                    LEFT JOIN prediction p ON p.site = s.site AND p.snapshotID = s.sourceID
                    LEFT JOIN rawRecord r ON r.site = s.site AND r.collection = ? AND r.sourceID = s.sourceID
                    WHERE s.site = ? AND s.createdAt >= ? AND s.createdAt < ?
                    ORDER BY s.createdAt, s.sourceID
                    LIMIT ?
                    """,
                arguments: [NightscoutCollection.devicestatus.rawValue, site.rawValue,
                            start.timeIntervalSince1970, end.timeIntervalSince1970, max(limit, 0) + 1]
            )
            let telemetry = rows.prefix(max(limit, 0)).map { row -> ReplayTelemetry in
                let hasPrediction: Bool = row["hasPrediction"]
                let parserVersion: Int? = row["parserVersion"]
                let forecast: ReplayForecastStatus = hasPrediction
                    ? .stored(spacingChecked: (parserVersion ?? 0) >= Schema.firstParserKeepingForecastSpacing)
                    : .notStored
                return ReplayTelemetry(Self.snapshot(row), forecast: forecast)
            }
            return ReplayTelemetryPage(telemetry: Array(telemetry), isTruncated: rows.count > max(limit, 0))
        }
    }

    /// The first numbers of a JSON array of numbers, as written by this class. Empty when one cannot be read.
    static func leadingValues(_ json: String, _ count: Int) -> [Double] {
        let parts = json.drop { $0 == "[" }.split(separator: ",", maxSplits: count).prefix(count)
        let values = parts.compactMap { Double($0.prefix { $0 != "]" }.trimmingCharacters(in: .whitespaces)) }
        return values.count == parts.count ? values : []
    }

    /// Raw records of a collection with an event time in `[start, end)`, oldest first, without
    /// deleted ones. Treatments and profiles are kept only raw; callers decode them.
    public func records(site: SiteID, collection: NightscoutCollection, from start: Date, to end: Date) throws -> [NightscoutRecord] {
        try writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT payload FROM rawRecord
                    WHERE site = ? AND collection = ? AND isDeleted = 0 AND eventAt >= ? AND eventAt < ?
                    ORDER BY eventAt, sourceID
                    """,
                arguments: [site.rawValue, collection.rawValue, start.timeIntervalSince1970, end.timeIntervalSince1970]
            ).compactMap { Self.record($0, collection) }
        }
    }

    /// One raw record, for a field that has no column. Nil when it is not cached or deleted.
    public func record(site: SiteID, collection: NightscoutCollection, sourceID: String) throws -> NightscoutRecord? {
        try writer.read { db in
            try Row.fetchOne(
                db,
                sql: "SELECT payload FROM rawRecord WHERE site = ? AND collection = ? AND sourceID = ? AND isDeleted = 0",
                arguments: [site.rawValue, collection.rawValue, sourceID]
            ).flatMap { Self.record($0, collection) }
        }
    }

    /// The newest raw records of a collection by event time, newest first, without deleted ones.
    public func latestRecords(site: SiteID, collection: NightscoutCollection, limit: Int) throws -> [NightscoutRecord] {
        try writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT payload FROM rawRecord
                    WHERE site = ? AND collection = ? AND isDeleted = 0 AND eventAt IS NOT NULL
                    ORDER BY eventAt DESC, sourceID DESC LIMIT ?
                    """,
                arguments: [site.rawValue, collection.rawValue, limit]
            ).compactMap { Self.record($0, collection) }
        }
    }

    /// Number of raw records kept for a collection (including deleted and unusable ones).
    public func rawRecordCount(site: SiteID, collection: NightscoutCollection) throws -> Int {
        try writer.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM rawRecord WHERE site = ? AND collection = ?",
                arguments: [site.rawValue, collection.rawValue]
            ) ?? 0
        }
    }

    // MARK: Delete

    /// Deletes every row of `site` in one transaction ("Disconnect and delete local data").
    public func deleteAll(site: SiteID) throws {
        try writer.write { db in
            for table in Schema.dataTables {
                try db.execute(sql: "DELETE FROM \(table) WHERE site = ?", arguments: [site.rawValue])
            }
        }
    }

    /// Empties every table and vacuums the file, so deleted pages do not linger.
    public func deleteEverything() throws {
        try writer.write { db in
            for table in Schema.dataTables {
                try db.execute(sql: "DELETE FROM \(table)")
            }
        }
        try writer.vacuum()
    }

    // MARK: Row mapping

    private static func date(_ value: Double?) -> Date? {
        value.map(Date.init(timeIntervalSince1970:))
    }

    private static func record(_ row: Row, _ collection: NightscoutCollection) -> NightscoutRecord? {
        let payload: Data = row["payload"]
        guard let json = try? JSONValue.parse(payload) else { return nil }
        return NightscoutRecord(collection: collection, json: json)
    }

    private static func sample(_ row: Row) -> GlucoseSample {
        GlucoseSample(
            id: row["sourceID"],
            measuredAt: Date(timeIntervalSince1970: row["measuredAt"]),
            glucose: GlucoseValue(mgdL: row["mgdL"]),
            trend: GlucoseTrend(rawValue: row["trend"]) ?? .unknown,
            source: row["source"]
        )
    }

    private static func snapshot(_ row: Row) -> DeviceSnapshot {
        var s = DeviceSnapshot(
            sourceID: row["sourceID"],
            createdAt: Date(timeIntervalSince1970: row["createdAt"]),
            hasLoop: row["hasLoop"],
            hasPump: row["hasPump"]
        )
        s.device = row["device"]
        s.loopAt = date(row["loopAt"])
        s.loopName = row["loopName"]
        s.loopVersion = row["loopVersion"]
        s.iob = row["iob"]
        s.iobAt = date(row["iobAt"])
        s.cob = row["cob"]
        s.cobAt = date(row["cobAt"])
        s.eventualGlucose = (row["eventualMgdL"] as Double?).map { GlucoseValue(mgdL: $0) }
        s.enactedRate = row["enactedRate"]
        s.enactedDuration = row["enactedDuration"]
        s.enactedAt = date(row["enactedAt"])
        s.enactedReceived = row["enactedReceived"]
        s.enactedBolusVolume = row["enactedBolusVolume"]
        s.failureReason = row["failureReason"]
        s.pumpClock = date(row["pumpClock"])
        s.reservoir = row["reservoir"]
        s.batteryPercent = row["batteryPercent"]
        s.batteryVoltage = row["batteryVoltage"]
        s.suspended = row["suspended"]
        s.bolusing = row["bolusing"]
        s.pumpManufacturer = row["pumpManufacturer"]
        s.pumpModel = row["pumpModel"]
        return s
    }
}
