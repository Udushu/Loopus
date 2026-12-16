import Domain
import Foundation
import NightscoutClient
import Testing
@testable import Persistence

// MARK: - Fake server

/// An in-memory v3 SEARCH server with synthetic records. It applies `$gte`/`$lt` date filters on the
/// collection's date field, ascending sort, `skip` and `limit`, like docs/nightscout-api-mapping.md §3.
/// With `shuffleTies`, records with equal times come back in a different order on every call.
private actor FakeNightscout: NightscoutReading {
    private var store: [NightscoutCollection: [String: JSONValue]] = [:]
    private(set) var queries: [(NightscoutCollection, SearchQuery)] = []
    var failAfterCalls: Int?
    private var failing: [NightscoutCollection: NightscoutError] = [:]
    var shuffleTies = false

    func put(_ collection: NightscoutCollection, _ json: JSONValue) {
        guard let id = json["identifier"]?.stringValue else { return }
        store[collection, default: [:]][id] = json
    }

    func remove(_ collection: NightscoutCollection, id: String) {
        store[collection]?[id] = nil
    }

    func setFailAfter(_ n: Int?) { failAfterCalls = n }
    func setError(_ error: NightscoutError?, for collection: NightscoutCollection) { failing[collection] = error }
    func setShuffleTies(_ on: Bool) { shuffleTies = on }

    func search(_ collection: NightscoutCollection, _ query: SearchQuery) async throws -> [NightscoutRecord] {
        queries.append((collection, query))
        if let limit = failAfterCalls, queries.count > limit {
            throw NightscoutError.server(status: 503, retryAfter: nil)
        }
        if let error = failing[collection] { throw error }
        func bound(_ op: SearchQuery.Operator) -> Date? {
            query.filters.first { $0.field == collection.dateField && $0.op == op }
                .flatMap { Double($0.value) }
                .map { Date(timeIntervalSince1970: $0 / 1000) }
        }
        let gte = bound(.gte) ?? .distantPast
        let lt = bound(.lt) ?? .distantFuture
        let salt = queries.count
        var records = (store[collection] ?? [:]).values
            .map { NightscoutRecord(collection: collection, json: $0) }
            .filter { r in r.eventAt.map { $0 >= gte && $0 < lt } ?? false }
        records.sort { a, b in
            if a.eventAt != b.eventAt { return a.eventAt! < b.eventAt! }
            let ka = a.sourceID ?? "", kb = b.sourceID ?? ""
            return shuffleTies ? (ka.hashValue ^ salt) < (kb.hashValue ^ salt) : ka < kb
        }
        if case .descending? = query.sort { records.reverse() }
        let skip = query.skip ?? 0
        let limit = query.limit ?? 1000
        return Array(records.dropFirst(skip).prefix(limit))
    }

    var callCount: Int { queries.count }
}

private final class TestClock: WallClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ d: Date) { current = d }
    var now: Date { lock.lock(); defer { lock.unlock() }; return current }
    func advance(_ seconds: TimeInterval) { lock.lock(); current += seconds; lock.unlock() }
}

/// Collects the `onStored` calls.
private actor StoredLog {
    private(set) var collections: [NightscoutCollection] = []
    private(set) var newestGlucose: [Date?] = []
    func add(_ c: NightscoutCollection, newest: Date?) { collections.append(c); newestGlucose.append(newest) }
}

// MARK: - Synthetic data

private let site = SiteID(baseURL: URL(string: "https://example.test")!)
private let now = Date(timeIntervalSince1970: 1_768_435_200) // 2026-01-15T00:00:00Z
private let day: TimeInterval = 86_400

private func entryJSON(_ id: String, at date: Date, sgv: Double, modified: Date? = nil) -> JSONValue {
    var o: [String: JSONValue] = [
        "identifier": .string(id),
        "date": .number((date.timeIntervalSince1970 * 1000).rounded()),
        "type": .string("sgv"),
        "sgv": .number(sgv),
        "direction": .string("Flat"),
    ]
    if let modified { o["srvModified"] = .number((modified.timeIntervalSince1970 * 1000).rounded()) }
    return .object(o)
}

