import Domain
import Foundation
import NightscoutClient

/// Tuning of one sync pass (spec §4 "Sync and schema discovery"; docs/nightscout-api-mapping.md §3).
public struct SyncConfiguration: Sendable, Equatable {
    public var collections: [NightscoutCollection] = [.entries, .devicestatus, .treatments, .profile]
    /// Records per SEARCH page. v3's default maximum is 1000.
    public var pageLimit = 1000
    /// The first sync fetches this much recent data before any backfill.
    public var initialWindow: TimeInterval = 24 * 3600
    /// Backfill moves backwards in windows of this length.
    public var backfillWindow: TimeInterval = 3 * 24 * 3600
    /// How far back the cache reaches (owner decision: 90 days). Never assumed to exist on the server.
    public var retention: TimeInterval = 90 * 24 * 3600
    /// Bounds the work of one pass; later passes continue from the saved cursor.
    public var maxBackfillWindowsPerPass = 4
    /// Safety bound on pages per window, so a misbehaving server cannot loop forever.
    public var maxPagesPerWindow = 200
    /// The recent window stays open this far into the future, for uploader clock skew.
    public var futureTolerance: TimeInterval = 3600

    /// Re-fetch overlap behind the newest record: 24 h for entries, 48 h for the rest (spec §4).
    public func overlap(for collection: NightscoutCollection) -> TimeInterval {
        collection == .entries ? 24 * 3600 : 48 * 3600
    }

    public static let `default` = SyncConfiguration()

    public init() {}
}

/// What one pass did.
public struct SyncReport: Sendable, Equatable {
    public var pagesFetched = 0
    public var recordsStored = 0
    public var backfillComplete: [NightscoutCollection: Bool] = [:]

    public init() {}

    public var isBackfillComplete: Bool { !backfillComplete.isEmpty && backfillComplete.values.allSatisfy { $0 } }
}

public enum SyncError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A window needed more pages than `maxPagesPerWindow`.
    case tooManyPages

    public var description: String {
        switch self {
        case .tooManyPages: "Nightscout returned more pages than expected; sync stopped and will retry."
        }
    }
}

