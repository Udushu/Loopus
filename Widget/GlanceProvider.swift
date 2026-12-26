import AnalyticsCore
import DesignSystem
import Domain
import Foundation
import NightscoutClient
import SwiftUI
import WidgetKit

/// How the widget is drawn: the app's palette, Light/Dark/System setting and chart colours (owner, 2026-12-26).
struct WidgetStyle: Equatable {
    var palette: PaletteID
    var appearance: AppearanceSetting
    var chartColours: ChartColours

    static let `default` = WidgetStyle(palette: .default, appearance: .system, chartColours: .colour)

    init(palette: PaletteID, appearance: AppearanceSetting, chartColours: ChartColours) {
        self.palette = palette
        self.appearance = appearance
        self.chartColours = chartColours
    }

    init(_ settings: WidgetSettings) {
        self.init(palette: settings.palette, appearance: settings.appearance, chartColours: settings.chartColours)
    }

    /// Light or Dark in the app: colours fixed to that mode. System: dynamic colours, which iOS resolves to the
    /// phone's mode when it shows the widget. The widget does not read the mode itself: WidgetKit can render it
    /// in light while the Home Screen is dark, and then dims the light drawing.
    var theme: Theme {
        Theme(palette: palette, chartColours: chartColours, scheme: appearance.colorScheme)
    }
}

/// Everything one drawing shows. Worked out by AnalyticsCore for the entry's own time.
struct GlanceData {
    let glance: GlucoseGlance
    let loop: LoopGlance
    let unit: GlucoseUnit
    let range: UserRange
    let tightRange: UserRange
}

/// One drawing of the widget. The glance is worked out for the entry's own time, so the ages and the
/// stale marks move on even when iOS does not reload the timeline.
struct GlanceEntry: TimelineEntry {
    enum Content {
        /// No site is connected in the app.
        case notConnected
        case glance(GlanceData)
    }

    let date: Date
    let content: Content
    let style: WidgetStyle
    /// Synthetic data for the widget gallery and the placeholder. Never fetched.
    let isDemo: Bool
}

/// Builds the widget's timeline (ADR 0019). `Timeline` is written as `WidgetKit.Timeline`: AnalyticsCore has
/// its own `Timeline`. Sends at most two read-only GETs per reload, at the same time: the glucose of the last
/// 3 hours and Loop's newest device statuses. Each falls back to the widget's own last fetch on its own.
/// Never notifies, never an alarm.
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
            return [GlanceEntry(date: now, content: .notConnected, style: .default, isDemo: false)]
        }
        var cached = WidgetCache.load(site: settings.siteURL) ?? WidgetCache.Contents(samples: [], loop: nil)
        let api = try? NightscoutAPI(baseURL: settings.siteURL, accessToken: KeychainTokenStore(), transport: URLSessionTransport())
        if let api {
            // A token that may not read device statuses still gives the glucose.
            async let glucose = try? RecentGlucose.fetch(from: api, window: GlucoseGlance.chartWindow, now: now)
            async let loop = try? LatestLoop.fetch(from: api, window: GlucoseGlance.chartWindow, now: now)
            let (samples, report) = await (glucose, loop)
            if let samples { cached.samples = samples }
            if let report { cached.loop = report }
            if samples != nil || report != nil { WidgetCache.save(cached, site: settings.siteURL) }
        }
        let newest = cached.samples.last { $0.measuredAt <= now }?.measuredAt
        return GlucoseGlance.redrawDates(latest: newest, now: now).map { date in
            GlanceEntry(date: date, content: .glance(data(cached, settings: settings, at: date)),
                        style: WidgetStyle(settings), isDemo: false)
        }
    }

    static func data(_ contents: WidgetCache.Contents, settings: WidgetSettings, at date: Date) -> GlanceData {
        GlanceData(
            glance: GlucoseGlance(samples: contents.samples, now: date, range: settings.range, unit: settings.unit,
                                  policy: settings.freshnessPolicy),
            loop: LoopGlance(report: contents.loop, now: date, policy: settings.freshnessPolicy),
            unit: settings.unit, range: settings.range, tightRange: settings.tightRange
        )
    }
}
