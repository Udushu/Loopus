import AnalyticsCore
import Domain
import Foundation
import NightscoutClient
import Observation
import Persistence

/// Result of "Test connection". Holds no credential.
struct ConnectionCheck: Equatable {
    var serverVersion: String?
    var readable: [NightscoutCollection: Bool]
    var newestEntryAt: Date?

    var canReadGlucose: Bool { readable[.entries] == true }
}

/// Live data from the owner's Nightscout site, read from the local cache (Persistence).
/// The site URL is kept in UserDefaults (not a secret); the token only in the Keychain.
@MainActor
@Observable
final class NightscoutStore: LiveDataSource {
    private(set) var siteURL: URL?
    private(set) var samples: [GlucoseSample] = []
    private(set) var forecast: [ForecastPoint] = []
    private(set) var deviceStatus: DeviceStatusSummary?
    private(set) var treatments: TreatmentLog = .empty
    private(set) var profile: TherapyProfile?
    private(set) var lastSuccessfulSync: Date?
    /// Changes when a pass ends, not when glucose arrives: reports also need that pass's treatments.
    private var reportRevision: Date?
    /// Redacted, user-facing text of the last failed refresh.
    private(set) var lastError: String?
    private(set) var isOffline = false
    private(set) var isSyncing = false
    /// The typed error of the last failed refresh, for the backoff (Retry-After). Nil after a success.
    @ObservationIgnored private(set) var lastFailure: NightscoutError?

    /// Pod or site changes of the last pod life, for the reservoir and the pod's age.
    @ObservationIgnored private var siteChanges: [LoggedEvent] = []
    @ObservationIgnored private var database: LoopusDatabase?
    @ObservationIgnored private var engine: SyncEngine?
    @ObservationIgnored private let usesSavedConnection: Bool

    /// How much recent glucose Live keeps in memory (the chart shows up to 24 h).
    private let memoryWindow: TimeInterval = 25 * 3600
    /// How far back treatments are decoded for Live (the chart, the 24 h list, a running override).
    private let treatmentWindow: TimeInterval = 49 * 3600

    var isConnected: Bool { siteURL != nil }
    var site: SiteID? { siteURL.map(SiteID.init(baseURL:)) }

    var connectionDescription: String {
        guard let siteURL else { return "Not connected to Nightscout." }
        let host = siteURL.host ?? "your site"
        if isOffline { return "Offline. Showing saved data from \(host)." }
        if lastError != nil { return "Last refresh failed. Showing saved data from \(host)." }
        return "From \(host)."
    }

    /// `loadSaved: false` keeps UI tests in demo mode whatever the simulator has stored.
    init(loadSaved: Bool = true) {
        usesSavedConnection = loadSaved
        loadSavedConnection()
    }

    /// Connects to the saved site, if there is one and it is not connected yet. Called again when the app
    /// becomes active: iOS can start the app before the first unlock, when the token cannot be read.
    func loadSavedConnection() {
        if usesSavedConnection, engine == nil, let text = UserDefaults.standard.string(forKey: SettingsKey.nightscoutSite),
           let url = URL(string: text), KeychainTokenStore.hasToken {
            configure(url)
        }
    }

    // MARK: Connection

    /// Normalises what the user typed: adds `https://` when no scheme is given, drops query and fragment,
    /// keeps a base path. Returns nil for anything that is not an HTTPS address with a host.
    static func normalizedSiteURL(_ text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if !t.contains("://") { t = "https://" + t }
        guard var comps = URLComponents(string: t),
              comps.scheme?.lowercased() == "https",
              let host = comps.host, !host.isEmpty,
              comps.user == nil, comps.password == nil else { return nil }
        comps.scheme = "https"
        comps.query = nil
        comps.fragment = nil
        while comps.path.hasSuffix("/") { comps.path.removeLast() }
        guard let url = comps.url, (try? ReadOnlyRequestPolicy(baseURL: url)) != nil else { return nil }
        return url
    }

