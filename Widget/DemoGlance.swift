import AnalyticsCore
import DesignSystem
import Domain
import Foundation

/// Synthetic demo data for the widget gallery and the placeholder (ADR 0019). Not a real person's data.
/// Nothing is fetched for it.
enum DemoGlance {
    /// 3 hours of readings every 5 minutes: a gentle rise after a meal, then a slow fall, ending near 6 mmol/L.
    static func samples(now: Date) -> [GlucoseSample] {
        let newest = now.addingTimeInterval(-2 * 60)
        return (0...36).map { i in
            let minutesAgo = Double(36 - i) * 5
            let x = (180 - minutesAgo) / 180
            let mgdL = 112 + 70 * sin(x * .pi * 0.9) - 25 * x
            let trend: GlucoseTrend = i == 36 ? .fortyFiveDown : .flat
            return GlucoseSample(id: "synthetic-\(i)", measuredAt: newest.addingTimeInterval(-minutesAgo * 60),
                                 glucose: GlucoseValue(mgdL: mgdL), trend: trend, source: "synthetic")
        }
    }

    static func entry(now: Date, unit: GlucoseUnit = .mmolL) -> GlanceEntry {
        let range = UserRange.defaultInRange
        let glance = GlucoseGlance(samples: samples(now: now), now: now, range: range, unit: unit, policy: .default)
        return GlanceEntry(date: now, content: .glance(glance, unit: unit, range: range), palette: .default, isDemo: true)
    }

    /// The same series, 25 minutes later: stale. For previews.
    static func staleEntry(now: Date) -> GlanceEntry {
        let range = UserRange.defaultInRange
        let glance = GlucoseGlance(samples: samples(now: now.addingTimeInterval(-25 * 60)), now: now, range: range,
                                   unit: .mmolL, policy: .default)
        return GlanceEntry(date: now, content: .glance(glance, unit: .mmolL, range: range), palette: .default, isDemo: true)
    }
}