/// Fetches Nightscout data into the cache. One `sync()` call is one pass over every collection:
///
/// 1. **Recent window**: from the newest cached record minus an overlap (24 h for entries, 48 h otherwise),
///    or the last 24 h on the first run, up to now. This picks up late arrivals and edits.
/// 2. **Backfill**: windows moving backwards from where the first recent window began, until the
///    retention limit. A window's cursor is saved in the same transaction as its last page, so a restart
///    re-fetches at most one window (idempotently) and never skips one.
///
/// 3. **Older profile**: once per engine, after the profile backfill, the newest profile from before the
///    retention limit. Loop uploads a profile only when it changes, so the one in effect can be older.
///
/// `quickSync()` is a small extra fetch so Live is current before the full pass ends (ADR 0013).
///
/// Pages are sorted ascending by event time. The next page starts at the newest time of the previous one
/// (inclusive), so equal timestamps across a page boundary are re-fetched rather than lost; when a whole
/// page shares one time, `skip` moves past it. Deletions are never inferred from a short page.
public actor SyncEngine {
    public let site: SiteID
    private let source: any NightscoutReading
    private let database: LoopusDatabase
    private let clock: any WallClock
    private let config: SyncConfiguration
    private var didFetchOlderProfile = false

    public init(
        site: SiteID,
        source: any NightscoutReading,
        database: LoopusDatabase,
        clock: any WallClock = SystemWallClock(),
        configuration: SyncConfiguration = .default
    ) {
        self.site = site
        self.source = source
        self.database = database
        self.clock = clock
        self.config = configuration
    }

    /// Called after new records of a collection are in the cache, so the app can show them at once.
    public typealias StoredHandler = @Sendable (NightscoutCollection) async -> Void

    /// Fetches only what Live needs first: glucose since the newest cached reading (at most the last
    /// 24 h) and the newest device status. At most one request each.
    ///
    /// It never reads or writes a `SyncState`: these fetches can leave gaps (device statuses between two
    /// quick syncs, late arrivals), and the next full pass must still start from its own checkpoint to fill them.
    public func quickSync(onStored: StoredHandler? = nil) async throws {
        let now = clock.now
        let to = now.addingTimeInterval(config.futureTolerance)
        if config.collections.contains(.entries) {
            let floor = now.addingTimeInterval(-config.initialWindow)
            let newest = try database.latestGlucoseSample(site: site)?.measuredAt
            // A reading dated in the future (clock skew) must not hide the ones before it.
            let from = max(floor, min(newest ?? floor, now))
            try await fetchNewest(.entries, from: from, to: to, limit: config.pageLimit)
            await onStored?(.entries)
        }
        if config.collections.contains(.devicestatus) {
            try Task.checkCancellation()
            try await fetchNewest(.devicestatus, from: now.addingTimeInterval(-config.initialWindow), to: to, limit: 1)
            await onStored?(.devicestatus)
        }
    }

    /// The newest records in `[from, to)`, one page, stored without a checkpoint.
    private func fetchNewest(_ c: NightscoutCollection, from: Date, to: Date, limit: Int) async throws {
        let query = SearchQuery(limit: limit, sort: .descending(c.dateField),
                                filters: [.date(c.dateField, .gte, from), .date(c.dateField, .lt, to)])
        let page = try await source.search(c, query)
        try database.ingest(site: site, collection: c, records: page, receivedAt: clock.now)
    }

    /// True when a full pass may still get data after this quick-sync error, e.g. when the token may not
    /// read device statuses. Not when the server is unreachable, busy or refused the token.
    private static func allowsFullPass(after error: NightscoutError) -> Bool {
        switch error {
        case .forbidden, .notFound, .unexpectedStatus, .malformedResponse: true
        default: false
        }
    }

    /// Runs one pass, after a `quickSync()` when `quickFirst` is set. `onStored` is called for each
    /// collection once its recent window is stored, before its backfill. On failure, the error is recorded in each collection's `SyncState.lastError`
    /// (a redacted, user-facing text), cached data is kept, and the error is rethrown.
    @discardableResult
    public func sync(quickFirst: Bool = false, onStored: StoredHandler? = nil) async throws -> SyncReport {
        if quickFirst {
            do {
                try await quickSync(onStored: onStored)
            } catch let error as NightscoutError where Self.allowsFullPass(after: error) {
                // The full pass reports the error if it is still there.
            }
        }
        var report = SyncReport()
        for collection in config.collections {
            try Task.checkCancellation()
            var state = try database.syncState(site: site, collection: collection)
                ?? SyncState(site: site, collection: collection)
            state.lastAttemptAt = clock.now
            do {
                try await syncRecent(collection, state: &state, report: &report)
                await onStored?(collection)
                try await backfill(collection, state: &state, report: &report)
                if collection == .profile, state.backfillComplete, !didFetchOlderProfile {
                    try await fetchOlderProfile(report: &report)
                }
                state.lastSuccessAt = clock.now
                state.lastError = nil
                try database.save(state)
            } catch {
                state.lastError = Self.describe(error)
                try? database.save(state)
                throw error
            }
            report.backfillComplete[collection] = state.backfillComplete
        }
        return report
    }

    private func syncRecent(_ c: NightscoutCollection, state: inout SyncState, report: inout SyncReport) async throws {
        let now = clock.now
        let floor = now.addingTimeInterval(-config.retention)
        let from = state.newestEventAt.map { max(floor, $0.addingTimeInterval(-config.overlap(for: c))) }
            ?? now.addingTimeInterval(-config.initialWindow)
        let to = now.addingTimeInterval(config.futureTolerance)
        try await fetchWindow(c, from: from, to: to, state: &state, report: &report) { s in
            if s.backfillCursor == nil { s.backfillCursor = from }
            s.oldestCoveredAt = min(s.oldestCoveredAt ?? from, from)
        }
    }

    private func backfill(_ c: NightscoutCollection, state: inout SyncState, report: inout SyncReport) async throws {
        guard !state.backfillComplete, var cursor = state.backfillCursor else { return }
        let floor = clock.now.addingTimeInterval(-config.retention)
        if cursor <= floor {
            state.backfillComplete = true
            return
        }
        var windows = 0
        while cursor > floor, windows < config.maxBackfillWindowsPerPass {
            let start = max(floor, cursor.addingTimeInterval(-config.backfillWindow))
            try await fetchWindow(c, from: start, to: cursor, state: &state, report: &report) { s in
                s.backfillCursor = start
                s.oldestCoveredAt = min(s.oldestCoveredAt ?? start, start)
                if start <= floor { s.backfillComplete = true }
            }
            cursor = start
            windows += 1
        }
    }

    /// Stores the newest profile from before the retention limit, if the server has one.
    private func fetchOlderProfile(report: inout SyncReport) async throws {
        let floor = clock.now.addingTimeInterval(-config.retention)
        let field = NightscoutCollection.profile.dateField
        let page = try await source.search(.profile, SearchQuery(limit: 1, sort: .descending(field), filters: [.date(field, .lt, floor)]))
        report.pagesFetched += 1
        report.recordsStored += try database.ingest(site: site, collection: .profile, records: page, receivedAt: clock.now).stored
        didFetchOlderProfile = true
    }

    /// Pages through `[from, to)`. `finish` updates the checkpoint saved with the window's last page.
    private func fetchWindow(
        _ c: NightscoutCollection,
        from: Date,
        to: Date,
        state: inout SyncState,
        report: inout SyncReport,
        finish: (inout SyncState) -> Void
    ) async throws {
        guard to > from else {
            finish(&state)
            try database.save(state)
            return
        }
        var cursor = from
        var skip = 0
        for _ in 0..<config.maxPagesPerWindow {
            try Task.checkCancellation()
            let query = SearchQuery.window(c, from: cursor, to: to, limit: config.pageLimit, skip: skip)
            let page = try await source.search(c, query)
            report.pagesFetched += 1

            let isLast = page.count < config.pageLimit
            let newest = page.compactMap(\.eventAt).filter { $0 < to }.max()
            var next = state
            if let newest { next.newestEventAt = max(next.newestEventAt ?? newest, newest) }
            if isLast { finish(&next) }
            let summary = try database.ingest(site: site, collection: c, records: page, receivedAt: clock.now, checkpoint: next)
            report.recordsStored += summary.stored
            state = next
            if isLast { return }

            if let newest, newest > cursor {
                cursor = newest
                skip = 0
            } else {
                skip += page.count
            }
        }
        throw SyncError.tooManyPages
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case let e as NightscoutError: e.description
        case let e as SyncError: e.description
        case is CancellationError: NightscoutError.cancelled.description
        default: "Could not save the downloaded data."
        }
    }
}
