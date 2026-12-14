import DesignSystem
import SwiftUI

@main
struct LoopusApp: App {
    @State private var store = DemoStore()
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceSetting.system
    @AppStorage(SettingsKey.palette) private var palette = PaletteID.default

    var body: some Scene {
        WindowGroup {
            let theme = Theme(palette: LaunchOptions.forcedPalette ?? palette)
            RootTabView()
                .environment(store)
                .environment(\.theme, theme)
                .tint(theme.accent)
                .preferredColorScheme(LaunchOptions.forcedColorScheme ?? appearance.colorScheme)
        }
    }
}

/// Launch arguments used only by UI tests to capture screenshots in each appearance and palette.
enum LaunchOptions {
    static var forcedColorScheme: ColorScheme? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-UITestDarkMode") { return .dark }
        if args.contains("-UITestLightMode") { return .light }
        return nil
    }

    /// `-UITestScenario <rawValue>` starts the demo in a given state (e.g. `noData`).
    static var initialScenario: DemoScenario? {
        value(after: "-UITestScenario").flatMap(DemoScenario.init(rawValue:))
    }

    /// `-UITestPalette <id>` forces a palette (e.g. `harbour`) over the stored setting.
    static var forcedPalette: PaletteID? {
        value(after: "-UITestPalette").flatMap(PaletteID.init(rawValue:))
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