private func statusJSON(_ id: String, at date: Date) -> JSONValue {
    let f = ISO8601DateFormatter()
    return .object([
        "identifier": .string(id),
        "created_at": .string(f.string(from: date)),
        "loop": .object(["iob": .object(["iob": .number(-0.1)])]),
    ])
}

/// Entries every 15 minutes and device statuses every 30 minutes for `days` days up to `now`.
private func seed(_ server: FakeNightscout, days: Double) async {
    let count = Int(days * 96)
    for i in 0..<count {
        let t = now.addingTimeInterval(-Double(i) * 900)
        await server.put(.entries, entryJSON("e\(i)", at: t, sgv: 100 + Double(i % 50)))
        if i % 2 == 0 { await server.put(.devicestatus, statusJSON("d\(i)", at: t)) }
    }
}

private func config(pageLimit: Int = 40) -> SyncConfiguration {
    var c = SyncConfiguration()
    c.collections = [.entries, .devicestatus]
    c.pageLimit = pageLimit
    c.initialWindow = day
    c.backfillWindow = 2 * day
    c.retention = 10 * day
    c.maxBackfillWindowsPerPass = 2
    return c
}

/// Runs passes until backfill is complete for every collection.
@discardableResult
private func syncUntilComplete(_ engine: SyncEngine, maxPasses: Int = 30) async throws -> Int {
    for pass in 1...maxPasses {
        if try await engine.sync().isBackfillComplete { return pass }
    }
    Issue.record("backfill did not complete in \(maxPasses) passes")
    return maxPasses
}

private func allSamples(_ db: LoopusDatabase) throws -> [GlucoseSample] {
    try db.glucoseSamples(site: site, from: .distantPast, to: .distantFuture)
}

// MARK: - Tests (S01)

@Suite("Sync engine (S01)")
struct SyncEngineTests {
    @Test func firstPassFetchesTheLatestDayFirst() async throws {
        let server = FakeNightscout()
        await seed(server, days: 14)
        let db = try LoopusDatabase.inMemory()
        let engine = SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: config())
        try await engine.sync()

