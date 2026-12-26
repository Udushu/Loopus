import DesignSystem
import Domain
import SwiftUI

@main
struct LoopusApp: App {
    @State private var store = LiveData()
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceSetting.system
    @AppStorage(SettingsKey.palette) private var palette = PaletteID.default
    @AppStorage(SettingsKey.chartColours) private var chartColours = ChartColours.colour
    @AppStorage(SettingsKey.demoChosen) private var demoChosen = false
    @Environment(\.scenePhase) private var scenePhase
    private var ranges = StoredRanges()

    var body: some Scene {
        WindowGroup {
            let theme = Theme(palette: LaunchOptions.forcedPalette ?? palette, chartColours: chartColours)
            Group {
                if LaunchOptions.showsFirstLaunch(demoChosen: demoChosen || !store.isDemo) {
                    FirstLaunchView { demoChosen = true }
                } else {
                    RootTabView()
                }
            }
            .environment(store)
            .environment(\.theme, theme)
            .tint(theme.accent)
            .preferredColorScheme(LaunchOptions.forcedColorScheme ?? appearance.colorScheme)
            // Foreground polling. A new id cancels the old loop: leaving the foreground, connecting,
            // disconnecting or changing the interval restarts or stops it.
            .task(id: PollingKey(active: scenePhase == .active, connected: !store.isDemo, interval: store.pollingInterval)) {
                guard scenePhase == .active, !store.isDemo else { return }
                await store.pollWhileActive()
            }
            // The Home Screen widget follows the connection, the display settings and the newest reading (ADR 0019).
            .onChange(of: widgetInputs, initial: true) { _, inputs in
                WidgetBridge.publish(inputs)
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: store.nightscout.loadSavedConnection()
                case .background: BackgroundRefresh.schedule(connected: !store.isDemo)
                default: break
                }
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await runBackgroundRefresh()
        }
    }

    /// One quick sync. Asks for the next one first, because iOS can end this one at any time.
    private func runBackgroundRefresh() async {
        store.nightscout.loadSavedConnection()
        BackgroundRefresh.schedule(connected: !store.isDemo)
        await store.nightscout.refreshInBackground()
        WidgetBridge.publish(widgetInputs)
    }

    private var widgetInputs: WidgetInputs {
        WidgetInputs(siteURL: store.isDemo ? nil : store.nightscout.siteURL, unit: store.unit, range: ranges.inRange,
                     tightRange: ranges.tightRange, policy: store.freshnessPolicy, palette: palette,
                     appearance: appearance, chartColours: chartColours, latestReadingID: store.latest?.id)
    }
}

private struct PollingKey: Equatable {
    let active: Bool
    let connected: Bool
    let interval: PollingInterval
}

/// Launch arguments used only by UI tests to capture screenshots in each appearance and palette.
enum LaunchOptions {
    static var forcedColorScheme: ColorScheme? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-UITestDarkMode") { return .dark }
        if args.contains("-UITestLightMode") { return .light }
        return nil
    }

    /// UI tests always run in demo mode, whatever the simulator has stored.
    static var demoOnly: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-UITestDemoOnly") || args.contains("-UITestSkipFirstLaunch") || args.contains("-UITestFirstLaunch")
    }

    /// `-UITestScenario <rawValue>` starts the demo in a given state (e.g. `noData`).
    static var initialScenario: DemoScenario? {
        value(after: "-UITestScenario").flatMap(DemoScenario.init(rawValue:))
    }

    /// `-UITestPalette <id>` forces a palette (e.g. `harbour`) over the stored setting.
    static var forcedPalette: PaletteID? {
        value(after: "-UITestPalette").flatMap(PaletteID.init(rawValue:))
    }

    /// `-UITestConciseChart` shows the concise Live chart without saving the setting.
    static var conciseChart: Bool {
        ProcessInfo.processInfo.arguments.contains("-UITestConciseChart")
    }

    /// First launch shows until demo mode is chosen. UI tests skip it with `-UITestSkipFirstLaunch`
    /// and force it with `-UITestFirstLaunch`.
    static func showsFirstLaunch(demoChosen: Bool) -> Bool {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-UITestFirstLaunch") { return true }
        if args.contains("-UITestSkipFirstLaunch") { return false }
        return !demoChosen
    }

    private static func value(after flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}

struct RootTabView: View {
    var body: some View {
        TabView {
            LiveView()
                .tabItem { Label("Live", systemImage: "waveform.path.ecg") }
            ReportsView()
                .tabItem { Label("Reports", systemImage: "chart.bar") }
            InsulinView()
                .tabItem { Label("Insulin", systemImage: "drop") }
            AnalysisView()
                .tabItem { Label("Analysis", systemImage: "magnifyingglass") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
        }
    }
}
