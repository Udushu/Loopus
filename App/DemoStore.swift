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
    /// The newest reading is above the default "your range" (ADR 0006 status line).
    case high
    /// The newest reading is below the default "your range".
    case low

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fresh: "Fresh data"
        case .stale: "Stale data"
        case .noData: "No data"
        case .offline: "Offline"
        case .high: "Above your range"
        case .low: "Below your range"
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
        case .high:
            Self.ramped(baseSamples, toEndAt: 196, trend: .fortyFiveUp)
        case .low:
            Self.ramped(baseSamples, toEndAt: 63, trend: .fortyFiveDown)
        }
    }

    /// Bends the last 90 minutes so the newest reading ends at `target` mg/dL. Synthetic only.
    private static func ramped(_ samples: [GlucoseSample], toEndAt target: Double, trend: GlucoseTrend) -> [GlucoseSample] {
        guard let last = samples.last else { return samples }
        let count = min(18, samples.count)
        let offset = target - last.glucose.mgdL
        var result = Array(samples.dropLast(count))
        for (i, s) in samples.suffix(count).enumerated() {
            let k = Double(i + 1) / Double(count)
            result.append(GlucoseSample(id: s.id, measuredAt: s.measuredAt,
                                        glucose: GlucoseValue(mgdL: s.glucose.mgdL + offset * k),
                                        trend: trend, source: s.source))
        }
        return result
    }

    var forecast: [ForecastPoint] {
        [DemoScenario.fresh, .high, .low].contains(scenario) ? SyntheticForecast.generate(after: samples) : []
    }

    var connectionDescription: String {
        switch scenario {
        case .offline: "Offline (demo). Showing cached synthetic data."
        default: "Demo mode. Not connected to Nightscout."
        }
    }

    var isOffline: Bool { scenario == .offline }

    /// Synthetic treatments, shaped like Loop's uploads: a breakfast with carbs and a manual bolus,
    /// a later manual bolus, one bolus of unknown type, and automatic boluses. No data, no treatments.
    var treatments: TreatmentLog {
        guard scenario != .noData else { return .empty }
        let t = { (minutesAgo: Double) in self.generatedAt.addingTimeInterval(-minutesAgo * 60) }
        let auto = [140.0, 128, 118, 95, 80, 62, 48, 33, 12, 7, 300, 290, 276, 262, 600, 610, 1_000, 1_200]
            .enumerated()
            .map { BolusRecord(id: "demo-auto-\($0.offset)", at: t($0.element), units: [0.1, 0.15, 0.2, 0.35][$0.offset % 4], kind: .automatic) }
        return TreatmentLog(
            boluses: [
                BolusRecord(id: "demo-b1", at: t(153), units: 4.0, kind: .manual),
                BolusRecord(id: "demo-b2", at: t(21), units: 1.0, kind: .manual),
                BolusRecord(id: "demo-b3", at: t(446), units: 0.6, kind: .unknown),
                BolusRecord(id: "demo-b4", at: t(905), units: 5.5, kind: .manual),
            ] + auto,
            carbs: [
                CarbRecord(id: "demo-c1", at: t(151), grams: 45, absorptionMinutes: 180),
                CarbRecord(id: "demo-c2", at: t(901), grams: 60, absorptionMinutes: 240),
                CarbRecord(id: "demo-c3", at: t(1_261), grams: 35, absorptionMinutes: 150),
            ],
            tempBasals: demoTempBasals,
            overrides: demoOverrides
        )
    }

    /// A synthetic profile: five basal rates and one correction range, in the device's time zone.
    var profile: TherapyProfile? {
        guard scenario != .noData else { return nil }
        return TherapyProfile(
            name: "Synthetic",
            startAt: generatedAt.addingTimeInterval(-9 * 86_400),
            timeZone: .current,
            basal: [(0, 0.8), (6, 1.05), (12, 0.9), (18, 1.1), (22, 0.85)]
                .map { ScheduleEntry(startSeconds: $0.0 * 3600, value: $0.1) },
            targets: [ScheduleEntry(startSeconds: 0, value: TargetRange(low: GlucoseValue(mgdL: 100), high: GlucoseValue(mgdL: 110)))]
        )
    }

    /// Synthetic temp basals every 5 min for 25 h (a few at zero), and an override in the low state.
    private var demoTempBasals: [TempBasalRecord] {
        (0..<300).map { i in
            let minutesAgo = Double(i * 5 + 2)
            let wave = 0.95 + 0.75 * sin(Double(i) / 4.3) + 0.35 * sin(Double(i) / 1.7)
            let rate = i % 37 < 3 ? 0 : (max(0, min(2.6, wave)) * 20).rounded() / 20
            return TempBasalRecord(id: "demo-t\(i)", start: generatedAt.addingTimeInterval(-minutesAgo * 60), rate: rate, durationMinutes: 30)
        }
    }

    private var demoOverrides: [OverrideRecord] {
        guard scenario == .low else { return [] }
        return [OverrideRecord(id: "demo-o1", start: generatedAt.addingTimeInterval(-40 * 60), durationMinutes: 90,
                               name: "Exercise", targetLow: GlucoseValue(mgdL: 140), targetHigh: GlucoseValue(mgdL: 150))]
    }

    /// Synthetic report data: 89 older days (with a 2 h gap every 10 days, like a sensor change)
    /// followed by the last 24 h that Live shows, so a 1-day report matches the Live chart.
    /// Generated off the main actor on request; nothing is stored.
    var reportLoader: ReportLoader {
        let recent = samples
        let recentTreatments = treatments
        let generatedAt = generatedAt
        let empty = scenario == .noData
        return ReportLoader(
            isSynthetic: true,
            revision: generatedAt,
            glucose: { interval in
                guard !empty else { return [] }
                return (Self.olderSamples(before: generatedAt) + recent).filter { interval.contains($0.measuredAt) }
            },
            treatments: { interval in
                guard !empty else { return .empty }
                let older = Self.olderTreatments(before: generatedAt)
                let all = TreatmentLog(boluses: older.boluses + recentTreatments.boluses,
                                       carbs: older.carbs + recentTreatments.carbs,
                                       tempBasals: recentTreatments.tempBasals,
                                       pumpEvents: recentTreatments.pumpEvents,
                                       overrides: recentTreatments.overrides)
                return TreatmentLog(boluses: all.boluses.filter { interval.contains($0.at) },
                                    carbs: all.carbs.filter { interval.contains($0.at) },
                                    tempBasals: all.tempBasals.filter { interval.contains($0.start) },
                                    pumpEvents: all.pumpEvents.filter { interval.contains($0.at) },
                                    overrides: all.overrides.filter { interval.contains($0.start) })
            }
        )
    }

    nonisolated static let reportDays = 90

    /// Synthetic readings for the 89 days before the last 24 h. A different seed from Live.
    nonisolated static func olderSamples(before now: Date) -> [GlucoseSample] {
        let days = reportDays - 1
        let gaps = stride(from: 0, to: days, by: 10).map { d in (d * 288 + 100)..<(d * 288 + 124) }
        return SyntheticCGMGenerator(seed: 7).generate(endingAt: now.addingTimeInterval(-24 * 3600), hours: days * 24, gaps: gaps)
    }

    /// Synthetic meals for the older days: carbs with a manual bolus a minute before. Shaped like
    /// Loop uploads, amounts as uploaded, never totals.
    nonisolated static func olderTreatments(before now: Date) -> TreatmentLog {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let today = calendar.startOfDay(for: now)
        var boluses: [BolusRecord] = []
        var carbs: [CarbRecord] = []
        // (minutes after midnight, grams, units)
        let meals: [(Double, Double, Double)] = [(480, 45, 4.0), (750, 35, 3.0), (1110, 60, 5.5)]
        for day in 2...reportDays {
            guard let start = calendar.date(byAdding: .day, value: -day, to: today) else { continue }
            for (i, meal) in meals.enumerated() {
                let at = start.addingTimeInterval(meal.0 * 60)
                carbs.append(CarbRecord(id: "demo-old-c\(day)-\(i)", at: at, grams: meal.1, absorptionMinutes: 180))
                boluses.append(BolusRecord(id: "demo-old-b\(day)-\(i)", at: at.addingTimeInterval(-60), units: meal.2, kind: .manual))
            }
        }
        return TreatmentLog(boluses: boluses, carbs: carbs)
    }

    /// Synthetic Loop and pump status for the demo, or nil when no device status was received.
    /// Values the demo does not have stay nil and show as unavailable, never as zero.
    var deviceStatus: DeviceStatusSummary? {
        switch scenario {
        case .noData:
            nil
        case .fresh, .stale, .offline, .high, .low:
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