    /// Checks the address and token without saving anything: public version, the token's permissions,
    /// and the newest glucose entry.
    static func check(url: URL, token: String) async throws -> ConnectionCheck {
        let api = try NightscoutAPI(baseURL: url, accessToken: FixedAccessToken(token), transport: URLSessionTransport())
        let version = try? await api.version()
        let status = try await api.status()
        var readable: [NightscoutCollection: Bool] = [:]
        for c in NightscoutCollection.allCases { readable[c] = status.canRead(c) }
        var newest: Date?
        if status.canRead(.entries) {
            let latest = try await api.search(.entries, SearchQuery(limit: 1, sort: .descending("date")))
            newest = latest.first?.eventAt
        }
        return ConnectionCheck(serverVersion: status.version ?? version?.version, readable: readable, newestEntryAt: newest)
    }

    /// Saves the token in the Keychain and the address in settings, then runs the first sync.
    func connect(url: URL, token: String) async throws {
        try KeychainTokenStore.save(token)
        UserDefaults.standard.set(url.absoluteString, forKey: SettingsKey.nightscoutSite)
        configure(url)
        await refresh()
    }

    /// Deletes this site's cached data, the token and the address. Demo mode takes over.
    func disconnect() {
        if let site { try? database?.deleteAll(site: site) }
        KeychainTokenStore.delete()
        UserDefaults.standard.removeObject(forKey: SettingsKey.nightscoutSite)
        engine = nil
        siteURL = nil
        samples = []
        forecast = []
        deviceStatus = nil
        treatments = .empty
        siteChanges = []
        profile = nil
        lastSuccessfulSync = nil
        reportRevision = nil
        lastError = nil
        lastFailure = nil
        isOffline = false
    }

    private func configure(_ url: URL) {
        siteURL = url
        do {
            let db = try database ?? LoopusDatabase.openDefault()
            database = db
            let api = try NightscoutAPI(baseURL: url, accessToken: KeychainTokenStore(), transport: URLSessionTransport())
            engine = SyncEngine(site: SiteID(baseURL: url), source: api, database: db)
            reload()
        } catch {
            lastError = Self.describe(error)
        }
    }

    // MARK: Refresh

    /// The refresh when the app opens. A background refresh, or a pass that is still being cancelled, may
    /// hold the sync; wait for it instead of skipping to the next poll.
    func refreshOnOpen() async {
        while isSyncing {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
        }
        await refresh(quickFirst: true)
    }