        let first = try #require(await server.queries.first)
        #expect(first.0 == .entries)
        #expect(first.1.filters.contains { $0.op == .gte && $0.value == "\(Int((now.timeIntervalSince1970 - day) * 1000))" })
        #expect(first.1.sort == .ascending("date"))
        // The newest reading is in the cache after the first pass.
        #expect(try db.latestGlucoseSample(site: site)?.measuredAt == now)
    }

    @Test func backfillStopsAtRetention() async throws {
        let server = FakeNightscout()
        await seed(server, days: 14)
        let db = try LoopusDatabase.inMemory()
        let engine = SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: config())
        let passes = try await syncUntilComplete(engine)
        #expect(passes > 1) // bounded work per pass

        let floor = now.addingTimeInterval(-10 * day)
        let samples = try allSamples(db)
        #expect(samples.count == 10 * 96 + 1) // every 15 min in [now - 10 d, now]
        #expect(samples.allSatisfy { $0.measuredAt >= floor })
        let state = try #require(try db.syncState(site: site, collection: .entries))
        #expect(state.backfillComplete)
        #expect(state.oldestCoveredAt == floor)
        #expect(state.newestEventAt == now)
        #expect(state.lastError == nil)

        // A complete cache only runs the recent window afterwards.
        let before = await server.callCount
        try await engine.sync()
        #expect(await server.callCount - before <= 6)
    }

    @Test func equalTimestampsAcrossPageBoundaries() async throws {
        // Ties that straddle a page boundary, returned in a different order on every call.
        let server = FakeNightscout()
        await server.setShuffleTies(true)
        let t = now.addingTimeInterval(-3600)
        for i in 0..<8 { await server.put(.entries, entryJSON("before-\(i)", at: t.addingTimeInterval(-Double(8 - i) * 60), sgv: 95)) }
        for i in 0..<7 { await server.put(.entries, entryJSON("tie-\(i)", at: t, sgv: 100 + Double(i))) }
        for i in 0..<25 { await server.put(.entries, entryJSON("after-\(i)", at: t.addingTimeInterval(Double(i + 1) * 60), sgv: 90)) }
        let db = try LoopusDatabase.inMemory()
        var c = config(pageLimit: 10)
        c.collections = [.entries]
        try await SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: c).sync()
        #expect(try allSamples(db).count == 40)
    }

    @Test func aWholePageOfEqualTimestampsMovesOnWithSkip() async throws {
        let server = FakeNightscout()
        let t = now.addingTimeInterval(-3600)
        for i in 0..<37 { await server.put(.entries, entryJSON("tie-\(i)", at: t, sgv: 100 + Double(i))) }
        for i in 0..<5 { await server.put(.entries, entryJSON("after-\(i)", at: t.addingTimeInterval(Double(i + 1) * 60), sgv: 90)) }
        let db = try LoopusDatabase.inMemory()
        var c = config(pageLimit: 10)
        c.collections = [.entries]
        try await SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: c).sync()
        #expect(try allSamples(db).count == 42)
    }

    @Test func lateArrivalsAndEditsArePickedUp() async throws {
        let server = FakeNightscout()
        await seed(server, days: 3)
        let db = try LoopusDatabase.inMemory()
        let clock = TestClock(now)
        let engine = SyncEngine(site: site, source: server, database: db, clock: clock, configuration: config())
        try await syncUntilComplete(engine)

        // A reading uploaded late, 2 h old, and an edit of a reading 3 h old.
        await server.put(.entries, entryJSON("late", at: now.addingTimeInterval(-7200 - 60), sgv: 77))
        await server.put(.entries, entryJSON("e12", at: now.addingTimeInterval(-12 * 900), sgv: 222, modified: now))
        clock.advance(300)
        try await engine.sync()

        let samples = try allSamples(db)
        #expect(samples.first { $0.id == "late" }?.glucose.mgdL == 77)
        #expect(samples.first { $0.id == "e12" }?.glucose.mgdL == 222)
    }

    @Test func replayAndDuplicateFetchesAreIdempotent() async throws {
        let server = FakeNightscout()
        await seed(server, days: 4)
        let db = try LoopusDatabase.inMemory()
        let engine = SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: config())
        try await syncUntilComplete(engine)
        let first = try allSamples(db)
        let firstStatus = try db.latestDeviceSnapshot(site: site)
        for _ in 0..<3 { try await engine.sync() } // the overlap re-fetches the same records
        #expect(try allSamples(db) == first)
        #expect(try db.latestDeviceSnapshot(site: site) == firstStatus)
        #expect(try db.rawRecordCount(site: site, collection: .entries) == first.count)
    }

    @Test func restartInTheMiddleOfBackfillResumes() async throws {
        let server = FakeNightscout()
        await seed(server, days: 12)

        // Clean reference run.
        let reference = try LoopusDatabase.inMemory()
        try await syncUntilComplete(SyncEngine(site: site, source: server, database: reference, clock: TestClock(now), configuration: config()))
        let expected = try allSamples(reference)

        // Interrupted run: the server fails after a few pages.
        let failing = FakeNightscout()
        await seed(failing, days: 12)
        await failing.setFailAfter(9)
        let db = try LoopusDatabase.inMemory()
        do {
            try await syncUntilComplete(SyncEngine(site: site, source: failing, database: db, clock: TestClock(now), configuration: config()))
            Issue.record("expected the sync to fail")
        } catch let error as NightscoutError {
            #expect(error == .server(status: 503, retryAfter: nil))
        }
        let partial = try allSamples(db).count
        #expect(partial > 0 && partial < expected.count) // cached data kept
        let state = try #require(try db.syncState(site: site, collection: .entries))
        #expect(state.lastError?.contains("server error") == true)

        // A new engine (as after an app restart) continues from the saved cursor.
        await failing.setFailAfter(nil)
        try await syncUntilComplete(SyncEngine(site: site, source: failing, database: db, clock: TestClock(now), configuration: config()))
        #expect(try allSamples(db) == expected)
        #expect(try db.syncState(site: site, collection: .entries)?.lastError == nil)
    }

    @Test func shortRetentionOnTheServerIsNotAnError() async throws {
        let server = FakeNightscout()
        await seed(server, days: 3)
        let db = try LoopusDatabase.inMemory()
        let engine = SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: config())
        try await syncUntilComplete(engine)
        #expect(try allSamples(db).count == 3 * 96)
        #expect(try db.syncState(site: site, collection: .entries)?.backfillComplete == true)
    }

    @Test func missingRecordsAreNotTreatedAsDeleted() async throws {
        let server = FakeNightscout()
        await seed(server, days: 2)
        let db = try LoopusDatabase.inMemory()
        let clock = TestClock(now)
        let engine = SyncEngine(site: site, source: server, database: db, clock: clock, configuration: config())
        try await syncUntilComplete(engine)
        await server.remove(.entries, id: "e3")
        clock.advance(60)
        try await engine.sync()
        #expect(try allSamples(db).contains { $0.id == "e3" })
    }

    @Test func overlapIs24HoursForEntriesAnd48ForDeviceStatus() async throws {
        let server = FakeNightscout()
        await seed(server, days: 3)
        let db = try LoopusDatabase.inMemory()
        let clock = TestClock(now)
        let engine = SyncEngine(site: site, source: server, database: db, clock: clock, configuration: config())
        try await syncUntilComplete(engine)
        let before = await server.callCount
        clock.advance(60)
        try await engine.sync()
        let recent = await Array(server.queries.dropFirst(before))
        func gte(_ c: NightscoutCollection) -> String? {
            recent.first { $0.0 == c }?.1.filters.first { $0.op == .gte }?.value
        }
        #expect(gte(.entries) == "\(Int((now.timeIntervalSince1970 - day) * 1000))")
        #expect(gte(.devicestatus) == "\(Int((now.timeIntervalSince1970 - 2 * day) * 1000))")
    }

    @Test func newestProfileFromBeforeRetentionIsFetchedOnce() async throws {
        let server = FakeNightscout()
        let f = ISO8601DateFormatter()
        for (id, daysAgo) in [("p-old", 40.0), ("p-inforce", 20), ("p-new", 3)] {
            await server.put(.profile, .object(["identifier": .string(id), "created_at": .string(f.string(from: now.addingTimeInterval(-daysAgo * day)))]))
        }
        let db = try LoopusDatabase.inMemory()
        var c = config()
        c.collections = [.profile]
        let engine = SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: c)
        try await syncUntilComplete(engine)
        let stored = try db.records(site: site, collection: .profile, from: .distantPast, to: .distantFuture)
        #expect(stored.map(\.sourceID) == ["p-inforce", "p-new"])
        try await engine.sync()
        let older = await server.queries.filter { $0.1.sort == .descending("created_at") }
        #expect(older.count == 1)
    }

    // MARK: Quick sync (ADR 0013)

    @Test func quickSyncFetchesNewGlucoseAndTheNewestDeviceStatusOnly() async throws {
        let server = FakeNightscout()
        await seed(server, days: 3)
        let db = try LoopusDatabase.inMemory()
        let clock = TestClock(now)
        let engine = SyncEngine(site: site, source: server, database: db, clock: clock, configuration: config())
        try await syncUntilComplete(engine)

        for i in 1...3 {
            let t = now.addingTimeInterval(Double(i) * 300)
            await server.put(.entries, entryJSON("new-\(i)", at: t, sgv: 120))
            await server.put(.devicestatus, statusJSON("dnew-\(i)", at: t))
        }
        clock.advance(900)
        let before = await server.callCount
        try await engine.quickSync()

        let queries = await Array(server.queries.dropFirst(before))
        #expect(queries.map(\.0) == [.entries, .devicestatus])
        #expect(queries[0].1.filters.first { $0.op == .gte }?.value == "\(Int(now.timeIntervalSince1970 * 1000))")
        #expect(queries[1].1.limit == 1)
        #expect(try db.latestGlucoseSample(site: site)?.id == "new-3")
        #expect(try allSamples(db).filter { $0.id.hasPrefix("new-") }.count == 3)
        #expect(try db.latestDeviceSnapshot(site: site)?.sourceID == "dnew-3")
    }

    @Test func quickSyncLeavesTheCheckpointsSoTheFullPassFillsTheGap() async throws {
        let server = FakeNightscout()
        await seed(server, days: 3)
        let db = try LoopusDatabase.inMemory()
        let clock = TestClock(now)
        let engine = SyncEngine(site: site, source: server, database: db, clock: clock, configuration: config())
        try await syncUntilComplete(engine)
        let entries = try db.syncState(site: site, collection: .entries)
        let statuses = try db.syncState(site: site, collection: .devicestatus)

        // Closed for 5 days: longer than any overlap. Data arrives every hour.
        for h in 1...120 {
            let t = now.addingTimeInterval(Double(h) * 3600)
            await server.put(.entries, entryJSON("gap-\(h)", at: t, sgv: 110))
            await server.put(.devicestatus, statusJSON("dgap-\(h)", at: t))
        }
        clock.advance(5 * day)
        try await engine.quickSync()
        #expect(try allSamples(db).filter { $0.id.hasPrefix("gap-") }.count == 25) // the last 24 h only
        #expect(try db.syncState(site: site, collection: .entries) == entries)
        #expect(try db.syncState(site: site, collection: .devicestatus) == statuses)

        try await engine.sync()
        #expect(try allSamples(db).filter { $0.id.hasPrefix("gap-") }.count == 120)
        let activity = try db.loopActivity(site: site, from: now.addingTimeInterval(1), to: .distantFuture)
        #expect(activity.count == 120)
    }

    @Test func quickSyncOnAnEmptyCacheLeavesTheFirstSyncComplete() async throws {
        let server = FakeNightscout()
        await seed(server, days: 3)
        let db = try LoopusDatabase.inMemory()
        let engine = SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: config())
        try await engine.quickSync()
        #expect(try db.latestGlucoseSample(site: site)?.measuredAt == now)
        #expect(try db.syncState(site: site, collection: .entries) == nil)
        try await syncUntilComplete(engine)
        #expect(try allSamples(db).count == 3 * 96)
    }

    @Test func storedHandlerSeesNewGlucoseBeforeTheOtherCollections() async throws {
        let server = FakeNightscout()
        await seed(server, days: 1)
        let db = try LoopusDatabase.inMemory()
        let engine = SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: config())
        let log = StoredLog()
        try await engine.sync(quickFirst: true) { c in
            await log.add(c, newest: try? db.latestGlucoseSample(site: site)?.measuredAt)
        }
        #expect(await log.collections == [.entries, .devicestatus, .entries, .devicestatus])
        #expect(await log.newestGlucose.first == .some(now))
    }

    @Test func fullPassRunsWhenDeviceStatusIsForbiddenButNotWhenTheServerIsDown() async throws {
        let server = FakeNightscout()
        await seed(server, days: 1)
        let db = try LoopusDatabase.inMemory()
        let engine = SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: config())

        await server.setError(.server(status: 503, retryAfter: 30), for: .entries)
        await #expect(throws: NightscoutError.server(status: 503, retryAfter: 30)) { try await engine.sync(quickFirst: true) }
        #expect(await server.callCount == 1) // no second attempt at a busy server

        await server.setError(nil, for: .entries)
        await server.setError(.forbidden, for: .devicestatus)
        await #expect(throws: NightscoutError.forbidden) { try await engine.sync(quickFirst: true) }
        #expect(try db.syncState(site: site, collection: .entries)?.lastSuccessAt == now)
        #expect(try db.syncState(site: site, collection: .devicestatus)?.lastError != nil)
    }

    @Test func runawayPagingStops() async throws {
        let server = FakeNightscout()
        await seed(server, days: 1)
        let db = try LoopusDatabase.inMemory()
        var c = config(pageLimit: 10)
        c.maxPagesPerWindow = 2
        let engine = SyncEngine(site: site, source: server, database: db, clock: TestClock(now), configuration: c)
        await #expect(throws: SyncError.tooManyPages) { try await engine.sync() }
        #expect(try db.syncState(site: site, collection: .entries)?.lastError != nil)
    }
}
