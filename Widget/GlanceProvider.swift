import AnalyticsCore
import DesignSystem
import Domain
import Foundation
import NightscoutClient
import WidgetKit

/// One drawing of the widget. The glance is worked out for the entry's own time, so the age and the
/// stale mark move on even when iOS does not reload the timeline.
struct GlanceEntry: TimelineEntry {
    enum Content {
        /// No site is connected in the app.
        case notConnected
        case glance(GlucoseGlance, unit: GlucoseUnit, range: UserRange)
    }

    let date: Date
    let content: Content
    let palette: PaletteID
    /// Synthetic data for the widget gallery and the placeholder. Never fetched.
    let isDemo: Bool
}

/// Builds the widget's timeline (ADR 0018). `Timeline` is written as `WidgetKit.Timeline`: AnalyticsCore has
/// its own `Timeline`. Sends at most one read-only GET per reload: the glucose of the
/// last 3 hours. Falls back to the widget's own last fetch. Never notifies, never an alarm.
struct GlanceProvider: TimelineProvider {
    /// A reload request, not a schedule: iOS decides within its daily budget.
    static let reloadAfter: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> GlanceEntry {
        DemoGlance.entry(now: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        if context.isPreview {
            completion(DemoGlance.entry(now: Date()))
            return
        }
        Task {
            let now = Date()
            completion(await Self.entries(now: now).first ?? DemoGlance.entry(now: now))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (WidgetKit.Timeline<GlanceEntry>) -> Void) {
        Task {
            let now = Date()
            let entries = await Self.entries(now: now)
            // Without a site nothing changes until the app connects one and asks for a reload.
            let policy: TimelineReloadPolicy = WidgetSettings.load() == nil ? .never : .after(now.addingTimeInterval(Self.reloadAfter))
            completion(WidgetKit.Timeline(entries: entries, policy: policy))
        }
    }

    static func entries(now: Date) async -> [GlanceEntry] {
        guard let settings = WidgetSettings.load() else {
            WidgetCache.clear()
            return [GlanceEntry(date: now, content: .notConnected, palette: .default, isDemo: false)]
        }
        var samples = WidgetCache.load(site: settings.siteURL) ?? []
        if let fetched = try? await fetch(settings, now: now) {
            samples = fetched
            WidgetCache.save(fetched, site: settings.siteURL)
        }
        let newest = samples.last { $0.measuredAt <= now }?.measuredAt
        return GlucoseGlance.redrawDates(latest: newest, now: now).map { date in
            let glance = GlucoseGlance(samples: samples, now: date, range: settings.range, unit: settings.unit,
                                       policy: settings.freshnessPolicy)
            return GlanceEntry(date: date, content: .glance(glance, unit: settings.unit, range: settings.range),
                               palette: settings.palette, isDemo: false)
        }
    }

    private static func fetch(_ settings: WidgetSettings, now: Date) async throws -> [GlucoseSample] {
        let api = try NightscoutAPI(baseURL: settings.siteURL, accessToken: KeychainTokenStore(), transport: URLSessionTransport())
        return try await RecentGlucose.fetch(from: api, window: GlucoseGlance.chartWindow, now: now)
    }
}
