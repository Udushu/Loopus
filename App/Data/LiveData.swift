import AnalyticsCore
import Domain
import Foundation
import Observation

/// What Live, Reports and Settings read. Implemented by the synthetic `DemoStore` and the cached
/// `NightscoutStore`; the screens never know which one they show.
@MainActor
protocol LiveDataSource: AnyObject {
    /// Recent samples, oldest first (at least the last 24 h when available).
    var samples: [GlucoseSample] { get }
    var forecast: [ForecastPoint] { get }
    var deviceStatus: DeviceStatusSummary? { get }
    var connectionDescription: String { get }
    var isOffline: Bool { get }
}

/// Loop and pump values for the strips. Nil means not reported, never zero.
struct DeviceStatusSummary: Equatable {
    let iobUnits: Double?
    let cobGrams: Double?
    let loopCompletedAt: Date?
    let tempBasalUnitsPerHour: Double?
    let reservoirUnits: Double?
    let podExpiresAt: Date?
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
    var connectionDescription: String { source.connectionDescription }
    var isOffline: Bool { source.isOffline }
    var lastSuccessfulSync: Date? { isDemo ? nil : nightscout.lastSuccessfulSync }
    var isRefreshing: Bool { !isDemo && nightscout.isSyncing }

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

    /// Manual refresh. Demo data needs none.
    func refresh() async {
        guard !isDemo else { return }
        await nightscout.refresh()
    }
}
