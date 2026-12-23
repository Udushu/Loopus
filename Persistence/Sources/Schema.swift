import CryptoKit
import Foundation
import GRDB

/// Identifies one Nightscout site, so data from different sites never mixes (spec §4).
/// A hash of the normalised origin and base path: the URL itself is not stored in the database.
public struct SiteID: RawRepresentable, Hashable, Sendable, Codable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public init(baseURL: URL) {
        let comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        var path = comps?.path ?? ""
        while path.hasSuffix("/") { path.removeLast() }
        let port = comps?.port.map { ":\($0)" } ?? ""
        let normalised = "\(comps?.scheme?.lowercased() ?? "")://\(comps?.host?.lowercased() ?? "")\(port)\(path)"
        rawValue = "site-" + Hashing.hex(Data(normalised.utf8)).prefix(32)
    }
}

enum Hashing {
    static func hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Schema migrations (ADR 0005). Times are UTC epoch seconds, glucose is mg/dL, missing is NULL.
enum Schema {
    /// Version written into `rawRecord.schemaVersion` by this build's parser.
    /// 2: a forecast with an element that is not a number is rejected whole (ADR 0017). Version 1 dropped
    /// that element, so the values after it were stored 5 minutes too early.
    static let parserVersion = 2
    /// The first parser version whose stored forecasts have no dropped elements.
    static let firstParserKeepingForecastSpacing = 2

    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE rawRecord (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    site TEXT NOT NULL,
                    collection TEXT NOT NULL,
                    sourceID TEXT NOT NULL,
                    idIsFingerprint INTEGER NOT NULL DEFAULT 0,
                    serverModified REAL,
                    eventAt REAL,
                    ingestedAt REAL NOT NULL,
                    payload BLOB NOT NULL,
                    schemaVersion INTEGER NOT NULL,
                    parseWarning TEXT,
                    isDeleted INTEGER NOT NULL DEFAULT 0,
                    UNIQUE (site, collection, sourceID)
                );
                CREATE INDEX rawRecord_site_collection_eventAt ON rawRecord (site, collection, eventAt);

                CREATE TABLE glucoseSample (
                    site TEXT NOT NULL,
                    sourceID TEXT NOT NULL,
                    measuredAt REAL NOT NULL,
                    mgdL REAL NOT NULL,
                    trend TEXT NOT NULL,
                    source TEXT NOT NULL,
                    PRIMARY KEY (site, sourceID)
                );
                CREATE INDEX glucoseSample_site_measuredAt ON glucoseSample (site, measuredAt);

                CREATE TABLE deviceSnapshot (
                    site TEXT NOT NULL,
                    sourceID TEXT NOT NULL,
                    createdAt REAL NOT NULL,
                    device TEXT,
                    hasLoop INTEGER NOT NULL,
                    loopAt REAL,
                    loopName TEXT,
                    loopVersion TEXT,
                    iob REAL,
                    iobAt REAL,
                    cob REAL,
                    cobAt REAL,
                    eventualMgdL REAL,
                    enactedRate REAL,
                    enactedDuration REAL,
                    enactedAt REAL,
                    enactedReceived INTEGER,
                    enactedBolusVolume REAL,
                    failureReason TEXT,
                    hasPump INTEGER NOT NULL,
                    pumpClock REAL,
                    reservoir REAL,
                    batteryPercent REAL,
                    batteryVoltage REAL,
                    suspended INTEGER,
                    bolusing INTEGER,
                    pumpManufacturer TEXT,
                    pumpModel TEXT,
                    PRIMARY KEY (site, sourceID)
                );
                CREATE INDEX deviceSnapshot_site_createdAt ON deviceSnapshot (site, createdAt);

                CREATE TABLE prediction (
                    site TEXT NOT NULL,
                    snapshotID TEXT NOT NULL,
                    startAt REAL NOT NULL,
                    intervalSeconds REAL NOT NULL,
                    valuesJSON TEXT NOT NULL,
                    PRIMARY KEY (site, snapshotID)
                );

                CREATE TABLE syncState (
                    site TEXT NOT NULL,
                    collection TEXT NOT NULL,
                    newestEventAt REAL,
                    oldestCoveredAt REAL,
                    backfillCursor REAL,
                    backfillComplete INTEGER NOT NULL DEFAULT 0,
                    lastSuccessAt REAL,
                    lastAttemptAt REAL,
                    lastError TEXT,
                    PRIMARY KEY (site, collection)
                );
                """)
        }
        return m
    }

    static let dataTables = ["rawRecord", "glucoseSample", "deviceSnapshot", "prediction", "syncState"]
}
