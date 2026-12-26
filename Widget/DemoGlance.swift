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

    /// A synthetic Loop report 3 minutes before `now`: 1.2 U on board and a forecast that levels out.
    static func loop(now: Date) -> LoopReport {
        let at = now.addingTimeInterval(-3 * 60)
        let last = samples(now: now).last?.glucose.mgdL ?? 110
        let values = (0..<25).map { i in last - 8 * (1 - exp(-Double(i) / 5)) + 0.6 * Double(max(0, i - 8)) }
        return LoopReport(id: "synthetic-loop", cycleAt: at, iobUnits: 1.2, forecastStart: at,
                          forecastInterval: 300, forecastMgdL: values)
    }

    static func entry(now: Date, unit: GlucoseUnit = .mmolL, style: WidgetStyle = .default) -> GlanceEntry {
        make(samples: samples(now: now), loop: loop(now: now), now: now, unit: unit, style: style)
    }

    /// The same series, 25 minutes later: stale, and Loop has not cycled since. For previews.
    static func staleEntry(now: Date) -> GlanceEntry {
        let then = now.addingTimeInterval(-25 * 60)
        return make(samples: samples(now: then), loop: loop(now: then), now: now, unit: .mmolL, style: .default)
    }

    private static func make(samples: [GlucoseSample], loop: LoopReport, now: Date, unit: GlucoseUnit,
                             style: WidgetStyle) -> GlanceEntry {
        let data = GlanceData(
            glance: GlucoseGlance(samples: samples, now: now, range: .defaultInRange, unit: unit, policy: .default),
            loop: LoopGlance(report: loop, now: now, policy: .default),
            unit: unit, range: .defaultInRange, tightRange: .defaultTightRange
        )
        return GlanceEntry(date: now, content: .glance(data), style: style, isDemo: true)
    }
}
