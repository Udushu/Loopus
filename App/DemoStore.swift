import AnalyticsCore
import Domain
import Foundation
import Observation

/// Demo states so every explicit UI state can be seen without a server.
enum DemoScenario: String, CaseIterable, Identifiable {
    case fresh
    case stale
    case noData
    case offline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fresh: "Fresh data"
        case .stale: "Stale data"
        case .noData: "No data"
        case .offline: "Offline"
        }
    }
}

/// Synthetic Loop device status. Optional fields are "not reported" in the demo.
struct DemoDeviceStatus {
    let iobUnits: Double?
    let cobGrams: Double?
    let loopCompletedAt: Date?
    let tempBasalUnitsPerHour: Double?
    let reservoirUnits: Double?
    let podExpiresAt: Date?
}

/// Holds synthetic demo data. Phase 0 has no network access and no persistence of health data.
@MainActor
@Observable
final class DemoStore {
    var unit: GlucoseUnit = .mmolL
    var scenario: DemoScenario = .fresh
    let freshnessPolicy = FreshnessPolicy.default

    private let generatedAt: Date
    private let baseSamples: [GlucoseSample]

    init(now: Date = Date()) {
        generatedAt = now
        scenario = LaunchOptions.initialScenario ?? .fresh
        // 24 h of synthetic 5-minute readings with one 40-minute gap, so the chart shows missing data.
        baseSamples = SyntheticCGMGenerator(seed: 42).generate(endingAt: now, hours: 24, gaps: [250..<258])
    }

    /// Samples visible under the current scenario.
    var samples: [GlucoseSample] {
        switch scenario {
        case .fresh, .offline:
            baseSamples
        case .stale:
            // Newest reading is 20 minutes older than "now".
            Array(baseSamples.dropLast(4))
        case .noData:
            []
        }
    }

    var latest: GlucoseSample? { samples.last }

    func samples(lastHours hours: Int, now: Date) -> [GlucoseSample] {
        let from = now.addingTimeInterval(-Double(hours) * 3600)
        return samples.filter { $0.measuredAt >= from }
    }

    var forecast: [ForecastPoint] {
        scenario == .fresh ? SyntheticForecast.generate(after: samples) : []
    }

    var connectionDescription: String {
        switch scenario {
        case .offline: "Offline (demo). Showing cached synthetic data."
        default: "Demo mode. Not connected to Nightscout."
        }
    }

    /// Synthetic Loop and pump status for the demo, or nil when no device status was received.
    /// Values the demo does not have stay nil and show as unavailable, never as zero.
    var deviceStatus: DemoDeviceStatus? {
        switch scenario {
        case .noData:
            nil
        case .fresh, .stale, .offline:
            DemoDeviceStatus(
                iobUnits: -0.15,
                cobGrams: 12,
                loopCompletedAt: latest?.measuredAt,
                tempBasalUnitsPerHour: nil,
                reservoirUnits: nil,
                podExpiresAt: nil
            )
        }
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
}
