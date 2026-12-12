import SwiftUI

@main
struct LoopusApp: App {
    @State private var store = DemoStore()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
                .preferredColorScheme(LaunchOptions.forcedColorScheme)
        }
    }
}

/// Launch arguments used only by UI tests to capture screenshots in each appearance.
enum LaunchOptions {
    static var forcedColorScheme: ColorScheme? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-UITestDarkMode") { return .dark }
        if args.contains("-UITestLightMode") { return .light }
        return nil
    }

    /// `-UITestScenario <rawValue>` starts the demo in a given state (e.g. `noData`).
    static var initialScenario: DemoScenario? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-UITestScenario"), i + 1 < args.count else { return nil }
        return DemoScenario(rawValue: args[i + 1])
    }
}

struct RootTabView: View {
    var body: some View {
        TabView {
            LiveView()
                .tabItem { Label("Live", systemImage: "waveform.path.ecg") }
            ReportsView()
                .tabItem { Label("Reports", systemImage: "chart.bar.doc.horizontal") }
            InsulinView()
                .tabItem { Label("Insulin", systemImage: "drop") }
            AnalysisView()
                .tabItem { Label("Analysis", systemImage: "magnifyingglass") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}
