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

/// Holds synthetic demo data: no network access and no persistence of health data.
@MainActor
@Observable
final class DemoStore: LiveDataSource {
    var scenario: DemoScenario = .fresh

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

    var forecast: [ForecastPoint] {
        scenario == .fresh ? SyntheticForecast.generate(after: samples) : []
    }

    var connectionDescription: String {
        switch scenario {
        case .offline: "Offline (demo). Showing cached synthetic data."
        default: "Demo mode. Not connected to Nightscout."
        }
    }

    var isOffline: Bool { scenario == .offline }

    /// Synthetic Loop and pump status for the demo, or nil when no device status was received.
    /// Values the demo does not have stay nil and show as unavailable, never as zero.
    var deviceStatus: DeviceStatusSummary? {
        switch scenario {
        case .noData:
            nil
        case .fresh, .stale, .offline:
            DeviceStatusSummary(
                iobUnits: -0.15,
                cobGrams: 12,
                loopCompletedAt: samples.last?.measuredAt,
                tempBasalUnitsPerHour: nil,
                reservoirUnits: nil,
                podExpiresAt: nil,
                reportedAt: samples.last?.measuredAt,
                isSynthetic: true
            )
        }
    }
}