    /// One sync pass. Live shows each collection as it arrives, then everything is reloaded from the
    /// cache. Cached data stays on failure. `quickFirst` gets the newest glucose and device status first.
    func refresh(quickFirst: Bool = false) async {
        guard let engine, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            try await engine.sync(quickFirst: quickFirst) { [weak self] in await self?.reload($0) }
            lastError = nil
            lastFailure = nil
            isOffline = false
        } catch where Self.isCancellation(error) {
            // Leaving the foreground cancels the poll; that is not a failure to report.
        } catch {
            lastError = Self.describe(error)
            lastFailure = error as? NightscoutError
            if case .transport? = error as? NightscoutError { isOffline = true } else { isOffline = false }
        }
        reload()
    }

    /// A quick sync in the time iOS gives a background refresh (ADR 0013). A failure is not shown: the
    /// app syncs again when it opens. Never an alarm.
    func refreshInBackground() async {
        guard let engine, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        try? await engine.quickSync { [weak self] in await self?.reload($0) }
    }

    /// Everything, at the end of a pass.
    private func reload() {
        guard let database, let site else { return }
        lastSuccessfulSync = (try? database.syncState(site: site, collection: .entries))?.lastSuccessAt
        reportRevision = lastSuccessfulSync
        for collection in NightscoutCollection.allCases { reload(collection) }
    }

    /// What Live shows from one collection.
    private func reload(_ collection: NightscoutCollection) {
        guard let database, let site else { return }
        let now = Date()
        switch collection {
        case .entries: reloadGlucose(database, site, now)
        case .devicestatus: reloadDeviceStatus(database, site)
        case .treatments:
            reloadTreatments(database, site, now)
            // A pod change arrives as a treatment and changes the pump values.
            reloadDeviceStatus(database, site)
        case .profile:
            // A few recent profile records cover one that starts later than it was uploaded.
            profile = ProfileDecoding.active((try? database.latestRecords(site: site, collection: .profile, limit: 5)) ?? [], now: now)
        }
    }

    private func reloadGlucose(_ database: LoopusDatabase, _ site: SiteID, _ now: Date) {
        samples = (try? database.glucoseSamples(site: site, from: now.addingTimeInterval(-memoryWindow), to: now.addingTimeInterval(3600))) ?? []
    }

    private func reloadTreatments(_ database: LoopusDatabase, _ site: SiteID, _ now: Date) {
        // Treatments are cached raw; decode the recent ones. A wider window than the chart keeps
        // long overrides and the 24 h list complete.
        let treatmentStart = now.addingTimeInterval(-treatmentWindow)
        let records = (try? database.records(site: site, collection: .treatments,
                                             from: now.addingTimeInterval(-PodStatus.serviceLife), to: now.addingTimeInterval(3600))) ?? []
        treatments = TreatmentDecoding.log(records.filter { ($0.eventAt ?? .distantPast) >= treatmentStart })
        siteChanges = TreatmentDecoding.siteChanges(records)
    }

    private func reloadDeviceStatus(_ database: LoopusDatabase, _ site: SiteID) {
        guard let snapshot = try? database.latestDeviceSnapshot(site: site) else {
            deviceStatus = nil
            forecast = []
            return
        }
        deviceStatus = DeviceStatusSummary(snapshot, pod: podInputs(database, site))
        let prediction = try? database.prediction(site: site, snapshotID: snapshot.sourceID)
        forecast = prediction?.points.map { ForecastPoint(date: $0.at, glucose: $0.glucose) } ?? []
    }

    /// The pump values come from the newest upload with a pump section, and the reservoir also from
    /// earlier ones, because Loop often leaves it out (ADR 0018).
    private func podInputs(_ database: LoopusDatabase, _ site: SiteID) -> PodStatusInputs {
        let pump = try? database.latestPumpSnapshot(site: site)
        // The message has no column; read it from the raw record.
        let raw = pump.flatMap { try? database.record(site: site, collection: .devicestatus, sourceID: $0.sourceID) }
        let message = raw.flatMap { try? DeviceStatusDTO.decode($0).get() }?.pump?.message
        let last = try? database.latestReservoir(site: site, from: Date().addingTimeInterval(-PodStatus.serviceLife))
        let state = try? database.syncState(site: site, collection: .devicestatus)
        var covered: HalfOpenDateInterval?
        if let oldest = state?.oldestCoveredAt, let newest = state?.lastSuccessAt {
            covered = HalfOpenDateInterval(start: oldest, end: newest)
        }
        return PodStatusInputs(
            pump: pump.map { PumpReport(at: $0.createdAt, reservoirUnits: $0.reservoir, manufacturer: $0.pumpManufacturer, message: message) },
            lastReservoir: last,
            siteChanges: siteChanges, covered: covered)
    }

    /// Reads report windows from the cache. Empty when no site is connected.
    var reportLoader: ReportLoader {
        guard let database, let site else {
            return ReportLoader(isSynthetic: false, revision: nil, glucose: { _ in [] }, treatments: { _ in .empty },
                                insulin: { _ in InsulinInputs(log: .empty, profiles: .empty, activity: [], covered: nil) },
                                shapes: { _ in TreatmentShapeSummary(treatments: [], profiles: []) },
                                forecasts: { _ in [] }, reportedIOB: { _ in [] })
        }
        return ReportLoader(
            isSynthetic: false,
            revision: reportRevision,
            glucose: { interval in
                try database.glucoseSamples(site: site, from: interval.start, to: interval.end)
            },
            treatments: { interval in
                TreatmentDecoding.log(try database.records(site: site, collection: .treatments,
                                                           from: interval.start, to: interval.end))
            },
            insulin: { interval in
                // Earlier events include doses still running at the start; the time after the end
                // lets the last activity gap close.
                let from = interval.start.addingTimeInterval(-BasalReconstruction.lookback)
                let to = interval.end.addingTimeInterval(BasalReconstruction.maxActivityGap)
                let log = TreatmentDecoding.log(try database.records(site: site, collection: .treatments, from: from, to: to))
                try Task.checkCancellation()
                let profiles = ProfileDecoding.history(try database.records(site: site, collection: .profile, from: .distantPast, to: to))
                let state = try database.syncState(site: site, collection: .treatments)
                var covered: HalfOpenDateInterval?
                if let oldest = state?.oldestCoveredAt, let newest = state?.lastSuccessAt {
                    covered = HalfOpenDateInterval(start: oldest, end: newest)
                }
                return InsulinInputs(log: log, profiles: profiles,
                                     activity: try database.loopActivity(site: site, from: from, to: to), covered: covered)
            },
            shapes: { interval in
                TreatmentShapeSummary(
                    treatments: try database.records(site: site, collection: .treatments, from: interval.start, to: interval.end),
                    profiles: try database.records(site: site, collection: .profile, from: .distantPast, to: interval.end))
            },
            forecasts: { interval in
                try database.forecasts(site: site, from: interval.start, to: interval.end)
            },
            reportedIOB: { interval in
                try database.reportedIOB(site: site, from: interval.start, to: interval.end)
            },
            replay: ReplaySource(
                scope: site.rawValue,
                uploads: { interval in
                    let page = try database.replayTelemetry(site: site, uploadedFrom: interval.start, to: interval.end)
                    return ReplayUploads(telemetry: page.telemetry, isTruncated: page.isTruncated)
                },
                forecast: { id in
                    try database.prediction(site: site, snapshotID: id).map {
                        LoopForecast(id: $0.snapshotID, issuedAt: $0.startAt, startAt: $0.startAt, interval: $0.interval, valuesMgdL: $0.valuesMgdL)
                    }
                },
                coverage: {
                    func covered(_ collection: NightscoutCollection) throws -> HalfOpenDateInterval? {
                        guard let state = try database.syncState(site: site, collection: collection),
                              let oldest = state.oldestCoveredAt, let newest = state.lastSuccessAt else { return nil }
                        return HalfOpenDateInterval(start: oldest, end: newest)
                    }
                    return ReplayCoverage(deviceStatus: try covered(.devicestatus), treatments: try covered(.treatments))
                },
                // All of them: a profile uploaded after a cycle can still have started before it, and is then marked.
                profiles: {
                    ProfileDecoding.versions(try database.records(site: site, collection: .profile, from: .distantPast, to: .distantFuture))
                },
                forecasts: { interval, maxValues in
                    try database.forecasts(site: site, from: interval.start, to: interval.end, maxValues: maxValues)
                }
            )
        )
    }

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if case .cancelled? = error as? NightscoutError { return true }
        return false
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case let e as NightscoutError: e.description
        case let e as KeychainTokenStore.KeychainError: e.description
        default: "Something went wrong. Saved data is kept."
        }
    }
}

extension DeviceStatusSummary {
    /// Maps a cached Nightscout device status. Absent values stay nil and show as "not reported".
    init(_ s: DeviceSnapshot, pod: PodStatusInputs) {
        self.init(
            iobUnits: s.iob,
            cobGrams: s.cob,
            loopCompletedAt: s.loopAt,
            tempBasalUnitsPerHour: s.enactedRate,
            pod: pod,
            reportedAt: s.createdAt,
            isSynthetic: false
        )
    }
}
