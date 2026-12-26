import AnalyticsCore
import Domain
import Foundation
import NightscoutClient
import Observation

/// What Live, Reports and Settings read. Implemented by the synthetic `DemoStore` and the cached
/// `NightscoutStore`; the screens never know which one they show.
@MainActor
protocol LiveDataSource: AnyObject {
    /// Recent samples, oldest first (at least the last 24 h when available).
    var samples: [GlucoseSample] { get }
    var forecast: [ForecastPoint] { get }
    var deviceStatus: DeviceStatusSummary? { get }
    /// Treatments as uploaded by Loop (boluses, carbs, temp basals, pump events, overrides). Empty when none.
    var treatments: TreatmentLog { get }
    /// The therapy profile in effect, as uploaded by Loop. Nil when none was received.
    var profile: TherapyProfile? { get }
    var connectionDescription: String { get }
    var isOffline: Bool { get }
    /// Reads any report window off the main actor (Reports and export, Phase 2).
    var reportLoader: ReportLoader { get }
}

/// Reads glucose and treatments for a report window. Safe to call off the main actor.
/// Holds no credential and no site address.
struct ReportLoader: Sendable {
    /// True for demo data. Export file names and the summary say so.
    let isSynthetic: Bool
    /// Changes when new data arrives (the last successful sync), so cached reports are recomputed.
    let revision: Date?
    let glucose: @Sendable (HalfOpenDateInterval) throws -> [GlucoseSample]
    let treatments: @Sendable (HalfOpenDateInterval) throws -> TreatmentLog
    /// Everything the insulin report needs for a window, including doses that started before it.
    let insulin: @Sendable (HalfOpenDateInterval) throws -> InsulinInputs
    /// Which fields the window's treatment records and the profiles have. Counts only.
    let shapes: @Sendable (HalfOpenDateInterval) throws -> TreatmentShapeSummary
    /// Loop's forecasts uploaded in the window, with at least the first two hours of each.
    let forecasts: @Sendable (HalfOpenDateInterval) throws -> [LoopForecast]
    /// Insulin on board as reported by Loop in the window, by upload time.
    let reportedIOB: @Sendable (HalfOpenDateInterval) throws -> [ReportedIOB]
    /// Cycle replay (ADR 0017). Empty unless a source sets it.
    var replay: ReplaySource = .empty
}

/// What cycle replay reads (ADR 0017). Safe to call off the main actor. Holds no credential and no site address.
struct ReplaySource: Sendable {
    /// Changes with the site, so that nothing of one site is shown for another. An opaque hash, never displayed.
    let scope: String
    /// Device-status uploads by upload time, at most a bounded number.
    let uploads: @Sendable (HalfOpenDateInterval) throws -> ReplayUploads
    /// The stored forecast of one upload, nil when none is stored. Checked by `ReplayBuilder.forecast` before use.
    let forecast: @Sendable (_ sourceID: String) throws -> LoopForecast?
    /// The time the cache covers, per collection.
    let coverage: @Sendable () throws -> ReplayCoverage
    /// Every uploaded profile with its upload time, for the context of a cycle (PR 3). Profiles are few.
    var profiles: @Sendable () throws -> [ReplayProfileVersion] = { [] }
    /// The stored forecasts of the uploads in an interval, by upload time, at most `maxValues` values each: for search
    /// (PR 5) and export (PR 6). The same IDs as `uploads`.
    var forecasts: @Sendable (_ interval: HalfOpenDateInterval, _ maxValues: Int) throws -> [LoopForecast] = { _, _ in [] }

    static let empty = ReplaySource(scope: "none", uploads: { _ in ReplayUploads(telemetry: [], isTruncated: false) },
                                    forecast: { _ in nil }, coverage: { ReplayCoverage(deviceStatus: nil, treatments: nil) })
}

struct ReplayUploads: Sendable {
    let telemetry: [ReplayTelemetry]
    /// The read stopped at its limit: some uploads of the interval are not shown.
    let isTruncated: Bool
}

/// From the oldest covered time to the last successful sync. Nil when not known.
struct ReplayCoverage: Sendable, Equatable {
    let deviceStatus: HalfOpenDateInterval?
    let treatments: HalfOpenDateInterval?
}

/// Loop and pump values for the strips. Nil means not reported, never zero.
struct DeviceStatusSummary: Equatable {
    let iobUnits: Double?
    let cobGrams: Double?
    let loopCompletedAt: Date?
    let tempBasalUnitsPerHour: Double?
    /// For the reservoir and the pod life, worked out by `PodStatus` at the time shown (ADR 0018).
    let pod: PodStatusInputs
    /// When the device status was uploaded.
    let reportedAt: Date?
    let isSynthetic: Bool
}

/// The single data object in the environment. Demo mode is the default and stays until a
/// Nightscout site is connected; disconnecting returns to it.
@MainActor
@Observable
final class LiveData {
    let demo: DemoStore
    let nightscout: NightscoutStore
    let weights = WeightStore()
    /// The owner's notes on replayed cycles (PR 6).
    let journal = ReplayJournalStore()

    var unit: GlucoseUnit = .mmolL

    /// Display-only freshness thresholds (owner decision: editable). Not alarms.
    var freshnessPolicy: FreshnessPolicy {
        didSet {
            UserDefaults.standard.set(freshnessPolicy.warningMinutes, forKey: SettingsKey.freshnessWarningMinutes)
            UserDefaults.standard.set(freshnessPolicy.staleMinutes, forKey: SettingsKey.freshnessStaleMinutes)
        }
    }

    /// Foreground refresh interval (owner decision: editable, default 60 s).
    var pollingInterval: PollingInterval {
        didSet { UserDefaults.standard.set(pollingInterval.rawValue, forKey: SettingsKey.pollingSeconds) }
    }

    init(demo: DemoStore? = nil, nightscout: NightscoutStore? = nil) {
        // Built here, not as default arguments: default arguments are evaluated outside the main actor.
        self.demo = demo ?? DemoStore()
        self.nightscout = nightscout ?? NightscoutStore(loadSaved: !LaunchOptions.demoOnly)
        let defaults = UserDefaults.standard
        freshnessPolicy = FreshnessPolicy(
            warningMinutes: defaults.integer(forKey: SettingsKey.freshnessWarningMinutes),
            staleMinutes: defaults.integer(forKey: SettingsKey.freshnessStaleMinutes)
        ) ?? .default
        pollingInterval = PollingInterval(rawValue: defaults.integer(forKey: SettingsKey.pollingSeconds)) ?? .default
    }

    var isDemo: Bool { !nightscout.isConnected }

    private var source: any LiveDataSource { isDemo ? demo : nightscout }

    var scenario: DemoScenario {
        get { demo.scenario }
        set { demo.scenario = newValue }
    }

    var samples: [GlucoseSample] { source.samples }
    var latest: GlucoseSample? { samples.last }
    var forecast: [ForecastPoint] { source.forecast }
    var deviceStatus: DeviceStatusSummary? { source.deviceStatus }
    var treatments: TreatmentLog { source.treatments }
    var profile: TherapyProfile? { source.profile }
    var connectionDescription: String { source.connectionDescription }
    var isOffline: Bool { source.isOffline }
    var reportLoader: ReportLoader { source.reportLoader }
    var lastSuccessfulSync: Date? { isDemo ? nil : nightscout.lastSuccessfulSync }
    var isRefreshing: Bool { !isDemo && nightscout.isSyncing }
    /// Redacted text of the last failed refresh, while the cached data is still shown.
    var refreshError: String? { isDemo ? nil : nightscout.lastError }

    func samples(lastHours hours: Int, now: Date) -> [GlucoseSample] {
        let from = now.addingTimeInterval(-Double(hours) * 3600)
        return samples.filter { $0.measuredAt >= from }
    }

    /// Measured slope over the last two readings, mg/dL per minute, if both exist and are close.
    var measuredSlope: Double? {
        let s = samples
        guard s.count >= 2 else { return nil }
        let a = s[s.count - 2], b = s[s.count - 1]
        let dt = b.measuredAt.timeIntervalSince(a.measuredAt)
        guard dt > 0, dt <= 10 * 60 else { return nil }
        return (b.glucose.mgdL - a.glucose.mgdL) / (dt / 60)
    }

    /// Refreshes now, then again every polling interval, backing off after failures (`RefreshBackoff`).
    /// Runs only while the app is active: the root view cancels this task when the scene leaves
    /// the foreground. Never a background monitor, never an alarm.
    func pollWhileActive() async {
        var failures = 0
        var isFirst = true
        while !Task.isCancelled, !isDemo {
            if isFirst { await nightscout.refreshOnOpen() } else { await nightscout.refresh() }
            isFirst = false
            if Task.isCancelled { return }
            failures = nightscout.lastError == nil ? 0 : failures + 1
            let delay = RefreshBackoff(interval: pollingInterval.seconds)
                .delay(consecutiveFailures: failures, retryAfter: nightscout.lastFailure?.retryAfter, random: .random(in: 0..<1))
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    /// Manual refresh. Demo data needs none.
    func refresh() async {
        guard !isDemo else { return }
        await nightscout.refresh(quickFirst: true)
    }
}
